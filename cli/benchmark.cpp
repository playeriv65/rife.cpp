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
#include <set>
#include <thread>
#include <vector>

#include "../src/core/benchmark.h"
#include "../src/core/levels.h"
#include "../src/core/model.h"
#include "../src/core/timeline.h"
#include "../src/core/times.h"
#include "../src/core/warm_up.h"
#include "network.h"
#include "scratch.h"

void Interpolator::benchmark_frame(int level) const {
  if (rife_benchmark_frame(r_, level)) throw Error("device_failed", rife_error());
}

namespace {

// A pattern that moves by (7, 4) pixels per frame, 8-bit YUV 4:2:0 or 4:4:4
std::vector<char> picture(int w, int h, int n, bool full = false) {
  std::vector<char> data;
  data.reserve(static_cast<size_t>(w) * h * 2);
  std::vector<float> row(w);
  for (int x = 0; x < w; ++x) row[x] = 60 * std::sin(static_cast<float>(x - 7 * n) / 23.f);
  for (int y = 0; y < h; ++y) {
    const float column = std::cos(static_cast<float>(y - 4 * n) / 17.f);
    for (int x = 0; x < w; ++x) data.push_back(static_cast<char>(static_cast<int>(120 + row[x] * column)));
  }
  data.resize(data.size() + size_t{2} * (full ? w : (w + 1) / 2) * (full ? h : (h + 1) / 2), static_cast<char>(-128));
  return data;
}

using Clock = std::chrono::steady_clock;
double ms_since(Clock::time_point t) { return std::chrono::duration<double, std::milli>(Clock::now() - t).count(); }

std::vector<FrameRate> full_speed(const Benchmark& b, const std::function<void()>& progress) {
  const rife_video video{b.width, b.height, 8, 0, 0, 0, 0, 0, 0};
  const auto first = picture(b.width, b.height, 0, true), second = picture(b.width, b.height, 1, true);
  std::vector<char> made(first.size());
  rife_frame from{}, to{};
  rife_output out{};
  planes(video, first.data(), from), planes(video, second.data(), to), planes(video, made.data(), out);
  const Interpolator network(b.computing, video, false);
  std::vector<FrameRate> rates;
  for (int level = 0; level < network.levels(); ++level) {
    from.id = 1, to.id = 2;
    network.interpolate(from, to, 0.5, level, 1, out);
    const auto frame = [&] {
      if (cancelled()) throw Error("cancelled", "cancelled");
      if (network.gpu() == RIFE_PROCESSOR) {
        ++to.id;
        network.interpolate(from, to, 0.5, level, 1, out);
      } else {
        network.benchmark_frame(level);
      }
    };
    const auto now = [] { return ms_since({}); };
    frame();
    measure_frames(b.seconds, 1, now, frame);
    progress();
    rates.push_back(measure_frames(b.seconds, b.seconds >= 5 ? 240 : 1, now, frame));
    progress();
  }
  return rates;
}

// A film of one size that nobody has to read or show
class Film {
 public:
  Film(const Computing& c, int width, int height, double fps)
      : video{width, height, 8, 1, 1, 0, 0, 0, 0}, network(c, video, true), step(24000, std::llround(fps * 1000)) {
    for (int n = 0; n < kPictures; ++n) pictures_.push_back(picture(width, height, n));
    for (auto& o : outputs_) o.resize(pictures_[0].size());
  }

  // How long the GPU works for a new frame when it never waits and keeps its highest clock, for `span` ms at least: the mean over the new frames between the
  // same two source frames, of which the first pays for what the others share
  std::vector<double> without_pause(int level, WarmUp& warm_up, double span, int enough) {
    std::vector<double> means;
    Times pair;
    int64_t of = 0;
    WarmUp::Step state = WarmUp::WARM;
    std::deque<std::pair<int64_t, std::future<double>>> made;
    const auto finish_oldest = [&] {
      const int64_t first = made.front().first;
      const double ms = made.front().second.get();
      made.pop_front();
      if (first != of && state != WarmUp::ENOUGH) {
        state = warm_up.add(pair.mean(), ms_since({}));
        if (state != WarmUp::WARM) means.push_back(pair.mean());
      }
      if (first != of) pair = {}, of = first;
      pair.add(ms, 0);
    };
    warm_up.begin(ms_since({}), span, enough);
    int64_t call = 0;
    Position at{};
    for (int64_t n = 0; at = step.at(n), state != WarmUp::ENOUGH && !cancelled(); ++n) {
      if (at.t == 0) continue;
      if (made.size() == std::size(outputs_)) finish_oldest();
      made.emplace_back(at.frame,
                        std::async(std::launch::async, [&, level, n, out = &outputs_[call++ % std::size(outputs_)]] { return make(level, n, *out); }));
    }
    while (!made.empty()) finish_oldest();
    shown_ += at.frame + 2;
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
    // A GPU that is too slow does not get to all of them
    for (int64_t n = 0; n < count && (played.calls.ms.empty() || ms_since(first) < 1e3 * seconds) && !cancelled(); ++n) {
      const Position at = step.at(n);
      if (at.t == 0) continue;  // shown as it is
      std::this_thread::sleep_until(first + std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(static_cast<double>(n) / fps)));
      const Clock::time_point from = Clock::now();
      const double on_gpu = make(level, n, outputs_[0]), took = ms_since(from);
      played.calls.add(took, 1e3 / fps), played.rest.add(took - on_gpu, 0);
      progress();
    }
    shown_ += step.at(count).frame + 2;
    return played;
  }

