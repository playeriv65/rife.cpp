// For the tests of what needs no GPU: test_timeline.py, which goes through two hours of frames, test_choice.py, test_intervals.py, test_compiler.py, ...
#include <climits>
#include <cstring>
#include <future>
#include <map>
#include <memory>
#include <stdexcept>
#include <string>
#include <thread>

#include "../src/core/choice.h"
#include "../src/core/cuts.h"
#include "../src/core/intervals.h"
#include "../src/core/level_order.h"
#include "../src/core/levels.h"
#include "../src/core/new_rate.h"
#include "../src/core/timeline.h"
#include "../src/core/times.h"
#include "../src/core/tuning.h"
#include "../src/core/warm_up.h"
#include "../src/engine/copies.h"
#include "../src/engine/vulkan/compiler.h"
#include "../src/engine/vulkan/hexagon/dsp/calls.h"
#include "../src/engine/vulkan/hexagon/relay.h"
#include "../src/engine/vulkan/steps.h"
#include "../src/engine/vulkan/unpack.h"
#include "metal_limits.h"

#ifdef _WIN32
#define EXPORT extern "C" __declspec(dllexport)
#else
#define EXPORT extern "C" __attribute__((visibility("default")))
#endif

static Levels levels_of(int frame, const int* levels, int count, int shorter = 0) {
  std::vector<Level> all;
  for (int l = 0; l < count; ++l) all.push_back({frame, levels[2 * l], levels[2 * l + 1], shorter});
  return Levels(all);
}
static LevelChoice::Time at(double seconds) {
  return LevelChoice::Time(std::chrono::duration_cast<LevelChoice::Time::duration>(std::chrono::duration<double>(seconds)));
}

// Positions of the output frames 0, 1, ... that the durations of the source frames reach; returns how many
EXPORT int64_t by_time(const int64_t* num, const int64_t* den, int64_t frames, int64_t step_num, int64_t step_den, int keep, int64_t* frame, double* t) {
  Starts starts;
  for (int64_t k = 0; k < frames; ++k) starts.add(k, unrounded({num[k], den[k]}));
  int64_t n = 0;
  for (;; ++n) {
    const std::optional<Position> p = keep ? starts.at_keeping(n, {step_num, step_den}) : starts.at(n, {step_num, step_den});
    if (!p) return n;
    frame[n] = p->frame, t[n] = p->t;
  }
}

// The same for a clip of constant rate; `count` output frames
EXPORT void by_step(int64_t num, int64_t den, int keep, int64_t count, int64_t* frame, double* t, int* beside) {
  const Step step(num, den);
  const auto at = [&](int64_t n) { return keep ? step.at_keeping(n) : step.at(n); };
  for (int64_t n = 0; n < count; ++n) {
    const Position p = at(n);
    frame[n] = p.frame, t[n] = p.t, beside[n] = new_frames_beside(n, at);
  }
}

EXPORT void unround(int64_t* num, int64_t* den, int64_t frames) {
  for (int64_t k = 0; k < frames; ++k) {
    const Duration d = unrounded({num[k], den[k]});
    num[k] = d.num, den[k] = d.den;
  }
}

// The same for a file that is written with another rate: numbers of the output frames' source frames and how far each is on the way to the next one; returns
// how many
EXPORT int64_t by_file(const double* times, int64_t frames, const int64_t* fps, const int64_t* grid, double tick, const int64_t* rate, const char* curve,
                       double from, double to, int64_t* frame, double* t, int* shown) {
  NewRate output({fps[0], fps[1]}, {grid[0], grid[1]}, tick, {rate[0], rate[1]}, SpeedCurve(speed_points(curve, 0)), from, to);
  int64_t read = 0;
  for (int64_t n = 0;; ++n) {
    for (; output.wants(n); ++read) {
      if (read < frames)
        output.add(times[read]);
      else
        output.end();
    }
    const std::optional<Position> p = output.at(n);
    if (!p) return n;
    frame[n] = p->frame, t[n] = p->t, shown[n] = static_cast<int>(output.shown(p->t));
  }
}
// The curve at `count` times: speed, time in the output, and from there back. 0: the text is no curve
EXPORT int speed_curve(const char* text, double seconds, int64_t count, const double* source, double* speed, double* output, double* back) {
  try {
    const SpeedCurve curve(speed_points(text, seconds));
    for (int64_t i = 0; i < count; ++i) speed[i] = curve.speed(source[i]), output[i] = curve.output(source[i]), back[i] = curve.source(output[i]);
    return 1;
  } catch (const Failure&) {
    return 0;
  }
}
EXPORT int shown(double from, double to, double time) { return static_cast<int>(shown_at(from, to, time)); }
EXPORT int rate_from(const char* text, const int64_t* own, int64_t* rate) {
  try {
    const Fraction f = rate_of(text, {own[0], own[1]});
    rate[0] = f.num, rate[1] = f.den;
    return 1;
  } catch (const Failure&) {
    return 0;
  }
}

