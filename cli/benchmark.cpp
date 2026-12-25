#include "benchmark.h"

#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <deque>
#include <functional>
#include <future>
#include <map>
#include <memory>
#include <numeric>
#include <thread>
#include <vector>

#include "../src/core/levels.h"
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

using Clock = std::chrono::steady_clock;
double ms_since(Clock::time_point t) { return std::chrono::duration<double, std::milli>(Clock::now() - t).count(); }

// A film of one size that nobody has to read or show
class Film {
 public:
  Film(const Computing& c, int width, int height, double fps)
      : video{width, height, 8, 1, 1, 0, 0, 0, 0}, network(c, video, true), step(24000, std::llround(fps * 1000)) {
    for (int n = 0; n < kPictures; ++n) pictures_.push_back(picture(width, height, n));
    for (auto& o : outputs_) o.resize(pictures_[0].size());
  }

  // How long the GPU works for a new frame when it never waits and keeps its highest clock: the mean over the new frames between the same two source frames, of
  // which the first pays for what the others share
  std::vector<double> without_pause(int level, double ms) {
    constexpr int64_t kLeast = 4;  // pairs of source frames
    std::map<int64_t, Times> pairs;
    std::deque<std::pair<int64_t, std::future<double>>> made;
    const auto finish_oldest = [&] { pairs[made.front().first].add(made.front().second.get(), 0), made.pop_front(); };
    const Clock::time_point begin = Clock::now();
    int64_t call = 0;
    Position at{};
    for (int64_t n = 0; at = step.at(n), (at.t > 0 || at.frame < kLeast || ms_since(begin) < ms) && !cancelled(); ++n) {
      if (at.t == 0) continue;
      if (made.size() == std::size(outputs_)) finish_oldest();
      made.emplace_back(at.frame,
                        std::async(std::launch::async, [&, level, at, out = &outputs_[call++ % std::size(outputs_)]] { return make(level, at, *out); }));
    }
    while (!made.empty()) finish_oldest();
    shown_ += at.frame + 2;
    std::vector<double> means;
    for (const auto& [first, times] : pairs) means.push_back(times.mean());
    return means;
  }

  // Every frame at its time, as a player asks: between frames the GPU rests and lowers its clock
  struct Played {
    Times calls, rest;  // rest: what is not the work of the GPU
  };
  template <class F>
  Played play(int level, double seconds, double fps, const F& progress) {
    Played played;
    const auto count = static_cast<int64_t>(seconds * fps);
    const Clock::time_point first = Clock::now();
    for (int64_t n = 0; n < count && !cancelled(); ++n) {
      const Position at = step.at(n);
      if (at.t == 0) continue;  // shown as it is
      std::this_thread::sleep_until(first + std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(static_cast<double>(n) / fps)));
      const Clock::time_point from = Clock::now();
      const double on_gpu = make(level, at, outputs_[0]), took = ms_since(from);
      played.calls.add(took, 1e3 / fps), played.rest.add(took - on_gpu, 0);
      progress();
    }
    shown_ += step.at(count).frame + 2;
    return played;
  }

  const rife_video video;
  const Network network;
  const Step step;

 private:
  static constexpr int kPictures = 6;
  rife_frame frame(int64_t n) const {
    // back and forth, so that neighbours stay neighbours; every showing is a frame of its own
    const int64_t at = n % (2 * kPictures - 2);
    rife_frame f{};
    f.id = static_cast<uint64_t>(n);
    planes(video, static_cast<const char*>(pictures_[at < kPictures ? at : 2 * kPictures - 2 - at].data()), f);
    return f;
  }
  double make(int level, const Position& at, std::vector<char>& out) const {
    rife_output o{};
    planes(video, out.data(), o);
    network.interpolate(frame(shown_ + at.frame), frame(shown_ + at.frame + 1), at.t, level, o);
    return o.milliseconds;
  }

  std::vector<std::vector<char>> pictures_;
  std::vector<char> outputs_[3];  // one call copies in, one computes, one copies out
  int64_t shown_ = 0;             // source frames before those of this part
};

constexpr double kWarm = 60;  // ms of a first turn, which wakes the GPU up and does not count

Json described(const Computing& c, const Network& network) {
  const rife_gpu& gpu = described_gpu(c.backend, c.gpu);
  Json result = Json().add("device", gpu.name).add("kernels", network.kernels());
  const Model model(c.model);
  for (const rife_check& k : checks_of(gpu))
    if (k.model == model.name + " " + model.date && k.kernels == network.kernels() && !std::strcmp(k.result, "right")) result.add("check_db", k.db);
  return result;
}

