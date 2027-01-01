// What a GPU reaches in kernels that do one thing only (shaders/measure/probe.slang): for rife_measure_gpu, and for bench/probe.cpp, which asks for more
#pragma once
#include <string>
#include <vector>

#include "measure.h"

class Rates {
 public:
  static bool tiled_coefficients(Vulkan& vk, bool together);
  struct Args {  // of probe.slang
    int n, m, w, h;
    float dx, dy;
  };
  struct Rate {
    double value, mhz;  // mhz: of the cores meanwhile, 0 where it cannot be read
  };
  struct Memory {
    Rate read, write, copy;  // GB/s
  };
  explicit Rates(Vulkan& vulkan, bool warm = false);  // warm: something has just kept the GPU busy

  // TFLOPS. kind: mad16 or mad32
  Rate multiply_add(const std::string& kind, int lanes, int groups);
  // TFLOPS, or for integers TOPS, of the engine's matrix step. kind: probe_mm and what it loads, or probe_mm8
  // choose() requires the square 16 x 16 x 16 step even for 16 x 8 kernels.
  bool has_matrix() const { return vk.d.matrix && (vk.d.M == 16 ? vk.d.fp32_sums : vk.d.M == 64 && !vk.d.fp32_sums); }
  bool has_matrix8() const { return has_matrix() && vk.d.M == 16 && vk.d.integers && vk.d.bytes; }
  Rate matrix(const std::string& kind, const Args& x);
  Memory memory(size_t kb, const std::vector<Bind>& x, bool only_read = false);  // the others are 0 then
  // Billion samples per second of an image of 1920 x 1088
  Rate samples(VkFormat format, int texel, Vulkan::SamplerKind kind);

  // ms of a repetition, the fastest of several runs that take `least_ms` together, once the GPU is warm
  Rate best(const Program& p, int reps, const Launch* prepare = nullptr);
  // An image that does not compress: zeros cost no bandwidth
  Img filled(int w, int h, VkFormat format, int texel, bool linear = false);

  double least_ms = 100;
  Vulkan& vk;
  const int width;  // lanes per group for memory and the widest arithmetic test
  Clock clock;
  const Buf a, b, factors;  // a, b: 64 MB
  const std::vector<Bind> ab, constants;

 private:
  static constexpr size_t kBig = size_t{64} << 20;
  std::vector<uint16_t> noise_;  // fp16 values from 0.5 to 1
  bool warm_;
  Rate fast(const Launch& l, int reps);  // `best`, with fewer repetitions where one takes long
  // The rate of `work` per group, with so many groups that a launch takes some tenths of a millisecond: a slow GPU would work for seconds on all of them
  template <class F>
  Rate per_second(double work, int groups, int reps, F launch);
};
