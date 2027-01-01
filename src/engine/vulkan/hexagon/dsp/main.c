// The entry of the DSP library: answers the calls of ../hexagon.cpp (calls.h)
#include <remote.h>
#include <string.h>

#include "calls.h"
#include "net.h"
#include "rt.h"

// Every engine of a process opens a session of its own, all with this one program. The first that starts has the units until it closes; others get errors
static atomic_uint sessions, owner;
static int start(unsigned session, const StartCall* c) {
  unsigned nobody = 0;
  return atomic_compare_exchange_strong(&owner, &nobody, session) ? rt_start(c->corner, c->most) : AEE_EITEMBUSY;
}
static void stop(void) {
  rt_stop(), net_free();
  atomic_store(&owner, 0);
}
static int map(const MapCall* c) { return rt_map(c->fd, c->size); }
// Use the same DMA path as the network. The setup call has a host watchdog.
static void copy_probe(void* dst, const void* src) {
  volatile Dma d;
  dma_set(&d, dst, src, PROBE_BYTES, 1, PROBE_BYTES, PROBE_BYTES);
  dma_start(&d);
  do {
    unsigned status;
    asm volatile("%0 = dmpoll" : "=r"(status) : : "memory");
  } while (!d.done);
  asm_sync();
}
static int probe(const ProbeCall* c) {
  uint8_t* p = rt_ptr(c->fd);
  if (!p || rt.vtcm_size < PROBE_BYTES || c->round > 1) return AEE_EBADPARM;
  copy_probe(rt.vtcm, p);
  if (!probe_matches(rt.vtcm, 2 * c->round)) return AEE_EFAILED;
  probe_fill(rt.vtcm, 2 * c->round + 1);
  copy_probe(p, rt.vtcm);
  return 0;
}
static int load(const LoadCall* c, int32_t* index) {
  uint8_t* p = rt_ptr(c->fd);
  *index = p ? net_load(p, (const NetDesc*)(p + c->desc)) : -1;
  return *index < 0 ? AEE_ENOMEMORY : 0;
}
static int run(const RunCall* c, double* us, uint32_t bytes) {
  if (c->last > MAX_BLOCKS || c->first > c->last || bytes < 3 * sizeof(double) * (c->last - c->first + 1)) return AEE_EBADPARM;
  return net_run(c->index, c->first, c->last, c->slot, us);
}

// FastRPC finds it by its name in the address that the host opens. The first two calls: qualcomm/fastrpc, src/mod_table.c
__attribute__((visibility("default"))) int rife_dsp_skel_handle_invoke(remote_handle64 h, uint32_t scalars, remote_arg* args) {
  if (scalars == REMOTE_SCALARS_MAKEX(0, 0, 2, 0, 0, 1)) {  // open, with the length of the address and the address
    args[2].h64 = atomic_fetch_add(&sessions, 1) + 1;
    return 0;
  }
  if (scalars == REMOTE_SCALARS_MAKEX(0, 1, 0, 0, 1, 0)) {  // close
    if (h == owner) stop();
    return 0;
  }
  const int method = REMOTE_SCALARS_METHOD(scalars), ins = REMOTE_SCALARS_INBUFS(scalars), outs = REMOTE_SCALARS_OUTBUFS(scalars);
  if (scalars != REMOTE_SCALARS_MAKE(method, ins, outs) || ins > 1 || outs > 1) return AEE_EBADPARM;
  const remote_buf none = {0, 0}, in = ins ? args[0].buf : none, out = outs ? args[ins].buf : none;
  union {
    StartCall start;
    MapCall map;
    ProbeCall probe;
    LoadCall load;
    RunCall run;
    NetDesc fits;
  } c;
  static const uint16_t sizes[][2] = {
      [CALL_START] = {sizeof(c.start)},  [CALL_MATRIX] = {0, 4},           [CALL_MAP] = {sizeof(c.map)}, [CALL_FITS] = {sizeof(c.fits), 4},
      [CALL_LOAD] = {sizeof(c.load), 4}, [CALL_PROBE] = {sizeof(c.probe)}, [CALL_RUN] = {sizeof(c.run)}};
  if (method < CALL_START || method > CALL_PROBE || in.nLen != sizes[method][0] || (method != CALL_RUN && out.nLen != sizes[method][1])) return AEE_EBADPARM;
  if (method != CALL_START && h != owner) return AEE_EBADSTATE;
  memcpy(&c, in.pv, in.nLen);
  switch (method) {
    case CALL_START:
      return start((unsigned)h, &c.start);
    case CALL_MATRIX:
      *(int32_t*)out.pv = rt_matrix_works();
      return 0;
    case CALL_MAP:
      return map(&c.map);
    case CALL_FITS:
      *(int32_t*)out.pv = net_fits(&c.fits);
      return 0;
    case CALL_PROBE:
      return probe(&c.probe);
    case CALL_LOAD:
      return load(&c.load, out.pv);
    default:
      return run(&c.run, out.pv, out.nLen);
  }
}
