// The library as the actions use it: failures are errors of the program.
#pragma once
#include <functional>
#include <string>
#include <vector>

#include "rife.h"

// Points a frame or an output at planes without gaps in one piece of memory
template <class Out, class Byte>
void planes(const rife_video& v, Byte* data, Out& out) {
  const ptrdiff_t sample = v.bits > 8 ? 2 : 1, half_w = (v.width + v.subsample_x) >> v.subsample_x, half_h = (v.height + v.subsample_y) >> v.subsample_y;
  out.stride[0] = v.width * sample, out.stride[1] = out.stride[2] = half_w * sample;
  out.plane[0] = data, out.plane[1] = data + out.stride[0] * v.height, out.plane[2] = static_cast<Byte*>(out.plane[1]) + out.stride[1] * half_h;
}

// What the library of this program computes with, and the engine that is a file beside it and counts the GPUs itself
#ifdef RIFE_METAL
constexpr char kBackendHere[] = "metal", kOtherBackend[] = "vulkan";
#else
constexpr char kBackendHere[] = "vulkan", kOtherBackend[] = "cuda";
#endif

int gpu_count(const std::string& backend);  // negative: see rife_error

// A GPU as `backend` counts them, or an error
const rife_gpu& described_gpu(const std::string& backend, int gpu);

// What is known of the pictures that it computes, the oldest first
std::vector<rife_check> checks_of(const rife_gpu& gpu);

// Computes the test picture of a model that is new to the GPU in `rife device.try`, a process that may crash or hang at that, until something came of it
void check_kernels(const std::string& model, int gpu, const std::string& npu_wait);

// Which network computes, and how
struct Computing {
  std::string model;  // file
  int gpu = 0;
  bool named = false;         // by a person: then nothing else replaces it
  std::string level;          // for rife_find_level
  int off = 0;                // rife_options
  std::string output_filter;  // empty: that of the model file
  std::string arithmetic;     // empty: fp16
  int gpu_mhz = 0;            // rife_options.gpu_megahertz
  std::string backend = kBackendHere;
  std::string npu_wait;
  std::string cache = {};  // rife_options; empty: that of the user
};

// rife_level_kernels; r = nullptr: those of the test picture
struct Compiled {
  int done, needed;
};
Compiled compiled(const rife* r, int level);

class Interpolator {
 public:
  Interpolator(const Computing& c, const rife_video& video, bool realtime) : gpu_(c.gpu), r_(open(c, video, realtime)), video_(video) {}
  ~Interpolator() { rife_close(r_); }
  Interpolator(const Interpolator&) = delete;
  Interpolator& operator=(const Interpolator&) = delete;

  // Returns when they are ready; stops when the action is cancelled. meanwhile: called again and again
  void prepare(const std::vector<int>& levels, const std::function<void()>& meanwhile = {}) const;
  Compiled compiled(int level) const { return ::compiled(r_, level); }
  void benchmark_frame(int level) const;
  int gpu() const { return gpu_; }  // that computes: the processor in place of one with wrong pictures
  int levels() const { return rife_levels(r_); }
  std::string name(int level) const { return rife_level_name(r_, level); }
  int level(const std::string& name) const { return rife_find_level(r_, name.c_str()).level; }
  std::string kernels() const { return rife_kernels(r_); }
  // outputs: see rife_interpolate_one_of. beside: another method for the right half (rife_method), or 0
  void interpolate(const rife_frame& a, const rife_frame& b, double t, int level, int outputs, rife_output& out, int beside = 0) const;

 private:
  rife* open(const Computing& c, const rife_video& video, bool realtime);
  int gpu_;
  rife* r_;
  [[maybe_unused]] rife_video video_;
};
