#include "rates.h"

#include <algorithm>
#include <array>
#include <map>
#include <mutex>

#include "../../core/failure.h"
#include "network.h"

namespace {

constexpr bool prefer_tiles(const std::array<double, 3>& rows, const std::array<double, 3>& tiled) {
  int wins = 0;
  for (size_t i = 0; i < rows.size(); ++i) wins += tiled[i] < rows[i];
  return wins >= 2;
}
static_assert(!prefer_tiles({1, 1, 4}, {2, 2, 2}));
static_assert(prefer_tiles({2, 2, 2}, {1, 1, 4}));
static_assert(!prefer_tiles({1, 1, 1}, {1, 1, 1}));

std::vector<uint16_t> noise(size_t n) {
  std::vector<uint16_t> v(n);
  uint32_t z = 1;
  for (uint16_t& x : v) z = z * 1664525 + 1013904223, x = static_cast<uint16_t>(0x3800 + (z >> 22));
  return v;
}

}  // namespace

// Time writing one coefficient image and sampling two, once per device. Use a strip of
// a 4K picture. Narrower rows can hide the cost of sampling two frames.
bool Rates::tiled_coefficients(Vulkan& vk, bool together) {
  using namespace kernel_arguments;
  static std::mutex lock;
  static std::map<std::pair<std::string, bool>, bool> choices;
  const auto key = std::make_pair(vk.d.uuid, together);
  const std::lock_guard<std::mutex> held(lock);
  if (const auto it = choices.find(key); it != choices.end()) return it->second;

  constexpr int w = 3840;
  const int h = together ? 96 : 384, planes = together ? 3 : 1, texel = together ? 8 : 2;
  const VkFormat format = together ? VK_FORMAT_R16G16B16A16_SFLOAT : VK_FORMAT_R16_SFLOAT;
  const auto linear = vk.sampler(Vulkan::LINEAR);
  const Img input = vk.image(w, h, VK_FORMAT_R8_UNORM, 1);
  const Buf scratch = vk.buffer(w * h * planes, false, false);
  const auto data = noise(w * h / 2);
  vk.upload(scratch, data.data(), w * h);
  vk.run([&](VkCommandBuffer c) { vk.copy(c, scratch, 0, input); });
  const Bind source(input, linear);
  const Bind zero(vk.image(1, 1, VK_FORMAT_R16_SFLOAT, 2), linear);
  OutputArgs out = {};
  out.h = h, out.w = w, out.pitch = w / 4, out.codes = 255;
  out.inv = {1.f / w, 1.f / static_cast<float>(h)}, out.size = {w, static_cast<float>(h)}, out.sub = {1, 1};
  out.at = {0, h * out.pitch, 2 * h * out.pitch, 0};
  out.flow.to_net = {1, 1}, out.flow.last = 1, out.flow.t = 0.5f;
  const Kernel output("output", {0, 0, 0, BSPLINE, 4, planes, 0}, Frames::output_lanes(vk));
  const auto trial = [&](bool tiled) {
    const auto plane = [&](Img& image) {
      Buf buffer;
      image = tiled ? vk.image(w, h, format, texel) : vk.images(w, h, {{format, texel}}, &buffer)[0];
      const CoefficientArgs args = {h, w, static_cast<int>(image.pitch / (together ? 16 : 8)), 1.f};
      return vk.launch("coefficients_" + std::to_string(planes) + (tiled ? "_image" : ""), "", {source, source, source, tiled ? Bind(image) : Bind(buffer)},
                       args, ::tiles(w, COEFFICIENTS_W), ::tiles(h, COEFFICIENTS_H));
    };
    Img previous, image;
    vk.run(Program{plane(previous)});
    const auto write = plane(image);
    const Bind a(image, linear), b(previous, linear);
    const auto read = vk.launch(output, "", {scratch, zero, a, a, a, b, b, b, zero, zero, zero, zero, zero, zero}, out, w / 64, h / 8);
    return Timed(vk, {write, read}, 2);
  };
  auto rows = trial(false), tiles = trial(true);
  rows.ms(), tiles.ms();
  std::array<double, 3> a{}, b{};
  for (size_t i = 0; i < a.size(); ++i) {
    a[i] = rows.ms();
    b[i] = tiles.ms();
  }
  return choices[key] = prefer_tiles(a, b);
}

Rates::Rates(Vulkan& vulkan, bool warm)
    : vk(vulkan),
      width(vulkan.d.group_lanes < 256 ? 128 : 256),
      clock(vulkan),
      a(vulkan.buffer(kBig)),
      b(vulkan.buffer(kBig)),
      factors(vulkan.buffer(512)),
      ab{a, b},
      constants{a, b, Bind::uniform(factors)},
      noise_(noise(kBig / 2)),
      warm_(warm) {
  vk.upload(a, noise_.data(), kBig);
  float k[128];
  for (size_t i = 0; i < 128; ++i) k[i] = 0.5f + (noise_[i] & 1023) / 2048.f;
  vk.upload(factors, k, sizeof(k));
}

Rates::Rate Rates::best(const Program& p, int reps, const Launch* prepare) {
  Program all = Timed::repeated(p, reps);
  if (prepare) all.insert(all.begin(), *prepare);
  Sampled t(clock, all, 1, prepare != nullptr);
  WarmUp warm_up;
  if (!warm_) keep_busy(warm_up, [&] { return std::vector<double>{t.run()[0].ms}; });
  warm_ = true;
  Rate r{1e9, 0};
  double total = 0;
  for (int i = 0; i < 2 || (i < 6 && total < 400) || total < least_ms; ++i) {
    Sampled::Sample v = t.run()[0];
    if (prepare) v.ms -= t.launch.front().ms;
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
  const auto groups = static_cast<uint32_t>(once ? kb / 128 : 2048), written = static_cast<uint32_t>(items / width);
  // Tile data is discarded after each submission. Fill it before the timed launches in that same command buffer.
  const bool tile = x[0].buffer.buffer != a.b;
  const Args whole{items, 0, 0, 0, 0, 0};
  Launch fill;
  if (tile) fill = vk.launch(Kernel("probe_copy", {width}), "", {a, x[0]}, whole, written);
  const auto rate = [&](const char* kernel, const std::vector<Bind>& buffers, const Args& args, uint32_t g, double bytes, int reps) {
    const Launch l = vk.launch(Kernel(kernel, {width}), "", buffers, args, g);
    Rate r = tile ? best({l}, reps, &fill) : fast(l, reps);
    r.value = bytes / r.value / 1e6;
    return r;
  };
  const Rate read = rate("probe_read", {x[0], b}, {items, rounds, 0, 0, 0, 0}, groups * (256 / width), groups * 256.0 * 32 * rounds * 16, 4);
  if (only_read) return {read, {}, {}};
  // One writer per item. Repeat with a barrier between launches for the small ranges.
  const int reps = once ? 4 : (65536 / static_cast<int>(kb));
  const double bytes = items * 16.;
  return {read, rate("probe_write", x, whole, written, bytes, reps), rate("probe_copy", x, whole, written, 2 * bytes, reps)};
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
  if (kind != Vulkan::NEAREST && !vk.filters(format, kind)) return {};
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
  if (rates.has_matrix8()) r.matrix_int8_tops = rates.matrix("probe_mm8", {64, 0, 0, 0, 0, 0}).value;
  r.gsamples_s = rates.samples(VK_FORMAT_R8G8B8A8_UNORM, 4, Vulkan::LINEAR).value;
  return r;
}