  const rife_video video;
  const Interpolator network;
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
  double make(int level, int64_t n, std::vector<char>& out) const {
    const Position at = step.at(n);
    rife_output o{};
    planes(video, out.data(), o);
    network.interpolate(frame(shown_ + at.frame), frame(shown_ + at.frame + 1), at.t, level, new_frames_beside(n, [&](int64_t m) { return step.at(m); }), o);
    return o.milliseconds;
  }

  std::vector<std::vector<char>> pictures_;
  std::vector<char> outputs_[3];  // one call copies in, one computes, one copies out
  int64_t shown_ = 0;             // source frames before those of this part
};

constexpr int kEnough = 101;  // times of a level: one that is slow does not decide what 99 in 100 keep to

Json described(const Computing& c, const Interpolator& network) {
  const rife_gpu& gpu = described_gpu(c.backend, network.gpu());
  Json result = Json().add("device", gpu.name).add("processor", network.gpu() == RIFE_PROCESSOR).add("kernels", network.kernels());
  const Model model(c.model);
  for (const rife_check& k : checks_of(gpu))
    if (k.model == model.name + " " + model.date && k.kernels == network.kernels() && !std::strcmp(k.result, "right")) result.add("check_db", k.db);
  return result;
}

Json on_gpu(Json item, const Times& t) {
  return item.add("gpu_mean_ms", Json::hundredths(t.mean()))
      .add("gpu_p95_ms", Json::hundredths(at_share(t.ms, 0.95)))
      .add("gpu_p99_ms", Json::hundredths(at_share(t.ms, 0.99)));
}

// What somebody waits for who opens a program for the first time: from opening the network to the first new picture of the best level, with nothing compiled
double first_picture(Computing c, int width, int height) {
  const Scratch empty;
  c.cache = empty.path.u8string();
  const std::vector<char> a = picture(width, height, 0), b = picture(width, height, 1);
  std::vector<char> made(a.size());
  const rife_video video{width, height, 8, 1, 1, 0, 0, 0, 0};
  rife_frame from{}, to{};
  rife_output out{};
  planes(video, a.data(), from), planes(video, b.data(), to), planes(video, made.data(), out);
  from.id = 1, to.id = 2;
  const Clock::time_point begin = Clock::now();
  const Interpolator network(c, video, false);
  network.interpolate(from, to, 0.5, network.levels() - 1, 1, out);
  return ms_since(begin);
}

}  // namespace

Json benchmark(const Benchmark& b, const Run& run) {
  Film film(b.computing, b.width, b.height, b.fps);  // first, as it leaves a note where the user's programs look if the pictures are wrong
  // With an empty cache the fastest kernels would be tried again, in this process: not where they may have crashed
  const bool fastest = film.network.kernels() == described_gpu(b.computing.backend, film.network.gpu()).kernels;
  const double first = fastest ? first_picture(b.computing, b.width, b.height) : 0;
  const int levels = film.network.levels();
  std::vector<int> every(levels);
  std::iota(every.begin(), every.end(), 0);
  const Clock::time_point begin = Clock::now();
  constexpr int kRounds = 5;  // the levels in turn, several times: whatever changes the clock changes it for all of them
  const double whole = 2 + (3.5 * b.seconds + 0.3 * kRounds) * levels;
  const auto progress = [&] { run.progress(std::min(1., ms_since(begin) / 1e3 / whole), std::max(0., whole - ms_since(begin) / 1e3)); };
  const auto rates = full_speed(b, progress);
  film.network.prepare(every);
  std::vector<Times> gpu(levels);
  WarmUp warm_up;
  for (int round = 0; round < kRounds; ++round)
    for (int level = 0; level < levels && !cancelled(); ++level, progress())
      for (const double ms : film.without_pause(level, warm_up, 500 * b.seconds / kRounds, kEnough / kRounds + 1)) gpu[level].add(ms, 0);

  Json::Array items;
  for (int level = 0; level < levels; ++level) {
    const auto [calls, rest] = film.play(level, b.seconds, b.fps, progress);
    if (cancelled()) break;
    const FrameRate& rate = rates.at(level);
    const auto fps = static_cast<int64_t>(std::llround(rate.fps()));
    items.push_back(on_gpu(Json()
                               .add("fps", fps)
                               .add("full_speed", Json().add("fps", fps).add("frames", rate.frames).add("seconds", Json::hundredths(rate.seconds)))
                               .add("id", std::to_string(level))
                               .add("level", film.network.name(level))
                               .add("frames", static_cast<int64_t>(calls.ms.size()))
                               .add("mean_ms", Json::hundredths(calls.mean()))
                               .add("p90_ms", Json::hundredths(at_share(calls.ms, 0.9)))
                               .add("p95_ms", Json::hundredths(at_share(calls.ms, 0.95)))
                               .add("p99_ms", Json::hundredths(at_share(calls.ms, 0.99)))
                               .add("max_ms", Json::hundredths(at_share(calls.ms, 1)))
                               .add("late", calls.late_share())
                               .add("cpu_mean_ms", Json::hundredths(rest.mean())),
                           gpu[level]));
  }
  run.progress(1, 0);
  Json result = described(b.computing, film.network);
  if (fastest) result.add("first_picture_ms", Json::hundredths(first));
  return result.add("settled", warm_up.settled()).add("items", items);
}

