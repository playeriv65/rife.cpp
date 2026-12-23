// Measures what a GPU can do (kernels: bench/shaders/probe.slang): probe [<number of the GPU>]
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <thread>

#include "measure.h"

struct Args {
  int n, m, w, h;
  float dx, dy;
};

static double best_mhz;                                         // the clock of what `best` returned last, 0 where it cannot be read
static double best(Clock& clock, const Program& p, int reps) {  // ms per repetition; at least 0.1 s, the clock rises under load
  Sampled t(clock, Timed::repeated(p, reps), 1);
  double ms = 1e9, total = 0;
  for (int i = 0; i < 6 || total < 100; ++i) {
    const Sampled::Sample v = t.run()[0];
    if (i && v.ms < ms) ms = v.ms, best_mhz = v.mhz;
    total += v.ms;
  }
  return ms / reps;
}
static std::vector<uint16_t> noise(size_t n) {  // fp16 values 0.5 .. 1 that do not compress; zero images cost no bandwidth
  std::vector<uint16_t> v(n);
  uint32_t z = 1;
  for (uint16_t& x : v) z = z * 1664525 + 1013904223, x = (uint16_t)(0x3800 + (z >> 22));
  return v;
}

static void fill(Vulkan& vk, const Img& i, const std::vector<uint16_t>& data) {
  const size_t bytes = static_cast<size_t>(i.w) * i.h * i.texel;
  const Buf b = vk.buffer(bytes, true);
  std::copy_n(reinterpret_cast<const char*>(data.data()), bytes, b.host);
  vk.run([&](VkCommandBuffer c) { vk.copy(c, b, 0, i); });
}