Json on_gpu(Json item, const Times& t) {
  return item.add("gpu_mean_ms", t.mean()).add("gpu_p95_ms", at_share(t.ms, 0.95)).add("gpu_p99_ms", at_share(t.ms, 0.99));
}

}  // namespace

Json benchmark(const Benchmark& b, const Run& run) {
  Film film(b.computing, b.width, b.height, b.fps);
  const int levels = film.network.levels();
  std::vector<int> every(levels);
  std::iota(every.begin(), every.end(), 0);
  film.network.prepare(every);
  const Clock::time_point begin = Clock::now();
  const double whole = 1.5 * b.seconds * levels;
  const auto progress = [&] { run.progress(std::min(1., ms_since(begin) / 1e3 / whole), std::max(0., whole - ms_since(begin) / 1e3)); };
  constexpr int kRounds = 5;  // the levels in turn, several times: whatever changes the clock changes it for all of them
  std::vector<Times> gpu(levels);
  for (int round = 0; round <= kRounds; ++round)
    for (int level = 0; level < levels && !cancelled(); ++level, progress())
      for (const double ms : film.without_pause(level, round ? 500 * b.seconds / kRounds : kWarm))
        if (round) gpu[level].add(ms, 0);

  Json::Array items;
  for (int level = 0; level < levels; ++level) {
    const auto [calls, rest] = film.play(level, b.seconds, b.fps, progress);
    if (cancelled()) break;
    items.push_back(on_gpu(Json()
                               .add("id", std::to_string(level))
                               .add("level", film.network.name(level))
                               .add("frames", static_cast<int64_t>(calls.ms.size()))
                               .add("mean_ms", calls.mean())
                               .add("p90_ms", at_share(calls.ms, 0.9))
                               .add("p95_ms", at_share(calls.ms, 0.95))
                               .add("p99_ms", at_share(calls.ms, 0.99))
                               .add("max_ms", at_share(calls.ms, 1))
                               .add("late", calls.late_share())
                               .add("cpu_mean_ms", rest.mean()),
                           gpu[level]));
  }
  run.progress(1, 0);
  return described(b.computing, film.network).add("items", items);
}

Json find_presets(const Computing& c, const Run& run) {
  constexpr double kLoad = 250, kLonger = 500, kPlay = 500;  // ms of a level at full load, and more of it near a limit; of one at the pace of a film
  constexpr int kSizes[] = {1080, 1440, 2160};
  const Model model(c.model);
  Json result;
  Json::Array sizes;
  double processor = 0, done = 0, whole = std::size(kSizes) * 3 * (kWarm + kLoad) + kPlay;  // done and whole: ms of work, about
  const auto progress = [&](double ms) {
    done += ms, whole = std::max(whole, done);
    run.progress(done / whole, (whole - done) / 1e3);
  };

  int hint = -1;
  for (const int lines : kSizes) {
    Film film(c, lines * 16 / 9, lines, PresetSearch::kRates[0]);
    PresetSearch search(Levels(model.levels_for(film.video.width, film.video.height)), hint);
    Json::Array items, presets;
    for (int level = 0; (level = search.next()) >= 0 && !cancelled();) {
      film.network.prepare({level});
      film.without_pause(level, kWarm), progress(kWarm);
      Times gpu;
      const auto look = [&](double ms) {
        for (const double x : film.without_pause(level, ms)) gpu.add(x, 0);
        progress(ms);
        return at_share(gpu.ms, 0.99);
      };
      if (PresetSearch::is_close(look(kLoad))) look(kLonger);
      search.took(level, at_share(gpu.ms, 0.99));
      items.push_back(on_gpu(Json().add("level", film.network.name(level)), gpu));
      // The part of the processor is that of all levels
      if (items.size() == 1 && lines == kSizes[0]) processor = film.play(level, kPlay / 1e3, PresetSearch::kRates[0], [] {}).rest.mean(), progress(kPlay);
    }
    if (cancelled()) return result;
    if (lines == kSizes[0]) result = described(c, film.network);
    hint = search.place();
    for (const int fps : PresetSearch::kRates) {
      Json one = Json().add("fps", fps);
      for (const Preset p : {SMOOTH, BALANCED, QUALITY}) one.add(kPresets[p], film.network.name(search.of(p, fps)));
      presets.push_back(one.add("keeps_up", search.keeps_up(fps)));
    }
    sizes.push_back(Json().add("lines", lines).add("items", items).add("presets", presets));
  }
  run.progress(1, 0);
  return result.add("cpu_mean_ms", processor).add("sizes", sizes);
}