namespace {

Json counted(const Compiled& c) { return Json::Array{c.done, c.needed}; }

// The network of a film, which computes its test picture first where a model is new to a GPU
std::unique_ptr<Film> opened(const Computing& c, int lines, const Run& run) {
  auto film = std::async(std::launch::async, [&] { return std::make_unique<Film>(c, lines * 16 / 9, lines, PresetSearch::kRates[0]); });
  while (film.wait_for(std::chrono::milliseconds(20)) != std::future_status::ready)
    if (const Compiled k = compiled(nullptr, 0); k.needed) run.tell("kernels", Json().add("test_picture", counted(k)));
  return film.get();
}

Json rates_of(int gpu) {
  rife_rates r = {};
  if (rife_measure_gpu_briefly(gpu, &r)) throw Error("device_failed", rife_error());
  return rates(r);
}

}  // namespace

Json rates(const rife_rates& r) {
  Json result;
  for (const auto& [name, value] :
       {std::pair("read_gb_s", r.read_gb_s), std::pair("write_gb_s", r.write_gb_s), std::pair("copy_gb_s", r.copy_gb_s),
        std::pair("fp16_tflops", r.fp16_tflops), std::pair("fp32_tflops", r.fp32_tflops), std::pair("matrix_tflops", r.matrix_tflops),
        std::pair("matrix_int8_tops", r.matrix_int8_tops), std::pair("gsamples_s", r.gsamples_s), std::pair("megahertz", r.megahertz)})
    if (value > 0) result.add(name, value);
  return result;
}

Json presets_of(const std::string& model, const std::string& sizes) {
  const Model file(model);
  const Json known = Json::read(sizes);
  Json::Array all;
  for (const Json& size : known.array()) {
    const int lines = static_cast<int>(size["lines"].integer());
    const Levels levels(file.levels_for(lines * 16 / 9, lines));
    PresetSearch search(levels, -1);
    Json::Array items = size["items"].array();
    for (Json& item : items) {
      std::string name = item["level"].string();
      if (name.rfind("full-", 0) == 0) {
        name.replace(0, 4, std::to_string(lines));
        Json::Object fields = item.object();
        for (auto& [key, value] : fields)
          if (key == "level") value = name;
        item = std::move(fields);
      }
      if (name.find('/') != std::string::npos) throw std::runtime_error(no_level(name));
      for (const int level : levels.automatic)
        if (name == name_of(levels.all[level])) search.took(level, item["gpu_p99_ms"].number());
    }
    Json::Array presets;
    for (const int fps : PresetSearch::kRates) {
      Json one = Json().add("fps", fps);
      for (const Preset p : {SMOOTH, BALANCED, QUALITY}) one.add(kPresets[p], name_of(levels.all[search.of(p, fps)]));
      presets.push_back(one.add("keeps_up", search.keeps_up(fps)));
    }
    all.push_back(Json().add("lines", lines).add("items", std::move(items)).add("presets", presets));
  }
  return Json().add("sizes", all);
}

