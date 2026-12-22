// Entry points of the DSP library (rife_dsp.idl)
#include <stdlib.h>

#include "net.h"
#include "rife_dsp.h"
#include "rt.h"

AEEResult rife_dsp_open(const char* uri, remote_handle64* h) {
  (void)uri;
  *h = (remote_handle64)malloc(1);
  return *h ? 0 : AEE_ENOMEMORY;
}
AEEResult rife_dsp_close(remote_handle64 h) {
  rt_stop(), net_free();
  free((void*)h);
  return 0;
}
AEEResult rife_dsp_start(remote_handle64 h, uint32 threads, uint32 corner, uint32 rest, uint32* info, int n) {
  return n < 5 ? AEE_EBADPARM : rt_start(threads, corner, rest, (uint32_t*)info);
}
AEEResult rife_dsp_stop(remote_handle64 h) { return rt_stop(), 0; }
AEEResult rife_dsp_map(remote_handle64 h, uint32 fd, uint32 size) { return rt_map(fd, size); }
AEEResult rife_dsp_unmap(remote_handle64 h, uint32 fd) { return rt_unmap(fd); }
AEEResult rife_dsp_load(remote_handle64 h, uint32 fd, uint32 desc, int32* index) {
  uint8_t* p = rt_ptr(fd);
  *index = p ? net_load(p, (const NetDesc*)(p + desc)) : -1;
  return *index < 0 ? AEE_ENOMEMORY : 0;
}
AEEResult rife_dsp_run(remote_handle64 h, int32 index, uint32 first, uint32 last, uint32 slot, double* us, int n) {
  if (last > MAX_BLOCKS || first > last || n < 3 * (int)(last - first + 1)) return AEE_EBADPARM;
  rt_awake(true);
  const int e = net_run(index, first, last, slot, us);
  rt_awake(false);
  return e;
}
