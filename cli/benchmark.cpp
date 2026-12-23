#include "benchmark.h"

#include <chrono>
#include <cmath>
#include <cstdint>
#include <memory>
#include <thread>
#include <vector>

#include "../src/core/check.h"
#include "../src/core/model.h"
#include "../src/core/timeline.h"
#include "../src/core/times.h"
#include "network.h"

namespace {

// A pattern that moves by (7, 4) pixels per frame, YUV 4:2:0 with 8 bits
std::vector<char> picture(int w, int h, int n) {
  std::vector<char> data;
  data.reserve(static_cast<size_t>(w) * h * 2);
  std::vector<float> row(w);
  for (int x = 0; x < w; ++x) row[x] = 60 * std::sin(static_cast<float>(x - 7 * n) / 23.f);
  for (int y = 0; y < h; ++y) {
    const float column = std::cos(static_cast<float>(y - 4 * n) / 17.f);
    for (int x = 0; x < w; ++x) data.push_back(static_cast<char>(static_cast<int>(120 + row[x] * column)));
  }
  data.resize(data.size() + size_t{2} * ((w + 1) / 2) * ((h + 1) / 2), static_cast<char>(-128));
  return data;
}

// How close a picture of this GPU is to the one that the model file says; the best level
double check(const Benchmark& b, const Model& model) {
  const rife_video video{Check::kWidth, Check::kHeight, 8, 1, 1, 0};
  const Network network(b.model, b.gpu, video, false, RIFE_ALL_PARTS & ~model.check_parts);
  std::vector<uint8_t> frames[2], out;
  rife_frame f[2] = {};
  for (int n = 0; n < 2; ++n)
    frames[n] = Check::frame(n), f[n].id = static_cast<uint64_t>(n), planes(video, static_cast<const uint8_t*>(frames[n].data()), f[n]);
  out.resize(frames[0].size());
  rife_output o{};
  planes(video, out.data(), o);
  network.interpolate(f[0], f[1], Check::kTime, network.levels() - 1, o);
  return Check::psnr(out, model.check);
}

}  // namespace

Json benchmark(const Benchmark& b, const Run& run) {
  Json result = Json().add("device", rife_gpu_name(b.gpu)).add("kernels", rife_gpu_kernels(b.gpu));
  if (const Model model(b.model); !model.check.empty()) {
    const double db = check(b, model);
    if (db < Check::kRight)
      throw Error("wrong_picture", std::string(rife_gpu_name(b.gpu)) + " computes wrong pictures, " + std::to_string(std::lround(db)) +
                                       " dB from the right ones instead of " + std::to_string(std::lround(Check::kRight)) + " and more: update its driver");
    result.add("check_db", db);
  }
  const rife_video video{b.width, b.height, 8, 1, 1, 0};
  const Network network(b.model, b.gpu, video, true);
  constexpr int kPictures = 12;
  std::vector<std::vector<char>> pictures;
  for (int n = 0; n < kPictures; ++n) pictures.push_back(picture(b.width, b.height, n));
  const auto frame = [&](int64_t n) {
    // back and forth, so that neighbours stay neighbours; every showing is a frame of its own
    const int64_t at = n % (2 * kPictures - 2);
    rife_frame f{};
    f.id = static_cast<uint64_t>(n);
    planes(video, static_cast<const char*>(pictures[at < kPictures ? at : 2 * kPictures - 2 - at].data()), f);
    return f;
  };

  using Clock = std::chrono::steady_clock;
  const auto ms_since = [](Clock::time_point t) { return std::chrono::duration<double, std::milli>(Clock::now() - t).count(); };
  const Step step(24000, std::llround(b.fps * 1000));
  std::vector<char> out(pictures[0].size());
  rife_output o{};
  planes(video, out.data(), o);
  Json::Array items;
  int64_t shown = 0;  // source frames before this level's
  for (int level = 0; level < network.levels(); ++level) {
    Times calls, gpu;
    const auto count = static_cast<int64_t>(b.seconds * b.fps);
    const Clock::time_point begin = Clock::now();
    for (int64_t n = 0; n < count && !cancelled(); ++n) {
      const Position at = step.at(n);
      if (at.t == 0) continue;  // shown as it is
      // At its time, as a player asks: between frames the GPU rests and lowers its clock
      std::this_thread::sleep_until(begin + std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(static_cast<double>(n) / b.fps)));
      const Clock::time_point from = Clock::now();
      network.interpolate(frame(shown + at.frame), frame(shown + at.frame + 1), at.t, level, o);
      calls.add(ms_since(from), 1e3 / b.fps), gpu.add(o.milliseconds, 0);
      run.progress((level + static_cast<double>(n) / static_cast<double>(count)) / network.levels(),
                   (network.levels() - level) * b.seconds - ms_since(begin) / 1e3);
    }
    if (cancelled()) break;
    shown += step.at(count).frame + 2;
    items.push_back(Json()
                        .add("id", std::to_string(level))
                        .add("frames", static_cast<int64_t>(calls.ms.size()))
                        .add("mean_ms", calls.mean())
                        .add("p90_ms", at_share(calls.ms, 0.9))
                        .add("p95_ms", at_share(calls.ms, 0.95))
                        .add("p99_ms", at_share(calls.ms, 0.99))
                        .add("max_ms", at_share(calls.ms, 1))
                        .add("late", calls.late_share())
                        .add("gpu_mean_ms", gpu.mean()));
  }
  run.progress(1, 0);
  return result.add("items", items);
}