Json find_presets(const Computing& c, bool briefly, const Run& run) {
  // ms of a level at full load, and more of it near a limit; of one at the pace of a film
  const double load = briefly ? 120 : 250, longer = briefly ? 0 : 500, play = briefly ? 0 : 500;
  const std::vector<int> all = briefly ? std::vector<int>{1080} : std::vector<int>{1080, 1440, 2160};
  const Model model(c.model);
  Json result;
  Json::Array sizes;
  double processor = 0;
  const Clock::time_point begin = Clock::now();
  // Every size gets the same part of it, and three levels are what most sizes need
  const auto progress = [&](int looks) {
    const double done = (static_cast<double>(sizes.size()) + std::min(0.9, looks / 4.)) / static_cast<double>(all.size());
    run.progress(done, done > 0 ? ms_since(begin) / 1e3 * (1 / done - 1) : -1);
  };

  WarmUp warm_up(!briefly, 0, briefly);
  bool settled = true;
  int hint = -1;
  for (const int lines : all) {
    const bool first = lines == all[0];
    const std::unique_ptr<Film> film = opened(c, lines, run);
    const Levels levels(model.levels_for(film->video.width, film->video.height));
    PresetSearch search(levels, hint);
    Json::Array items;
    int looks = 0;
    std::map<int, bool> disturbed;  // the levels by whether other programs may have changed a preset
    // What is known of this size so far; the presets only if no other level can change them, or nothing else will be timed
    const auto size = [&](bool over) {
      Json::Array presets;
      for (const int fps : PresetSearch::kRates) {
        Json one = Json().add("fps", fps);
        for (const Preset p : {SMOOTH, BALANCED, QUALITY})
          if (over || search.settled(p, fps)) one.add(kPresets[p], film->network.name(search.of(p, fps)));
        presets.push_back(one.add("keeps_up", search.keeps_up(fps)));
      }
      return Json().add("lines", lines).add("items", items).add("presets", presets);
    };
    const auto look_at = [&](int level) {
      run.tell("timing", Json().add("lines", lines).add("level", film->network.name(level)));
      progress(looks);
      film->network.prepare({level});
      Times gpu;
      bool steady = true;
      const auto look = [&](Times& all, double ms) {
        for (const double x : film->without_pause(level, warm_up, ms, kEnough)) all.add(x, 0);
        progress(looks);  // again: the line that named the level may have come too soon after another one to be written
        return at_share(all.ms, 0.99);
      };
      const auto open = [&] { return PresetSearch::hangs_on(at_share(gpu.ms, 0.1), at_share(gpu.ms, 0.99)); };
      const bool close = PresetSearch::is_close(look(gpu, load));
      steady = warm_up.steady_now();
      if (close && longer > 0) look(gpu, longer), steady = steady && warm_up.steady_now();
      // What disturbed it may be over by now: other programs make times longer, never shorter
      if (!briefly && !steady && open() && !cancelled()) {
        Times next;
        if (look(next, load) < at_share(gpu.ms, 0.99)) gpu = std::move(next), steady = warm_up.steady_now();
      }
      if (search.took(level, at_share(gpu.ms, 0.99))) {
        disturbed[level] = !steady && open();
        items.erase(std::remove_if(items.begin(), items.end(), [&](const Json& item) { return item["level"].string() == film->network.name(level); }),
                    items.end());
        items.push_back(on_gpu(Json().add("level", film->network.name(level)), gpu));
      }
      Json::Array known = sizes;
      known.push_back(size(false));
      run.tell("sizes", known);
      progress(++looks);
    };
    if (first) {
      // Whoever waits sees the presets become ready one after the other: their kernels as they are where nobody has timed the GPU, then their times
      std::vector<int> likely;
      for (const Preset p : {SMOOTH, BALANCED, QUALITY}) likely.push_back(levels.of(p));
      film->network.prepare(likely, [&] {
        Json kernels = Json::Object();
        for (const int level : std::set<int>(likely.begin(), likely.end())) kernels.add(film->network.name(level), counted(film->network.compiled(level)));
        run.tell("kernels", kernels);
      });
      look_at(likely[SMOOTH]);
      // The part of the processor is that of all levels
      if (play > 0) processor = film->play(likely[SMOOTH], play / 1e3, PresetSearch::kRates[0], [] {}).rest.mean();
    }
    for (int level = 0; (level = search.next()) >= 0 && !cancelled();) look_at(level);
    if (cancelled()) return result;
    if (first) result = described(c, film->network);
    for (const auto& [level, was] : disturbed) settled = settled && !was;
    hint = search.place();
    sizes.push_back(size(true));
    run.tell("sizes", sizes);
  }
  if (c.backend == kBackendHere && !std::strcmp(kBackendHere, "vulkan") && c.gpu != RIFE_PROCESSOR) result.add("rates", rates_of(c.gpu));
  run.progress(1, 0);
  if (!briefly) result.add("cpu_mean_ms", Json::hundredths(processor));
  // Whoever takes a brief look compares its times with those before, not only the presets
  result.add("settled", briefly ? warm_up.settled() : settled);
  return result.add("sizes", sizes);
}