static int run(int gpu) {
  Vulkan vk(gpu, ".", true);
  Clock clock(vk);
  printf("{\"device\": \"%s\", \"on_chip_mb\": %.1f}\n", vk.d.name.c_str(), vk.tile_heap() / 1e6);
  const size_t big = 64 << 20;
  const Buf a = vk.buffer(big), b = vk.buffer(big);
  const std::vector<uint16_t> data = noise(big / 2);
  vk.upload(a, data.data(), big);
  const Buf half = vk.buffer(512);
  vk.upload(half, data.data(), 512);
  const std::vector<Bind> ab = {a, b}, constants = {a, b, Bind::uniform(half)};

  // Does the time of arithmetic, and of memory reads, follow the clock that clock.slang reads? Launches of 0.1 to 1 ms with the clock beside them; the
  // clock moves by itself on a laptop. Per 200 MHz: how many, ms, and ms x GHz, which stays the same for work that is limited by the shader cores
  if (vk.instruments.cycles) {
    const struct {
      const char* name;
      Launch l;
    } work[] = {{"multiply-add", vk.launch("probe_mad16_256", "", constants, Args{256}, 1536)},
                {"read 64 MB", vk.launch("probe_read", "", ab, Args{4 << 20, 1}, 512)}};
    for (const auto& w : work) {
      Sampled s(clock, {w.l}, 40);
      std::map<int, std::vector<double>> at;
      for (int i = 0; i < 40; ++i) {
        for (const auto& [ms, mhz] : s.run())
          if (mhz > 0) at[(int)(mhz / 200) * 200].push_back(ms * mhz / 1e3), at[-(int)(mhz / 200) * 200].push_back(ms);
        if (i % 4 == 3) std::this_thread::sleep_for(std::chrono::milliseconds(60));
      }
      printf("{\"probe\": \"%s against the clock\", \"mhz_n_ms_cycles\": [", w.name);
      bool first = true;
      for (auto& [mhz, v] : at)
        if (mhz > 0 && v.size() > 5) {
          std::vector<double>& ms = at[-mhz];
          std::sort(v.begin(), v.end()), std::sort(ms.begin(), ms.end());
          printf("%s[%d, %zu, %.3f, %.3f]", first ? "" : ", ", mhz, v.size(), ms[ms.size() / 2], v[v.size() / 2]), first = false;
        }
      printf("]}\n");
      fflush(stdout);
    }
  }
  const auto mad = [&](const std::string& k, int lanes, int groups) {
    const int n = 256;
    return groups * (double)lanes * n * 128 * 2 / best(clock, {vk.launch("probe_" + k + "_" + std::to_string(lanes), "", constants, Args{n}, groups)}, 10) /
           1e9;
  };
  const double fp16 = mad("mad16", 256, 384), two = mad("mad16", 128, 768), one = mad("mad16", 64, 1536), full = mad("mad32", 256, 384);
  printf(
      "{\"probe\": \"multiply-add\", \"fp16_tflops\": %.2f, \"fp16_groups_of_two_waves\": %.2f, \"fp16_groups_of_one_wave\": %.2f, \"fp32_tflops\": %.2f, "
      "\"mhz\": %.0f}\n",
      fp16, two, one, full, best_mhz);
  printf("{\"probe\": \"empty launch and barrier\", \"us\": %.2f}\n", best(clock, {vk.launch("probe_empty", "", ab, Args{0}, 1)}, 500) * 1e3);
  if (vk.d.matrix) {
    const std::vector<Bind> mm = {a, b, a};
    const double flops = vk.d.M * vk.d.N * 16 * 2;
    const auto rate = [&](const std::string& k, const Args& x) {
      return 768.0 * x.n * 4 * flops / best(clock, {vk.launch(Kernel(k + "_" + std::to_string(vk.d.M), {}, vk.d.lanes), "", mm, x, 768)}, 10) / 1e9;
    };
    const double held = rate("probe_mm", {64}), mhz = best_mhz, filters = rate("probe_mm_b", {64, 288});
    const int in_cache = (512 << 10) / (vk.d.M * 32);  // map tiles in half a MB
    printf("{\"probe\": \"%d x %d x 16 matrix steps\", \"on_registers_tflops\": %.2f, \"mhz\": %.0f, \"filters_loaded\": %.2f, \"both_loaded\": %.2f}\n",
           vk.d.M, vk.d.N, held, mhz, filters, rate("probe_mm_ab", {64, 288, in_cache}));
  }
  const auto memory = [&](const char* what, size_t kb, const std::vector<Bind>& x) {
    // A range larger than the caches is read and written once per launch: launches of a few rounds would find a part of it in the cache
    const bool once = kb > 8192;
    const int items = (int)(kb * 64), rounds = once ? 1 : 4, groups = once ? (int)(kb / 128) : 2048, written = once ? (int)(kb / 4) : 4096;
    const double r = groups * 256.0 * 32 * rounds * 16 / best(clock, {vk.launch("probe_read", "", x, Args{items, rounds}, groups)}, 4) / 1e6, mhz = best_mhz;
    const double bytes = written * 256.0 * 16, w = bytes / best(clock, {vk.launch("probe_write", "", x, Args{items}, written)}, 4) / 1e6;
    printf("{\"probe\": \"%s\", \"kb\": %zu, \"read_gb_s\": %.0f, \"mhz\": %.0f, \"write_gb_s\": %.0f, \"copy_gb_s\": %.0f}\n", what, kb, r, mhz, w,
           2 * bytes / best(clock, {vk.launch("probe_copy", "", x, Args{items}, written)}, 4) / 1e6);
    fflush(stdout);
  };
  for (const size_t kb : {65536, 8192, 2048, 1024, 512, 256, 64}) memory("buffer", kb, ab);
  if (vk.tile_heap()) {
    size_t at = 0;
    const Buf x = vk.tile_buffer(4 << 20, at), y = vk.tile_buffer(4 << 20, at);
    memory("on-chip memory", 4096, {x, y});
  }
  printf("{\"probe\": \"group memory\", \"read_gb_s\": %.0f}\n",
         768 * 256.0 * 256 * 16 * 16 / best(clock, {vk.launch("probe_shared", "", ab, Args{256}, 768)}, 4) / 1e6);

  const struct {
    const char* name;
    VkFormat f;
    int bytes;
  } formats[] = {{"rgba8", VK_FORMAT_R8G8B8A8_UNORM, 4}, {"rgba16f", VK_FORMAT_R16G16B16A16_SFLOAT, 8}};
  for (const auto& f : formats) {
    const int W = 1920, H = 1088, S = 2048;
    double g[3], mhz = 0;
    const Img im = vk.image(W, H, f.f, f.bytes);
    fill(vk, im, data);
    for (const Vulkan::SamplerKind kind : {Vulkan::NEAREST, Vulkan::LINEAR, Vulkan::CUBIC}) {
      const Bind image(im, vk.sampler(kind));
      g[kind] =
          W * H * 16.0 / best(clock, {vk.launch("probe_sample", "", {image, b}, Args{0, kind == Vulkan::CUBIC, W, H, 0.3f, 0.7f}, W / 16, H / 16)}, 4) / 1e6;
      if (kind == Vulkan::LINEAR) mhz = best_mhz;
    }
    printf("{\"probe\": \"sampler\", \"format\": \"%s\", \"nearest_gsamples_s\": %.0f, \"bilinear\": %.0f, \"mhz\": %.0f, \"catmull_rom\": %.0f}\n", f.name,
           g[0], g[1], mhz, g[2]);
    // What a sample every n texels costs, as the share of the image that is read from memory at the bandwidth of a dense read
    for (const bool linear : {false, true}) {
      Img im4[4];  // more than any cache together
      for (Img& i : im4) i = vk.image(S, S, f.f, f.bytes, linear), fill(vk, i, data);
      printf("{\"probe\": \"sparse reads\", \"format\": \"%s\", \"tiling\": \"%s\"", f.name, linear ? "rows" : "driver's");
      for (const int n : {1, 2, 4, 8, 16}) {
        Program p;
        for (const Img& i : im4)
          p.push_back(vk.launch("probe_stride", "", {Bind(i, vk.sampler(Vulkan::LINEAR)), b}, Args{n, 0, S, S, 0.3f, 0.3f}, S / n / 16, S / n / 16));
        printf(", \"us_every_%d\": %.0f", n, best(clock, p, 1) * 1e3 / 4);
      }
      printf("}\n");
      fflush(stdout);
    }
  }
  return 0;
}

int main(int argc, char** argv) {
  try {
    return run(argc > 1 ? std::atoi(argv[1]) : 0);
  } catch (const std::exception& e) {
    std::fprintf(stderr, "%s\n", e.what());
    return 1;
  }
}
