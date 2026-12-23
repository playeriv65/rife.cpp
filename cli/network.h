// The library as the actions use it: failures are errors of the program.
#pragma once
#include <string>

#include "rife.h"

// Points a frame or an output at planes without gaps in one piece of memory
template <class Out, class Byte>
void planes(const rife_video& v, Byte* data, Out& out) {
  const ptrdiff_t sample = v.bits > 8 ? 2 : 1, half_w = (v.width + v.subsample_x) >> v.subsample_x, half_h = (v.height + v.subsample_y) >> v.subsample_y;
  out.stride[0] = v.width * sample, out.stride[1] = out.stride[2] = half_w * sample;
  out.plane[0] = data, out.plane[1] = data + out.stride[0] * v.height, out.plane[2] = static_cast<Byte*>(out.plane[1]) + out.stride[1] * half_h;
}

class Network {
 public:
  Network(const std::string& model, int gpu, const rife_video& video, bool realtime, int off = 0) : r_(open(model, gpu, video, realtime, off)) {}
  ~Network() { rife_close(r_); }
  Network(const Network&) = delete;
  Network& operator=(const Network&) = delete;

  int levels() const { return rife_levels(r_); }
  void interpolate(const rife_frame& a, const rife_frame& b, double t, int level, rife_output& out) const;

 private:
  static rife* open(const std::string& model, int gpu, const rife_video& video, bool realtime, int off);
  rife* r_;
};
