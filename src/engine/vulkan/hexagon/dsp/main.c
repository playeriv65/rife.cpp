// Entry points of the DSP library (rife_dsp.idl)
#include <stdlib.h>
#include <string.h>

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
AEEResult rife_dsp_start(remote_handle64 h, uint32 corner, uint32 most) { return rt_start(corner, most); }
AEEResult rife_dsp_matrix(remote_handle64 h, int32* works) {
  *works = rt_matrix_works();
  return 0;
}
AEEResult rife_dsp_map(remote_handle64 h, uint32 fd, uint32 size) { return rt_map(fd, size); }
AEEResult rife_dsp_fits(remote_handle64 h, const unsigned char* desc, int bytes, int32* yes) {
  NetDesc d;
  if (bytes != sizeof(d)) return AEE_EBADPARM;
  memcpy(&d, desc, sizeof(d));
  *yes = net_fits(&d);
  return 0;
}
AEEResult rife_dsp_load(remote_handle64 h, uint32 fd, uint32 desc, int32* index) {
  uint8_t* p = rt_ptr(fd);
  *index = p ? net_load(p, (const NetDesc*)(p + desc)) : -1;
  return *index < 0 ? AEE_ENOMEMORY : 0;
}
AEEResult rife_dsp_run(remote_handle64 h, int32 index, uint32 first, uint32 last, uint32 slot, double* us, int n) {
  if (last > MAX_BLOCKS || first > last || n < 3 * (int)(last - first + 1)) return AEE_EBADPARM;
  return net_run(index, first, last, slot, us);
}
