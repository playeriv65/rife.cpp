#include "rt.h"

#include <HAP_compute_res.h>
#include <HAP_dcvs.h>
#include <HAP_mem.h>
#include <HAP_power.h>
#include <qurt.h>
#include <qurt_futex.h>
#include <qurt_hvx.h>
#include <string.h>

Runtime rt;

#define THREADS (MAX_HVX + HELPERS)
static struct {
  Job job;
  void* arg;
  int n;
  atomic_uint seq, left;
  bool stop;
  qurt_thread_t thread[THREADS];
  uint8_t stack[THREADS][128 << 10] ALIGNED(128);
} pool;

static int corner_awake;

static void worker(void* p) {
  const int me = (int)p;
  unsigned seen = 0;
  if (me < rt.threads) qurt_hvx_lock(QURT_HVX_MODE_128B);
  uint64_t last = ticks();
  for (;;) {
    const unsigned s = atomic_load_explicit(&pool.seq, memory_order_acquire);
    if (s == seen) {
      if (ticks() - last > 1920)
        qurt_futex_wait(&pool.seq, seen);
      else
        relax();
      continue;
    }
    seen = s;
    if (pool.stop) break;
    if (me < pool.n) pool.job(pool.arg, me, pool.n);
    asm_sync();  // its stores, before others are told
    last = ticks();
    atomic_fetch_sub_explicit(&pool.left, 1, memory_order_release);
  }
  if (me < rt.threads) qurt_hvx_unlock();
}
void rt_start_job(Job job, void* arg, int n) {
  pool.job = job, pool.arg = arg, pool.n = n;
  atomic_store(&pool.left, rt.threads + HELPERS);
  atomic_fetch_add_explicit(&pool.seq, 1, memory_order_release);
  qurt_futex_wake(&pool.seq, THREADS);
}
void rt_wait(void) {
  while (atomic_load_explicit(&pool.left, memory_order_acquire)) relax();
}

// Clocks and power of the units. corner: voltage level of core, bus and HMX (HAP_dcvs_voltage_corner_t), 0: the highest. Not `on`: no vote, the DSP may sleep
static int power(bool on, int corner) {
  HAP_power_request_t r;
  memset(&r, 0, sizeof(r));
  r.type = HAP_power_set_DCVS_v3;
  r.dcvs_v3.set_dcvs_enable = TRUE, r.dcvs_v3.dcvs_enable = FALSE;
  r.dcvs_v3.set_bus_params = r.dcvs_v3.set_core_params = r.dcvs_v3.set_sleep_disable = TRUE;
  r.dcvs_v3.sleep_disable = on ? HAP_DCVS_LPM_LEVEL1 : HAP_DCVS_LPM_ENABLE_ALL;
  if (!corner) corner = HAP_DCVS_VCORNER_MAX;
  if (!on) corner = HAP_DCVS_VCORNER_DISABLE;  // no vote
  r.dcvs_v3.bus_params.min_corner = r.dcvs_v3.bus_params.max_corner = r.dcvs_v3.bus_params.target_corner = corner;
  r.dcvs_v3.core_params.min_corner = r.dcvs_v3.core_params.max_corner = r.dcvs_v3.core_params.target_corner = corner;
  HAP_set_dcvs_v3_protected_bus_corners(&r, 1);
  int err = HAP_power_set(&rt, &r);
  if (!on && rt.rest < 2) return err;
  if (on && rt.rest == 1 && rt.vtcm) return err;  // HMX is still on
  memset(&r, 0, sizeof(r));
  r.type = HAP_power_set_HMX_v2;
  r.hmx_v2.set_power = TRUE, r.hmx_v2.power_up = on, r.hmx_v2.set_clock = on;
  static const uint16_t same[] = {[HAP_DCVS_VCORNER_SVS2] = HAP_DCVS_EXP_VCORNER_LOW_SVS,    [HAP_DCVS_VCORNER_SVS] = HAP_DCVS_EXP_VCORNER_SVS,
                                  [HAP_DCVS_VCORNER_SVS_PLUS] = HAP_DCVS_EXP_VCORNER_SVS_L1, [HAP_DCVS_VCORNER_NOM] = HAP_DCVS_EXP_VCORNER_NOM,
                                  [HAP_DCVS_VCORNER_NOM_PLUS] = HAP_DCVS_EXP_VCORNER_NOM_L1, [HAP_DCVS_VCORNER_TURBO] = HAP_DCVS_EXP_VCORNER_TUR};
  r.hmx_v2.target_corner = r.hmx_v2.min_corner = r.hmx_v2.max_corner = corner <= HAP_DCVS_VCORNER_TURBO ? same[corner] : HAP_DCVS_EXP_VCORNER_MAX;
  r.hmx_v2.perf_mode = HAP_CLK_PERF_HIGH;
  return err | HAP_power_set(&rt, &r);
}
int rt_awake(bool on) { return rt.rest ? power(on, corner_awake) : 0; }

