// One-based output numbers, including warmup. Each key names one pair, time and exit.
#pragma once
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <stdexcept>
#include <tuple>
#include <vector>
#include "../src/engine/vulkan/network.h"

struct Pictures {
  using Key = std::tuple<int, int, float>;  // last block, older slot, time
  using Sample = std::array<uint32_t, 384>;
  struct Run {
    int first, last, largest;
  };
  int checked = 0, wrong = 0;
  std::vector<Run> runs;
  std::map<Key, Sample> first;

  void add(Key key, const Sample& sample, int bytes, int tolerance) {
    ++checked;
    const auto& reference = first.try_emplace(key, sample).first->second;
    if (std::memcmp(reference.data(), sample.data(), sizeof(sample)) == 0) return;
    int largest = 0;
    const int mask = bytes == 1 ? 255 : 65535;
    for (size_t i = 0; i < sample.size(); ++i)
      for (int shift = 0; shift < 32; shift += 8 * bytes) {
        const int a = (reference[i] >> shift) & mask, b = (sample[i] >> shift) & mask;
        largest = std::max(largest, std::abs(a - b));
      }
    if (largest <= tolerance) return;
    fail(largest);
  }
  void fail(int largest) {
    if (runs.empty() || runs.back().last != checked) ++wrong;
    if (runs.empty() || runs.back().last + 1 != checked) runs.push_back({checked, checked, largest});
    runs.back().last = checked;
    runs.back().largest = std::max(runs.back().largest, largest);
  }
};

// The fence of the measurement makes the samples visible. No extra submission or wait.

#ifdef RIFE_SAMPLES
const std::map<std::string, Spirv>& sample_kernels();
#endif

class PictureSamples {
 public:
  PictureSamples(Vulkan& vk, const Frames& frames, bool rounded = false) : bytes(frames.plane[0].bytes) {
    if (rounded) allow_rounding(frames);
#ifdef RIFE_SAMPLES
    vk.add(sample_kernels());
    Pictures::Sample positions{};
    size_t i = 0;
    for (const auto& p : frames.plane) {
      const int width = std::max(1, p.size.w * p.bytes / 4);
      for (int n = 0; n < 128; ++n) {
        const int y = ((2 * n + 1) * p.size.h) / 256;
        const int x = ((73 * n + 19) % 128) * width / 128;
        positions[i++] = p.at + y * p.row_words + x;
      }
    }
    const Buf indices = vk.buffer(sizeof(positions), true);
    std::memcpy(indices.host, positions.data(), sizeof(positions));
    const Buf buffer = vk.buffer(4 + 40 * sizeof(positions), true);
    data = buffer.host;
    std::memset(data, 0, 4);
    launch = vk.launch("picture_samples", "picture samples", {frames.output, indices, buffer}, std::vector<char>{}, 1);
#else
    (void)vk;
#endif
  }

  void allow_rounding(const Frames& frames) { tolerance = static_cast<int>(frames.codes) / 255; }
  void append_to(Program& p) const {
    if (data) p.push_back(launch);
  }
  void read(Pictures::Key key, int count = 1, int outputs = 1) {
    if (!data) return;
    int n = 0;
    std::memcpy(&n, data, 4);
    if (n != count * outputs || n > 40) throw std::runtime_error("missing output samples");
    for (int i = 0; i < n; ++i) {
      Pictures::Sample sample;
      std::memcpy(sample.data(), data + 4 + i * sizeof(sample), sizeof(sample));
      auto current = key;
      if (outputs == 2) std::get<2>(current) = i % 2 ? 0.8f : 0.4f;
      pictures.add(current, sample, bytes, tolerance);
    }
    std::memset(data, 0, 4);
  }

  bool report() const {
    if (!pictures.checked) return true;
    std::printf(R"({"checked": %d, "wrong": %d, "first_wrong": %d, "tolerance": %d, "wrong_runs": [)", pictures.checked, pictures.wrong,
                pictures.runs.empty() ? 0 : pictures.runs.front().first, tolerance);
    for (const auto& r : pictures.runs)
      std::printf(R"(%s{"first": %d, "last": %d, "largest": %d, "next_right": %s})", &r == &pictures.runs.front() ? "" : ", ", r.first, r.last, r.largest,
                  r.last < pictures.checked ? "true" : "null");
    std::puts("]}");
    std::fflush(stdout);
    return !pictures.wrong;
  }
  Pictures pictures;

 private:
  int bytes, tolerance = 0;
  char* data = nullptr;
  Launch launch;
};
