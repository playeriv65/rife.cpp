#include "benchmark.h"

#include <chrono>
#include <cmath>
#include <cstdint>
#include <deque>
#include <functional>
#include <future>
#include <map>
#include <memory>
#include <numeric>
#include <thread>
#include <vector>

#include "../src/core/check.h"
#include "../src/core/model.h"
#include "../src/core/quality.h"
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
  const rife_video video{Check::kWidth, Check::kHeight, 8, 1, 1, 0, 0, 0, 0};
  Computing as_the_file = b.computing;  // whatever else is asked for
  as_the_file.off = RIFE_ALL_PARTS & ~model.check_parts, as_the_file.output_filter.clear(), as_the_file.arithmetic.clear();
  const Network network(as_the_file, video, false);
  network.prepare({network.levels() - 1});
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
  const rife_gpu& gpu_used = described_gpu(b.computing.backend, b.computing.gpu);
  Json result = Json().add("device", gpu_used.name).add("kernels", gpu_used.kernels);
  if (const Model model(b.computing.model); !model.check.empty()) {
    const double db = check(b, model);
    if (db < Check::kRight)
      throw Error("wrong_picture", std::string(gpu_used.name) + " computes wrong pictures, " + std::to_string(std::lround(db)) +
                                       " dB from the right ones instead of " + std::to_string(std::lround(Check::kRight)) + " and more: update its driver");
    result.add("check_db", db);
  }
  const rife_video video{b.width, b.height, 8, 1, 1, 0, 0, 0, 0};
  const Network network(b.computing, video, true);
  std::vector<int> every(network.levels());
  std::iota(every.begin(), every.end(), 0);
  network.prepare(every);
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
  constexpr int64_t kLeast = 4;  // pairs of source frames in a measurement
  int64_t shown = 0;             // source frames before those of this part
  const auto make = [&](int level, const Position& at, std::vector<char>& out) {
    rife_output o{};
    planes(video, out.data(), o);
    network.interpolate(frame(shown + at.frame), frame(shown + at.frame + 1), at.t, level, o);
    return o.milliseconds;
  };

  // How long the GPU works for a new frame when it never waits and keeps its highest clock: the mean over the new frames between the same two source frames, of
  // which the first pays for what the others share
  std::vector<char> outputs[3];  // one call copies in, one computes, one copies out
  for (auto& o : outputs) o.resize(pictures[0].size());
  const auto without_pause = [&](int level, double ms) {
    std::map<int64_t, Times> pairs;
    std::deque<std::pair<int64_t, std::future<double>>> made;
    const auto finish_oldest = [&] { pairs[made.front().first].add(made.front().second.get(), 0), made.pop_front(); };
    const Clock::time_point begin = Clock::now();
    int64_t call = 0;
    Position at{};
    for (int64_t n = 0; at = step.at(n), (at.t > 0 || at.frame < kLeast || ms_since(begin) < ms) && !cancelled(); ++n) {
      if (at.t == 0) continue;
      if (made.size() == std::size(outputs)) finish_oldest();
      made.emplace_back(at.frame, std::async(std::launch::async, make, level, at, std::ref(outputs[call++ % std::size(outputs)])));
    }
    while (!made.empty()) finish_oldest();
    shown += at.frame + 2;
    std::vector<double> means;
    for (const auto& [first, times] : pairs) means.push_back(times.mean());
    return means;
  };
  const Clock::time_point begin = Clock::now();
  const int levels = network.levels();
  const double whole = 1.5 * b.seconds * levels;
  const auto progress = [&] { run.progress(std::min(1., ms_since(begin) / 1e3 / whole), std::max(0., whole - ms_since(begin) / 1e3)); };
  // The levels in turn, several times: whatever changes the clock changes it for all of them. The first turn wakes the GPU up and does not count
  constexpr int kRounds = 5;
  std::vector<Times> gpu(levels);
  for (int round = 0; round <= kRounds; ++round)
    for (int level = 0; level < levels && !cancelled(); ++level, progress())
      for (const double ms : without_pause(level, round ? 500 * b.seconds / kRounds : 60))
        if (round) gpu[level].add(ms, 0);

  std::vector<char> out(pictures[0].size());
  Json::Array items;
  const auto count = static_cast<int64_t>(b.seconds * b.fps);
  for (int level = 0; level < levels; ++level) {
    Times calls, rest;  // rest: what is not the work of the GPU
    const Clock::time_point first = Clock::now();
    for (int64_t n = 0; n < count && !cancelled(); ++n) {
      const Position at = step.at(n);
      if (at.t == 0) continue;  // shown as it is
      // At its time, as a player asks: between frames the GPU rests and lowers its clock
      std::this_thread::sleep_until(first + std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(static_cast<double>(n) / b.fps)));
      const Clock::time_point from = Clock::now();
      const double on_gpu = make(level, at, out), took = ms_since(from);
      calls.add(took, 1e3 / b.fps), rest.add(took - on_gpu, 0);
      progress();
    }
    if (cancelled()) break;
    shown += step.at(count).frame + 2;
    items.push_back(Json()
                        .add("id", std::to_string(level))
                        .add("quality", quality_of(level, levels))
                        .add("frames", static_cast<int64_t>(calls.ms.size()))
                        .add("mean_ms", calls.mean())
                        .add("p90_ms", at_share(calls.ms, 0.9))
                        .add("p95_ms", at_share(calls.ms, 0.95))
                        .add("p99_ms", at_share(calls.ms, 0.99))
                        .add("max_ms", at_share(calls.ms, 1))
                        .add("late", calls.late_share())
                        .add("gpu_mean_ms", gpu[level].mean())
                        .add("gpu_p95_ms", at_share(gpu[level].ms, 0.95))
                        .add("cpu_mean_ms", rest.mean()));
  }
  run.progress(1, 0);
  return result.add("items", items);
}