// alone: 0 for levels that are not ready; automatic: those that may be chosen, `count` of them
EXPORT LevelChoice* choice_new(const double* alone, int levels, const int* automatic, int count, int used) {
  return new LevelChoice(std::vector<double>(alone, alone + levels), std::vector<int>(automatic, automatic + count), used);
}
EXPORT void choice_delete(LevelChoice* c) { delete c; }
EXPORT int choice_pick(LevelChoice* c, double most, int best, double seconds) { return c->pick(most, best, at(seconds)); }
EXPORT void choice_add(LevelChoice* c, int level, uint64_t pair, double ms, double seconds) { c->add(level, pair, pair + 1, ms, at(seconds)); }

// `work` is called with the number of a kernel, `rest` when the cache should be saved
EXPORT Compiler* compiler_new(int threads, void (*rest)()) { return new Compiler(threads, rest); }
EXPORT void compiler_delete(Compiler* c) { delete c; }
struct Asked {
  std::map<int, Compiler::Ticket> tickets;
};
EXPORT Asked* asked_new() { return new Asked; }
EXPORT void asked_delete(Asked* a) { delete a; }
EXPORT void compiler_add(Compiler* c, Asked* a, int number, int soon, int (*work)(int)) {
  a->tickets[number] = c->add(
      [=] {
        if (!work(number)) throw std::runtime_error("kernel " + std::to_string(number));
      },
      soon != 0);
}
EXPORT void compiler_hurry(Compiler* c, Asked* a, int number) { c->hurry(a->tickets.at(number)); }
EXPORT int compiler_wait(Compiler* c, Asked* a, int number) {  // 0: it failed
  try {
    c->wait(a->tickets.at(number));
    return 1;
  } catch (const std::exception&) {
    return 0;
  }
}
EXPORT int compiler_stop(Compiler* c) { return c->stop(); }

EXPORT void choice_turn(LevelChoice* c, int late, double seconds) { c->turn(late, at(seconds)); }
EXPORT void choice_ready(LevelChoice* c, int level, double alone) { c->ready(level, alone); }
EXPORT double choice_milliseconds(LevelChoice* c, int level) { return c->milliseconds(level); }

// Of the levels (lines, block) of a size of frames: the wish for `name`, level and whether it stays
EXPORT int find_level(int frame, const int* levels, int count, int shorter, const char* name, int* stays, char* reported) {
  const Levels choices = levels_of(frame, levels, count, shorter);
  const Levels::Wish wish = choices.find(name);
  if (wish.level >= 0) name_of(choices.all[wish.level]).copy(reported, 31);
  *stays = wish.stays;
  return wish.level;
}
// The presets at 60 and 120 frames per second on a GPU that takes so many ms, and the levels that were timed for it, in `asked`; returns how many. hint and
// place as in PresetSearch. took: of all levels for every one of the `looks`, the last of which stands for those that follow
EXPORT int find_presets(int frame, const int* levels, int count, const double* took, int looks, int* hint, int* presets, int* keeps_up, int* asked) {
  PresetSearch search(levels_of(frame, levels, count), *hint);
  std::vector<int> looked(count);
  int n = 0;
  for (int level = 0; (level = search.next()) >= 0; asked[n++] = level) search.took(level, took[std::min(looked[level]++, looks - 1) * count + level]);
  for (const int fps : PresetSearch::kRates) {
    for (const Preset p : {SMOOTH, BALANCED, QUALITY}) *presets++ = search.of(p, fps);
    *keeps_up++ = search.keeps_up(fps);
  }
  *hint = search.place();
  return n;
}

