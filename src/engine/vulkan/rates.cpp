#include "rates.h"

#include <algorithm>

#include "../../core/failure.h"

namespace {

std::vector<uint16_t> noise(size_t n) {
  std::vector<uint16_t> v(n);
  uint32_t z = 1;
  for (uint16_t& x : v) z = z * 1664525 + 1013904223, x = static_cast<uint16_t>(0x3800 + (z >> 22));
  return v;
}

}  // namespace

Rates::Rates(Vulkan& vulkan, bool warm)
    : vk(vulkan),
      width(vulkan.d.group_lanes < 256 ? 128 : 256),
      clock(vulkan),
      a(vulkan.buffer(kBig)),
      b(vulkan.buffer(kBig)),
      half(vulkan.buffer(512)),
      ab{a, b},
      constants{a, b, Bind::uniform(half)},
      noise_(noise(kBig / 2)),
      warm_(warm) {
  vk.upload(a, noise_.data(), kBig);
  vk.upload(half, noise_.data(), 512);
}

Rates::Rate Rates::best(const Program& p, int reps) {
  Sampled t(clock, Timed::repeated(p, reps), 1);
  WarmUp warm_up;
  if (!warm_) keep_busy(warm_up, [&] { return std::vector<double>{t.run()[0].ms}; });
  warm_ = true;
  Rate r{1e9, 0};
  double total = 0;
  for (int i = 0; i < 2 || (i < 6 && total < 400) || total < least_ms; ++i) {
    const Sampled::Sample v = t.run()[0];
    if (v.ms <= 0) throw Failure(RIFE_FAILED, "the GPU timestamp did not advance during the measurement");
    if (i && v.ms < r.value) r = {v.ms, v.mhz > 0 ? v.mhz : r.mhz};  // a short run can lie between two marks of the clock
    total += v.ms;
  }
  r.value /= reps;
  return r;
}

Rates::Rate Rates::fast(const Launch& l, int reps) {
  const double ms = Timed(vk, {l}, 1).ms();
  return best({l}, ms > 0 ? static_cast<int>(std::clamp(10 / ms, 1., static_cast<double>(reps))) : reps);
}

template <class F>
Rates::Rate Rates::per_second(double work, int groups, int reps, F launch) {
  int n = 1;
  while (n < groups && Timed(vk, {launch(n)}, 1).ms() < 0.4) n = std::min(4 * n, groups);
  const Rate r = fast(launch(n), reps);
  return {n * work / r.value * 1e3, r.mhz};
}

Rates::Rate Rates::multiply_add(const std::string& kind, int lanes, int groups) {
  constexpr int n = 256;
  const Kernel kernel("probe_" + kind + "_" + std::to_string(lanes));
  Rate r = per_second(static_cast<double>(lanes) * n * 128 * 2, groups, 10,
                      [&](int g) { return vk.launch(kernel, "", constants, Args{n, 0, 0, 0, 0, 0}, static_cast<uint32_t>(g)); });
  r.value /= 1e12;
  return r;
}

Rates::Rate Rates::matrix(const std::string& kind, const Args& x) {
  const Kernel kernel(kind + "_" + std::to_string(vk.d.M), {}, vk.d.lanes);
  Rate r = per_second(x.n * 4. * vk.d.M * vk.d.M * 16 * 2, 768, 10, [&](int g) { return vk.launch(kernel, "", {a, b, a}, x, static_cast<uint32_t>(g)); });
  r.value /= 1e12;
  return r;
}

Rates::Memory Rates::memory(size_t kb, const std::vector<Bind>& x, bool only_read) {
  // A range larger than the caches is read and written once per launch: launches of a few rounds would find a part of it in the cache
  const bool once = kb > 8192;
  const int items = static_cast<int>(kb * 64), rounds = once ? 1 : 4;
  const auto groups = static_cast<uint32_t>(once ? kb / 128 : 2048), written = static_cast<uint32_t>(once ? kb / 4 : 4096);
  const auto rate = [&](const char* kernel, const Args& args, uint32_t g, double bytes) {
    Rate r = fast(vk.launch(Kernel(kernel, {width}), "", x, args, g * (256 / width)), 4);
    r.value = bytes / r.value / 1e6;
    return r;
  };
  const Args whole{items, 0, 0, 0, 0, 0};
  const double bytes = written * 256.0 * 16;
  const Rate read = rate("probe_read", {items, rounds, 0, 0, 0, 0}, groups, groups * 256.0 * 32 * rounds * 16);
  if (only_read) return {read, {}, {}};
  return {read, rate("probe_write", whole, written, bytes), rate("probe_copy", whole, written, 2 * bytes)};
}

Img Rates::filled(int w, int h, VkFormat format, int texel, bool linear) {
  const Img i = vk.image(w, h, format, texel, linear);
  const size_t bytes = static_cast<size_t>(w) * h * texel;
  const Buf from = vk.buffer(bytes, true);
  std::copy_n(reinterpret_cast<const char*>(noise_.data()), bytes, from.host);
  vk.run([&](VkCommandBuffer c) { vk.copy(c, from, 0, i); });
  return i;
}

Rates::Rate Rates::samples(VkFormat format, int texel, Vulkan::SamplerKind kind) {
  constexpr int W = 1920, H = 1088;
  const Bind image(filled(W, H, format, texel), vk.sampler(kind));
  const Args x{0, kind == Vulkan::CUBIC, W, H, 0.3f, 0.7f};
  const int height = width / 16;
  Rate r = per_second(W * 16. * height, H / height, 4,
                      [&](int rows) { return vk.launch(Kernel("probe_sample", {width}), "", {image, b}, x, W / 16, static_cast<uint32_t>(rows)); });
  r.value /= 1e9;
  return r;
}

rife_rates Engine::measure(int gpu, const std::string& kernels, bool briefly) {
  Vulkan vk(gpu, "", true, kernels);
  Rates rates(vk, briefly);  // which comes after a look at the levels
  rates.least_ms = briefly ? 100 : 400;
  const Rates::Rate widest = rates.multiply_add(vk.d.fp16 ? "mad16" : "mad32", rates.width, 98304 / rates.width);
  const Rates::Memory memory = rates.memory(65536, rates.ab, briefly);
  rife_rates r{};
  (vk.d.fp16 ? r.fp16_tflops : r.fp32_tflops) = widest.value, r.megahertz = widest.mhz;
  r.read_gb_s = memory.read.value, r.write_gb_s = memory.write.value, r.copy_gb_s = memory.copy.value;
  if (briefly) return r;
  if (vk.d.fp16) r.fp32_tflops = rates.multiply_add("mad32", rates.width, 98304 / rates.width).value;
  if (rates.has_matrix()) r.matrix_tflops = rates.matrix("probe_mm", {64, 0, 0, 0, 0, 0}).value;
  if (vk.d.integers && vk.d.bytes) r.matrix_int8_tops = rates.matrix("probe_mm8", {64, 0, 0, 0, 0, 0}).value;
  r.gsamples_s = rates.samples(VK_FORMAT_R8G8B8A8_UNORM, 4, Vulkan::LINEAR).value;
  return r;
}
