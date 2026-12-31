// Measures what a GPU can do (kernels: src/engine/shaders/measure/probe.slang): probe [<number of the GPU>]
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <thread>

#include "../src/engine/vulkan/rates.h"

extern const char* const kCommit;  // cmake/commit.cmake; "": unknown

using Args = Rates::Args;

static int run(int gpu) {
  Vulkan vk(gpu, ".", true);
  Rates rates(vk);
  const int width = rates.width, height = width / 16;
  const auto probe = [&](const char* kernel) { return Kernel(kernel, {width}); };
  const std::vector<Bind>& ab = rates.ab;
  const auto best = [&](const Program& p, int reps) { return rates.best(p, reps).value; };
  printf("{\"commit\": \"%s\", \"device\": \"%s\", \"on_chip_mb\": %.1f}\n", kCommit, vk.d.name.c_str(), vk.tile_heap() / 1e6);
  // Does the time of arithmetic, and of memory reads, follow the clock that clock.slang reads? Launches of 0.1 to 1 ms with the clock beside them; the
  // clock moves by itself on a laptop. Per 200 MHz: how many, ms, and ms x GHz, which stays the same for work that is limited by the shader cores
  if (vk.instruments.cycles) {
    const struct {
      const char* name;
      Launch l;
    } work[] = {{"multiply-add",
                 vk.launch(Kernel((vk.d.fp16 ? "probe_mad16_" : "probe_mad32_") + std::to_string(width)), "", rates.constants, Args{256}, 1536 * 256 / width)},
                {"read 64 MB", vk.launch(probe("probe_read"), "", ab, Args{4 << 20, 1}, 512 * 256 / width)}};
    for (const auto& w : work) {
      Sampled s(rates.clock, {w.l}, 40);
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
  const auto mad = [&](const char* kind, int lanes, int groups) { return rates.multiply_add(kind, lanes, groups); };
  const auto fp16 = [&](int lanes, int groups) { return vk.d.fp16 ? mad("mad16", lanes, groups).value : 0; };
  const double two = fp16(128, 768), one = fp16(64, 1536), wide = width == 256 ? fp16(256, 384) : two;
  const auto [full, full_mhz] = mad("mad32", width, 98304 / width);
  printf(
      "{\"probe\": \"multiply-add\", \"fp16_tflops\": %.2f, \"fp16_groups_of_two_waves\": %.2f, \"fp16_groups_of_one_wave\": %.2f, \"fp32_tflops\": %.2f, "
      "\"mhz\": %.0f}\n",
      wide, two, one, full, full_mhz);
  printf("{\"probe\": \"empty launch and barrier\", \"us\": %.2f}\n", best({vk.launch("probe_empty", "", ab, Args{0}, 1)}, 500) * 1e3);
  if (rates.has_matrix()) {
    const auto [held, mhz] = rates.matrix("probe_mm", {64});
    const int in_cache = (512 << 10) / (vk.d.M * 32);  // map tiles in half a MB
    printf("{\"probe\": \"%d x %d x 16 matrix steps\", \"on_registers_tflops\": %.2f, \"mhz\": %.0f, \"filters_loaded\": %.2f, \"both_loaded\": %.2f}\n",
           vk.d.M, vk.d.M, held, mhz, rates.matrix("probe_mm_b", {64, 288}).value, rates.matrix("probe_mm_ab", {64, 288, in_cache}).value);
    if (rates.has_matrix8()) printf("{\"probe\": \"16 x 16 x 16 matrix steps on int8\", \"on_registers_tops\": %.2f}\n", rates.matrix("probe_mm8", {64}).value);
  }
  const auto memory = [&](const char* what, size_t kb, const std::vector<Bind>& x) {
    const auto [read, write, copy] = rates.memory(kb, x);
    printf("{\"probe\": \"%s\", \"kb\": %zu, \"read_gb_s\": %.0f, \"mhz\": %.0f, \"write_gb_s\": %.0f, \"copy_gb_s\": %.0f}\n", what, kb, read.value, read.mhz,
           write.value, copy.value);
    fflush(stdout);
  };
  for (const size_t kb : {65536, 8192, 2048, 1024, 512, 256, 64}) memory("buffer", kb, ab);
  if (vk.tile_heap() >= (8 << 20)) {
    size_t at = 0;
    const Buf x = vk.tile_buffer(4 << 20, at), y = vk.tile_buffer(4 << 20, at);
    memory("on-chip memory", 4096, {x, y});
  }
  printf("{\"probe\": \"group memory\", \"read_gb_s\": %.0f}\n",
         768 * 256.0 * 256 * 16 * 16 / best({vk.launch(probe("probe_shared"), "", ab, Args{256}, 768 * 256 / width)}, 4) / 1e6);

  for (const bool linear : {true, false}) {
    constexpr int S = 1024;
    const Img i = rates.filled(S, S, VK_FORMAT_R32G32B32A32_UINT, 16, linear);
    const Launch l = vk.launch(probe("probe_texels"), "", {Bind(i, vk.sampler(Vulkan::NEAREST)), rates.b}, Args{0, 0, S, S}, S / 16, S / height);
    printf("{\"probe\": \"texels of 16 bytes\", \"tiling\": \"%s\", \"gtexels_s\": %.0f}\n", linear ? "rows" : "driver's", S * S * 16. / best({l}, 4) / 1e6);
    fflush(stdout);
  }

  const struct {
    const char* name;
    VkFormat f;
    int bytes;
  } formats[] = {{"rgba8", VK_FORMAT_R8G8B8A8_UNORM, 4}, {"rgba16f", VK_FORMAT_R16G16B16A16_SFLOAT, 8}};
  for (const auto& f : formats) {
    constexpr int S = 2048;
    Rates::Rate g[3] = {};
    for (const Vulkan::SamplerKind kind : {Vulkan::NEAREST, Vulkan::LINEAR, Vulkan::CUBIC}) g[kind] = rates.samples(f.f, f.bytes, kind);
    printf("{\"probe\": \"sampler\", \"format\": \"%s\", \"nearest_gsamples_s\": %.0f, \"bilinear\": %.0f, \"mhz\": %.0f, \"catmull_rom\": %.0f}\n", f.name,
           g[0].value, g[1].value, g[1].mhz, g[2].value);
    // What a sample every n texels costs, as the share of the image that is read from memory at the bandwidth of a dense read
    for (const bool linear : {false, true}) {
      Img im4[4];  // more than any cache together
      for (Img& i : im4) i = rates.filled(S, S, f.f, f.bytes, linear);
      printf("{\"probe\": \"sparse reads\", \"format\": \"%s\", \"tiling\": \"%s\"", f.name, linear ? "rows" : "driver's");
      for (const int n : {1, 2, 4, 8, 16}) {
        Program p;
        for (const Img& i : im4)
          p.push_back(
              vk.launch(probe("probe_stride"), "", {Bind(i, vk.sampler(Vulkan::LINEAR)), rates.b}, Args{n, 0, S, S, 0.3f, 0.3f}, S / n / 16, S / n / height));
        printf(", \"us_every_%d\": %.0f", n, best(p, 1) * 1e3 / 4);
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