// The level that is next when these were asked for, one after the other, with those behind them that have a bit in `behind`, and the levels with a bit in
// `ready` need nothing any more
EXPORT int next_level(int levels, const int* asked, int count, int behind, int ready) {
  LevelOrder order(levels);
  for (int l = 0; l < levels; ++l)
    if (behind >> l & 1) order.ask_behind(l);
  for (int i = 0; i < count; ++i) order.ask(asked[i]);
  return order.next([&](int level) { return !(ready >> level & 1); });
}

// listed: M, N, K and whether the sums are fp32, `count` times. shape: M, N and the latter of what the kernels use; steps: input channels of each; returns
// their number
EXPORT int cut_into_steps(const int* listed, int count, int channels, int* shape, int* steps) {
  std::vector<MatrixStep> all;
  for (int i = 0; i < count; ++i, listed += 4) all.push_back({listed[0], listed[1], listed[2], listed[3] != 0});
  const MatrixSteps chosen = choose(all);
  const std::vector<int> cut = chosen.cut(channels);
  shape[0] = chosen.M, shape[1] = chosen.N, shape[2] = chosen.fp32_sums;
  std::copy(cut.begin(), cut.end(), steps);
  return static_cast<int>(cut.size());
}

EXPORT Intervals* intervals_new(int off, int realtime, int width, int height) {
  rife_video v{};
  v.width = width, v.height = height;
  return new Intervals(off, realtime != 0, v);
}
EXPORT void intervals_delete(Intervals* i) { delete i; }
EXPORT int intervals_alone(Intervals* i, uint64_t a, uint64_t b, float t, int outputs) { return i->alone(a, b, t, outputs); }
EXPORT int intervals_will_share(Intervals* i, uint64_t a) { return i->will_share(a); }
EXPORT int intervals_moved(Intervals* i, uint64_t a, uint64_t b, double pixels) { return i->moved(a, b, pixels); }

// times: round after round
EXPORT int fastest_way_of(const double* times, int rounds, int ways) {
  std::vector<std::vector<double>> all;
  for (int i = 0; i < rounds; ++i) all.emplace_back(times + static_cast<ptrdiff_t>(i) * ways, times + static_cast<ptrdiff_t>(i + 1) * ways);
  return static_cast<int>(fastest_way(all));
}
EXPORT int is_steady(const double* ms, int count) { return steady({ms, ms + count}); }
EXPORT WarmUp* warm_up_new(int first, double tick, int brief) { return new WarmUp(first != 0, tick, brief != 0); }
EXPORT void warm_up_delete(WarmUp* w) { delete w; }
EXPORT void warm_up_begin(WarmUp* w, double now, double span) { w->begin(now, span, 101); }
EXPORT int warm_up_add(WarmUp* w, double ms, double now) { return w->add(ms, now); }
EXPORT int warm_up_settled(const WarmUp* w) { return w->settled(); }
EXPORT int warm_up_steady_now(const WarmUp* w) { return w->steady_now(); }
EXPORT int presets_hang_on(double quick, double ms) { return PresetSearch::hangs_on(quick, ms); }
EXPORT void cut_of(const char* layer, int places, int* cut) {
  Cuts cuts;
  cuts.layers["res 24 24"] = {{1000, {2, 4, 2}}, {2800, {0, 0, 0}}};
  const Cuts::Cut found = cuts.of(layer, places);
  std::copy(found.begin(), found.end(), cut);
}