int rt_start(int threads, int corner, int rest, uint32_t* info) {
  HAP_power_request_t r;
  memset(&r, 0, sizeof(r));
  r.type = HAP_power_set_apptype, r.apptype = HAP_POWER_COMPUTE_CLIENT_CLASS;
  int err = HAP_power_set(&rt, &r);
  corner_awake = corner, rt.rest = rest;
  err |= power(true, corner);
  memset(&r, 0, sizeof(r));
  r.type = HAP_power_set_HVX, r.hvx.power_up = TRUE;
  err |= HAP_power_set(&rt, &r);
  if (err) {
    FARF(ERROR, "power votes: %x", err);
    return AEE_EFAILED;
  }
  qurt_sysenv_max_hthreads_t hw;
  qurt_sysenv_get_max_hw_threads(&hw);
  const int units = (qurt_hvx_get_units() >> 8) & 255;
  unsigned size = 8 << 20;
  HAP_compute_res_query_VTCM(0, &size, 0, 0, 0);
  compute_res_attr_t a;
  HAP_compute_res_attr_init(&a);
  HAP_compute_res_attr_set_serialize(&a, 0);
  HAP_compute_res_attr_set_vtcm_param_v2(&a, size, size, size);
  HAP_compute_res_attr_set_hmx_param(&a, 1);
  rt.ctx = HAP_compute_res_acquire(&a, 1000000);
  if (!rt.ctx) return AEE_ENOMEMORY;
  void* p;
  if (HAP_compute_res_attr_get_vtcm_ptr_v2(&a, &p, &size)) return AEE_ENOMEMORY;
  rt.vtcm = p, rt.vtcm_size = size;
  if (threads <= 0 || threads > units) threads = units;
  rt.threads = threads > MAX_HVX ? MAX_HVX : threads;
  info[0] = hw.max_hthreads, info[1] = units, info[2] = size, info[3] = __HVX_ARCH__, info[4] = rt.threads;
  pool.stop = false;
  atomic_store(&pool.seq, 0);
  const int prio = qurt_thread_get_priority(qurt_thread_get_id()) - 10;
  for (int i = 0; i < rt.threads + HELPERS; ++i) {
    qurt_thread_attr_t t;
    qurt_thread_attr_init(&t);
    qurt_thread_attr_set_stack_addr(&t, pool.stack[i]);
    qurt_thread_attr_set_stack_size(&t, sizeof(pool.stack[i]));
    qurt_thread_attr_set_priority(&t, prio < 1 ? 1 : prio);
    if (qurt_thread_create(&pool.thread[i], &t, worker, (void*)i)) return AEE_EFAILED;
  }
  return 0;
}
void rt_stop(void) {
  if (!rt.ctx) return;
  pool.stop = true;
  atomic_fetch_add_explicit(&pool.seq, 1, memory_order_release);
  qurt_futex_wake(&pool.seq, THREADS);
  int s;
  for (int i = 0; i < rt.threads + HELPERS; ++i) qurt_thread_join(pool.thread[i], &s);
  HAP_compute_res_release(rt.ctx);
  rt.ctx = 0, rt.vtcm = 0;
}
bool rt_hmx_lock(void) { return !HAP_compute_res_hmx_lock(rt.ctx); }
void rt_hmx_unlock(void) { HAP_compute_res_hmx_unlock(rt.ctx); }

// ------------------------------------------------------------------------------------------------------------------------ shared buffers
#define MAPS 64
static struct Map {
  int fd;
  uint32_t size;
  void* p;
} maps[MAPS];

static struct Map* find(int fd) {
  for (int i = 0; i < MAPS; ++i)
    if (maps[i].size && maps[i].fd == fd) return &maps[i];
  return 0;
}
int rt_map(int fd, uint32_t size) {
  struct Map* m = 0;
  for (int i = 0; !m && i < MAPS; ++i)
    if (!maps[i].size) m = &maps[i];
  if (!m || find(fd)) return AEE_EBADPARM;
  void* p = HAP_mmap2(0, size, HAP_PROT_READ | HAP_PROT_WRITE, 0, fd, 0);
  if (!p || p == (void*)-1) return AEE_ENOMEMORY;
  *m = (struct Map){fd, size, p};
  return 0;
}
int rt_unmap(int fd) {
  struct Map* m = find(fd);
  if (!m) return AEE_EBADPARM;
  HAP_munmap2(m->p, m->size);
  m->size = 0;
  return 0;
}
void* rt_ptr(int fd) {
  struct Map* m = find(fd);
  return m ? m->p : 0;
}
