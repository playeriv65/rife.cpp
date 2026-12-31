#include "rt.h"

#include <limits.h>
#include <stdlib.h>
#include <string.h>

#include "firmware.h"

Runtime rt;

#define THREADS (MAX_HVX + HELPERS)
static struct {
  Job job;
  void* arg;
  int n;
  atomic_uint seq, left;
  int created;
  bool stop;
  qurt_thread_t thread[THREADS];
  uint8_t stack[THREADS][128 << 10] ALIGNED(128);
} pool;

static void worker(void* p) {
  const int me = (int)p;
  unsigned seen = 0;
  if (me < rt.threads && qurt_hvx_lock(QURT_HVX_MODE_128B)) {
    FARF(ERROR, "worker %d could not lock HVX", me);
    abort();
  }
  uint64_t last = ticks();
  for (;;) {
    const unsigned s = atomic_load_explicit(&pool.seq, memory_order_acquire);
    if (s == seen) {
      if (ticks() - last > rt.ticks_ms / 10)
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
// A pause keeps the hardware thread. After a millisecond let even a lower priority producer run.
bool waiting(uint64_t since) {
  const uint64_t elapsed = ticks() - since;
  if (elapsed < rt.ticks_ms)
    relax();
  else
    qurt_sleep(1);
  return elapsed < 3000ull * rt.ticks_ms;
}
void rt_wait(void) {
  const uint64_t start = ticks();
  while (atomic_load_explicit(&pool.left, memory_order_acquire))
    if (!waiting(start)) {
      FARF(ERROR, "DSP workers did not finish the job");
      abort();
    }
}

// Clocks and power of the units. corner: voltage level of the bus; the core is two levels above it, because the matrix unit follows the core (Qualcomm's
// hexagon-mlir, bin/runtime/include/HMXPower.h) and most threads wait for that unit. 0: the highest for both
static int power(int corner) {
  const int below = corner && corner < 5;
  const PowerCorners bus = {.set = 1, .corners = {[0 ... 2] = corner ? corner : POWER_CORNER_MAX}},
                     core = {.set = 1, .corners = {[0 ... 2] = below ? corner + 2 : POWER_CORNER_MAX}};
  PowerRequest client = {.type = POWER_APPTYPE, .client = POWER_COMPUTE_CLIENT}, hvx = {.type = POWER_HVX, .power_up = 1},
               hmx = {.type = POWER_HMX, .power_up = 1};
  PowerRequest clocks = {.type = POWER_DCVS_V3, .set_dcvs = 1, .dcvs = 0, .core = core, .bus = bus, .set_sleep_disable = 1, .sleep_disable = 1};
  if (sysmon_set_dcvs_v3_protected_bus_corners) sysmon_set_dcvs_v3_protected_bus_corners(&clocks, 1);
  const int err = HAP_power_set(&rt, &client) | HAP_power_set(&rt, &clocks) | HAP_power_set(&rt, &hvx);
  return err | HAP_power_set(&rt, &hmx);
}

int rt_start(int corner, unsigned most) {
  const int err = power(corner);
  if (err) {
    FARF(ERROR, "power votes: %x", err);
    return AEE_EFAILED;
  }
  unsigned hw = 0, size = 0;
  const int raw = qurt_hvx_get_units ? qurt_hvx_get_units() : 0;
  const int units = (raw >> 8) & 255;
  if (!qurt_sysenv_get_max_hw_threads || qurt_sysenv_get_max_hw_threads(&hw) || !hw || raw <= 0 || !units) {
    FARF(ERROR, "cannot query hardware threads or HVX units (%u, %x)", hw, raw);
    return AEE_EUNSUPPORTED;
  }
  if (hw < HELPERS + 2) {
    FARF(ERROR, "%u hardware threads, need at least %d", hw, HELPERS + 2);
    return AEE_EBADITEM;
  }
  const unsigned available = hw - HELPERS - 1;  // DMA helpers and the HMX caller
  const unsigned workers = units < MAX_HVX ? units : MAX_HVX;
  rt.threads = workers < available ? workers : available;
  FARF(ALWAYS, "%u hardware threads, %d HVX units, %d HVX workers", hw, units, rt.threads);
  const uint64_t us = HAP_perf_qtimer_count_to_us ? HAP_perf_qtimer_count_to_us(100000000) : 0;
  if (!us || us > 100000000) return AEE_EBADMETRIC;
  rt.ticks_ms = (100000000000ull + us / 2) / us;
  if (compute_resource_query_VTCM(0, &size, 0, 0, 0) || !size) return AEE_ENOMEMORY;
  if (most && size > most) size = most;
  compute_res_attr_t a;
  compute_resource_attr_init(&a);
  compute_resource_attr_set_serialize(&a, 0);
  compute_resource_attr_set_vtcm_param_v2(&a, size, size, size);
  compute_resource_attr_set_hmx_param(&a, 1);
  rt.ctx = compute_resource_acquire(&a, 1000000);
  if (!rt.ctx) return AEE_ENOMEMORY;
  void* p;
  if (compute_resource_attr_get_vtcm_ptr_v2(&a, &p, &size) || !p || size < 4 * TILE) return AEE_ENOMEMORY;
  rt.vtcm = p, rt.vtcm_size = size;
  pool.stop = false;
  atomic_store(&pool.seq, 0);
  const int prio = qurt_thread_get_priority(qurt_thread_get_id()) - 10;
  for (int i = 0; i < rt.threads + HELPERS; ++i) {
    qurt_thread_attr_t t = {QURT_THREAD_ATTR_DEFAULTS, .priority = prio < 1 ? 1 : prio, .stack_size = sizeof(pool.stack[i]), .stack_addr = pool.stack[i]};
    if (qurt_thread_create(&pool.thread[i], &t, worker, (void*)i)) return AEE_EFAILED;
    ++pool.created;
  }
  return 0;
}
// ------------------------------------------------------------------------------------------------------------------------ shared buffers
static void* map(int fd, uint32_t size) {
  if (HAP_mmap2 && HAP_munmap2) return HAP_mmap2(0, size, HAP_PROT_READ | HAP_PROT_WRITE, 0, fd, 0);
  return size <= INT_MAX ? HAP_mmap(0, (int)size, HAP_PROT_READ | HAP_PROT_WRITE, 0, fd, 0) : NULL;
}
static void unmap(void* p, uint32_t size) {
  if (HAP_mmap2 && HAP_munmap2)
    HAP_munmap2(p, size);
  else
    HAP_munmap(p, (int)size);
}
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
  void* p = map(fd, size);
  if (!p || p == (void*)-1) return AEE_ENOMEMORY;
  *m = (struct Map){fd, size, p};
  return 0;
}
static void unmap_all(void) {
  for (int i = 0; i < MAPS; ++i)
    if (maps[i].size) unmap(maps[i].p, maps[i].size), maps[i].size = 0;
}
void* rt_ptr(int fd) {
  struct Map* m = find(fd);
  return m ? m->p : 0;
}

// ------------------------------------------------------------------------------------------------------------------------ end
void rt_stop(void) {
  unmap_all();
  if (!rt.ctx) return;
  pool.stop = true;
  atomic_fetch_add_explicit(&pool.seq, 1, memory_order_release);
  qurt_futex_wake(&pool.seq, THREADS);
  int s;
  for (int i = 0; i < pool.created; ++i) qurt_thread_join(pool.thread[i], &s);
  pool.created = 0;
  compute_resource_release(rt.ctx);
  rt.ctx = 0;
}
bool rt_hmx_lock(void) { return !compute_resource_hmx_lock(rt.ctx); }
void rt_hmx_unlock(void) { compute_resource_hmx_unlock(rt.ctx); }

// 32 pixels x 32 channels by twice the unit matrix. The values are 1 to 1024
static uint16_t fp16_of(int n) {
  const int e = 31 - __builtin_clz(n);
  return (15 + e) << 10 | ((n << 10 >> e) & 1023);
}
bool rt_matrix_works(void) {
  uint16_t *const pixels = (uint16_t*)rt.vtcm, *const filter = pixels + TILE / 2, *const out = filter + TILE / 2;
  uint32_t* const scale = (uint32_t*)(out + TILE / 2);
  for (int i = 0; i < TILE / 2; ++i) pixels[i] = fp16_of(i + 1), filter[i] = i / 64 * 2 + i % 2 == i / 2 % 32 ? 0x4000 : 0, out[i] = 0;
  for (int i = 0; i < TILE / 4; ++i) scale[i] = i < 32 ? 0x3c00 : 0;
  asm_sync();
  if (!rt_hmx_lock()) return false;
  hmx_clear(), hmx_clear(), hmx_bias(scale), hmx_bias(scale);
  hmx_mul(pixels, filter, TILE - 1);
  hmx_store(out);
  *(volatile uint16_t*)(out + TILE / 2 - 1);
  asm_sync();
  rt_hmx_unlock();
  int wrong = 0;
  for (int i = 0; i < TILE / 2; ++i) wrong += out[i] != fp16_of(2 * (i + 1));
  if (wrong) FARF(ERROR, "the matrix unit: %d of %d values are wrong", wrong, TILE / 2);
  return !wrong;
}