EXPORT void codes_of(const float* from, uint16_t* to, int64_t n) { to_codes(to, from, static_cast<size_t>(n)); }
EXPORT void samples_of(const uint16_t* from, float* to, int64_t n) { from_codes(to, from, static_cast<size_t>(n)); }
// Several callers at once
EXPORT void copy_rows(char* to, int64_t to_stride, const char* from, int64_t from_stride, int64_t bytes, int rows, int callers) {
  Copies copies;
  std::vector<std::thread> threads;
  for (int i = 0; i < callers; ++i)
    threads.emplace_back([&, i] { copies.copy(to + i * to_stride * rows, to_stride, from, from_stride, static_cast<size_t>(bytes), rows); });
  for (std::thread& t : threads) t.join();
}

EXPORT int unpack_xz(const uint8_t* packed, size_t size, uint8_t* out, size_t bytes) try {
  const std::vector<uint32_t> words = unpacked(packed, size, bytes / 4);
  std::memcpy(out, words.data(), bytes);
  return 1;
} catch (const std::exception&) {
  return 0;
}

// A FastRPC stub that needs an event before it can return. Frame 1 fails before producing anything.
EXPORT int dsp_frames() {
  DspRelay relay;
  const auto caller = std::this_thread::get_id();
  std::thread::id worker;
  int seen = 0;
  for (int frame = 0; frame < 4; ++frame) {
    std::promise<bool> ready;
    std::promise<void> event;
    bool on_caller = false, same = false;
    relay.run(
        [&] {
          if (!frame) worker = std::this_thread::get_id();
          same = worker != caller && worker == std::this_thread::get_id();
          ready.set_value(frame != 1);
          if (frame != 1) event.get_future().get();
        },
        [&] {
          on_caller = std::this_thread::get_id() == caller;
          if (ready.get_future().get()) seen |= 1 << frame;
          event.set_value();
        });
    if (!on_caller || !same) return -1;
    std::vector<char> source(1024 * 1024 + frame, static_cast<char>(frame + 1)), target(source.size() + 1);
    relay.copy(target.data(), source.data(), source.size());
    if (target.back() || !std::equal(source.begin(), source.end(), target.begin())) return -1;
  }
  return seen;
}

// The driver can stop after the DSP has sent every output word. Only ending the DSP process releases the call.
EXPORT int dsp_stalled_return() {
  DspRelay relay;
  DspReturn returned;
  std::promise<void> output, killed;
  bool cancelled = false;
  relay.run(
      [&] {
        output.set_value();
        killed.get_future().get();
        returned.finish();
      },
      [&] {
        output.get_future().get();
        returned.wait(std::chrono::milliseconds(0), [&] {
          cancelled = true;
          killed.set_value();
        });
        if (!cancelled) killed.set_value();  // release the stub even on a failed test
      });
  returned.wait(std::chrono::milliseconds(0), [&] { cancelled = false; });
  return cancelled;
}

// Wrong on purpose: tools/ci.sh sanitize asks for both and passes only if each is found, so that it cannot pass without the sanitizers
EXPORT int past_the_end(int at) {
  const std::unique_ptr<int[]> one(new int[1]());
  return one[at];
}
EXPORT int too_large(int add) { return INT_MAX + add; }

EXPORT int faster_with_dsp(const double* gpu, const double* dsp) {
  return faster_with_hexagon([&](bool both) { return both ? *dsp++ : *gpu++; });
}

EXPORT int shared_patterns() {
  uint8_t p[PROBE_BYTES];
  for (unsigned i = 0; i < 4; ++i) {
    probe_fill(p, i);
    if (!probe_matches(p, i)) return 0;
    for (unsigned j = 0; j < 4; ++j)
      if (j != i && probe_matches(p, j)) return 0;
    for (const size_t at : {size_t{0}, sizeof(p) / 2, sizeof(p) - 1}) {
      p[at] ^= 1;
      if (probe_matches(p, i)) return 0;
      p[at] ^= 1;
    }
  }
  return 1;
}

EXPORT double measured_fps() {
  double now = 1000;
  int calls = 0;
  const auto result = measure_prepared(
      0.1, 3, 100, [&] { return now; },
      [&] {
        now += 1000;  // preparing and recording the commands
        return [&] {
          if (calls++) now += 50;  // waiting between submissions
          now += 10;
        };
      });
  return result.fps();
}
