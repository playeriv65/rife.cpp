// VapourSynth plugin: core.rifecpp.RIFE(clip, ...), see vapoursynth/README.md
#include <VSHelper4.h>
#include <VapourSynth4.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <climits>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <filesystem>
#include <fstream>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <thread>
#include <tuple>
#include <vector>

#include "../src/core/compare.h"
#include "../src/core/model.h"
#include "../src/core/model_name.h"
#include "../src/core/parts.h"
#include "../src/core/timeline.h"
#include "../src/core/times.h"
#include "../src/core/without_gpu.h"
#include "rife.h"
#ifdef _WIN32
#include <windows.h>
#endif

namespace {

struct WrongPicture : std::runtime_error {  // RIFE_WRONG_PICTURE
  using std::runtime_error::runtime_error;
};

// A player destroys the script and runs it again at every seek (mpv: vf_vapoursynth_reset). The network of the last filter is kept for a while and
// handed to the next one, if that asks for the same.
class Network {
 public:
  using Key = std::tuple<std::string, std::string, int, int, int, int, std::string, std::string, std::string, int, int, int, int, int, int, int, int>;

  static std::unique_ptr<Network> open(const rife_options& o, const rife_video& v) {
    const Key key{o.model,
                  o.backend ? o.backend : "vulkan",
                  o.gpu,
                  o.network_height,
                  o.realtime,
                  o.off,
                  o.output_filter ? o.output_filter : "",
                  o.arithmetic ? o.arithmetic : "",
                  o.npu_wait ? o.npu_wait : "event",
                  v.width,
                  v.height,
                  v.bits,
                  v.subsample_x,
                  v.subsample_y,
                  v.rgb,
                  v.given_width,
                  v.given_height};
    Kept& kept = Network::kept();
    const std::lock_guard<std::mutex> lock(kept.mutex);
    if (kept.network && kept.network->key_ == key) return std::move(kept.network);
    kept.network.reset();  // its memory may be needed now
    rife* r = rife_open_sized(&o, sizeof(o), &v);
    if (!r && rife_error_code() == RIFE_WRONG_PICTURE) throw WrongPicture(rife_error());
    if (!r) throw std::runtime_error(rife_error());
    return std::unique_ptr<Network>(new Network(key, r));
  }

  static void keep(std::unique_ptr<Network> network) {
    Kept& kept = Network::kept();
    const std::lock_guard<std::mutex> lock(kept.mutex);
    kept.network = std::move(network);
    kept.until = std::chrono::steady_clock::now() + std::chrono::seconds(60);
#ifndef _WIN32  // there a process ends its threads, also those of the driver, before any library cleans up
    // The driver of NVIDIA unloads its libraries at the exit of the process, and crashes if its threads still work for a device. Exit handlers run in reverse
    // order: this one comes after the driver's, some of which it registers when it first compiles
    std::atexit([] { Network::drop(); });
#endif
    if (!kept.watched) kept.watched = true, std::thread(watch).detach();
  }

  static void drop() {
    Kept& kept = Network::kept();
    const std::lock_guard<std::mutex> lock(kept.mutex);
    kept.network.reset();
  }

  ~Network() { rife_close(r_); }
  rife* get() const { return r_; }

 private:
  struct Kept {
    std::mutex mutex;
    std::unique_ptr<Network> network;
    std::chrono::steady_clock::time_point until;
    bool watched = false;
  };
  // Never destroyed: `watch` may still look at it when a process destroys its static objects
  static Kept& kept() {
    static Kept* k = new Kept;
    return *k;
  }
  static void watch() {
    Kept& kept = Network::kept();
    std::unique_lock<std::mutex> lock(kept.mutex);
    while (kept.network && std::chrono::steady_clock::now() < kept.until) {
      const auto until = kept.until;
      lock.unlock();
      std::this_thread::sleep_until(until);
      lock.lock();
    }
    kept.network.reset();
    kept.watched = false;
  }

  Network(Key key, rife* r) : key_(std::move(key)), r_(r) {}
  Key key_;
  rife* r_;
};

// What became of a new frame
struct Outcome {
  std::chrono::steady_clock::time_point at;
  double ms;  // negative: it was left out
  bool late;
  int level;
};

struct Filter {
  VSNode* node = nullptr;
  VSNode* scaled = nullptr;          // the clip in the size of the output, made on the CPU, for before the network is ready and when the GPU fails
  std::atomic<bool> started{false};  // a level of the network is ready; until then the clip is shown as it is
  std::atomic<bool> failed{false};   // the GPU has: from then on too
  VSVideoInfo in, out;
  rife_video video;
  std::unique_ptr<Network> network;
  std::string device;
  bool processor;
  uint64_t ids;            // of the first source frame
  Step step{1, 2};         // source frames per output frame, unless by_time
  bool target = false;     // the output rate is given, not the factor
  bool by_time = false;    // and the source rate is not constant
  bool keep = false;       // every source frame is shown once (Step::at_keeping)
  Starts starts;           // for by_time
  double cut, same;        // limits for rife_compare
  double realtime;         // share of the playing time that the GPU may use, 0: always the level that is wanted
  rife_wish level;         // that the script wants
  std::string log;         // file for `summary`
  std::string status;      // and for `status_of`
  std::string written;     // to `status`, the last time
  std::string limit;       // file in which another program says what it wants for now, see `heed`
  std::string wanted;      // its content
  std::mutex limit_mutex;  // for `wanted` and
  std::chrono::steady_clock::time_point next_look;
  std::atomic<rife_wish> now;  // the level that is wanted, below 0: no new frames
  std::atomic<float> gap{0};   // rife_set_gap
  std::mutex seen_mutex;
  Times seen;                // of the new frames; late: the GPU took longer than the frame is shown
  std::vector<int> levels;   // how many frames each has made
  double credit = 0;         // ms of GPU time that playback has earned and not used yet: `realtime` of the time that every output frame is shown
  int left_out = 0;          // new frames that were not made for lack of it
  std::deque<Outcome> last;  // of two seconds, for `status`
  std::chrono::steady_clock::time_point next_status;
};

struct Request {
  std::optional<Position> at;
  int beside = 0;                 // new_frames_beside
  int64_t reading = 0;            // the source frame whose duration is awaited
  std::optional<int> plain;       // the frame of `Filter::scaled` that is awaited
  double within = 0;              // `at->t`, or how many source frames after the last one
  std::optional<Duration> shown;  // how long the output frame is seen
  std::optional<double> time;     // and from when on, if the source says that of its frames
};

// Players do not know how long the last frame of a file is shown
std::optional<Duration> duration(const VSFrame* f, const VSVideoInfo& vi, const VSAPI* api) {
  const VSMap* props = api->getFramePropertiesRO(f);
  int none = 0;
  Duration d{};
  d.num = api->mapGetInt(props, "_DurationNum", 0, &none);
  if (!none) d.den = api->mapGetInt(props, "_DurationDen", 0, &none);
  if (none || d.num < 0 || d.den <= 0) d = {vi.fpsDen, vi.fpsNum};
  return d.den ? std::optional<Duration>(unrounded(d)) : std::nullopt;
}

int property(const VSMap* props, const char* name, int otherwise, const VSAPI* api) {
  int none = 0;
  const int64_t v = api->mapGetInt(props, name, 0, &none);
  return none ? otherwise : static_cast<int>(v);
}

rife_frame picture(const VSFrame* f, uint64_t id, const VSAPI* api) {
  const VSMap* props = api->getFramePropertiesRO(f);
  const bool rgb = api->getVideoFrameFormat(f)->colorFamily == cfRGB;
  rife_frame p{};
  p.id = id;
  for (int i = 0; i < 3; ++i) p.plane[i] = api->getReadPtr(f, i), p.stride[i] = api->getStride(f, i);
  const int limited = property(props, "_ColorRange", rgb ? 0 : 1, api);
  p.full_range = property(props, "_Range", !limited, api);
  p.chroma_location = property(props, "_ChromaLocation", 0, api);
  return p;
}

rife_output output_of(VSFrame* f, const VSAPI* api) {
  rife_output o{};
  for (int i = 0; i < 3; ++i) o.plane[i] = api->getWritePtr(f, i), o.stride[i] = api->getStride(f, i);
  return o;
}

void request(const Filter& d, Request& r, int n, VSFrameContext* ctx, const VSAPI* api) {
  const Duration step{d.out.fpsDen, d.out.fpsNum};
  const auto at = [&](int64_t m) -> std::optional<Position> {
    if (d.by_time) return d.keep ? d.starts.at_keeping(m, step) : d.starts.at(m, step);
    if (d.keep) return d.step.at_keeping(m);
    return d.target ? settled(d.step.at(m), Duration{d.in.fpsDen, d.in.fpsNum}.seconds()) : d.step.at(m);
  };
  r.at = at(n), r.beside = new_frames_beside(n, at);
  if (!r.at) {
    r.reading = d.starts.next();
    api->requestFrameFilter(static_cast<int>(r.reading), d.node, ctx);
    return;
  }
  r.within = r.at->t + static_cast<double>(std::max<int64_t>(r.at->frame - (d.in.numFrames - 1), 0));
  if (r.at->frame >= d.in.numFrames - 1) r.at = Position{d.in.numFrames - 1, 0};
  // The next frame only if it is used: at the end of a file a player has none, and would lose this one too
  if (r.at->t > 0) api->requestFrameFilter(static_cast<int>(r.at->frame + 1), d.node, ctx);
  api->requestFrameFilter(static_cast<int>(r.at->frame), d.node, ctx);
}

struct FreeFrame {
  const VSAPI* api;
  void operator()(const VSFrame* f) const { api->freeFrame(f); }
};
using Frame = std::unique_ptr<const VSFrame, FreeFrame>;

// The player and its window know what the plugin does not: that pictures come late to the screen, or that somebody drags the window. The file holds the name of
// the level for now (rife_find_level), or "none" for no new frames and maybe a number for rife_set_gap, "max-720-5 0.4". A look takes less time than a frame by
// far
void heed(Filter& d, VSCore* core, const VSAPI* api) {
  if (d.limit.empty()) return;
  const std::lock_guard<std::mutex> lock(d.limit_mutex);
  const auto now = std::chrono::steady_clock::now();
  if (now < d.next_look) return;
  d.next_look = now + std::chrono::milliseconds(100);
  const std::filesystem::path path = std::filesystem::u8path(d.limit);
  std::ifstream file(path);
  std::string line;
  std::error_code none;
  if (!std::getline(file, line) && std::filesystem::exists(path, none)) return;  // somebody is writing it
  if (line == d.wanted) return;
  d.wanted = line;
  const size_t end = std::min(line.find_first_of(" \r"), line.size());
  const std::string level = line.substr(0, end);
  const rife_wish wish = level.empty() ? d.level : level == "none" ? rife_wish{-1, 0} : rife_find_level(d.network->get(), level.c_str());
  const float gap = std::strtof(line.c_str() + end, nullptr);
  const bool known = wish.level >= 0 || level == "none";
  if (!known || (gap != d.gap && rife_set_gap(d.network->get(), gap))) {
    const std::string why = known ? "which is not a level and a gap from 0 to 10" : rife_error();
    api->logMessage(mtWarning, ("RIFE: " + d.limit + " says \"" + line + "\": " + why).c_str(), core);
    return;
  }
  d.now = wish;
  d.gap = gap;
}

// shown: how long the output frame is seen; source: the frame before it, if known; gap: see rife_set_gap, that time is lost for other frames too
// Negative: none is ready yet that is fast enough
int pick_level(const Filter& d, const std::optional<Duration>& shown, const std::optional<Duration>& source, float gap) {
  const rife_wish wish = d.now;
  if (!d.realtime || !shown) return wish.level;
  double ms = 1e3 * d.realtime * shown->seconds() / (1 + gap);
  // Output frames that are source frames leave their time to the others: with keep_source one per source frame, else one of `every`, 5 for 24 to 60
  if (source && source->seconds() > shown->seconds()) {
    if (d.keep) {
      ms /= 1 - shown->seconds() / source->seconds();
    } else {
      const int64_t every = times(*shown, source->den, source->num).den;
      ms *= static_cast<double>(every) / static_cast<double>(every - 1);
    }
  }
  return rife_pick_level(d.network->get(), ms, wish);
}

std::string quoted(const std::string& text) {  // for JSON
  std::string s = "\"";
  for (const char c : text) {
    if (c == '"' || c == '\\') s += '\\';
    s += static_cast<unsigned char>(c) < ' ' ? ' ' : c;
  }
  return s + '"';
}

std::string status_of(const Filter& d) {
  Times t;
  int left_out = 0, level = 0;
  for (const Outcome& o : d.last) {
    if (o.ms < 0)
      ++left_out;
    else
      t.ms.push_back(o.ms), t.late += o.late, level = o.level;
  }
  char line[256];
  std::snprintf(line, sizeof(line), R"({"new_frames": true, "level": "%s", "mean_ms": %.2f, "p95_ms": %.2f, "late": %.4f, "left_out": %d, "frames": %zu, )",
                rife_level_name(d.network->get(), level), t.mean(), at_share(t.ms, 0.95), t.late_share(), left_out, d.seen.ms.size());
  return line + ("\"device\": " + quoted(d.device)) + ", \"processor\": " + (d.processor ? "true}" : "false}");
}

// Once per second, by way of another file, so that a reader never sees half of it
void write_status(Filter& d, const std::string& status) {
  const std::filesystem::path file = std::filesystem::u8path(d.status), part = std::filesystem::u8path(d.status + ".part");
  std::ofstream(part) << (d.written = status) << '\n';
  std::error_code busy;  // a reader has it open on Windows: the next second brings another one
  std::filesystem::rename(part, file, busy);
}

// Somebody who watches a film wants to see the rest of it, and to know why it has no new frames any more; who converts one wants the error
void give_up(Filter& d, VSCore* core, const VSAPI* api) {
  const std::string why = rife_error();
  if (!d.realtime) throw std::runtime_error("RIFE: " + why);
  if (d.failed.exchange(true)) return;
  api->logMessage(mtWarning, ("RIFE: no new frames any more: " + why).c_str(), core);
  if (d.status.empty()) return;
  const std::lock_guard<std::mutex> lock(d.seen_mutex);
  write_status(d, R"({"new_frames": false, "error": )" + quoted(why) + '}');
}

void note(Filter& d, const Outcome& o) {
  d.last.push_back(o);
  while (o.at - d.last.front().at > std::chrono::seconds(2)) d.last.pop_front();
  if (d.status.empty() || o.at < d.next_status) return;
  d.next_status = o.at + std::chrono::seconds(1);
  if (!d.failed) write_status(d, status_of(d));
}

// Whether there is time for a new frame; takes `expected` ms from the credit. The fastest level may still be too slow, or one that stays: then as many frames
// are left out as it takes to keep the picture in step with the sound. A player drops frames only after they were made, which would not help
bool affordable(Filter& d, int level, double expected) {
  const std::lock_guard<std::mutex> lock(d.seen_mutex);
  if (d.realtime && (!level || d.now.load().stays) && d.credit <= 0) {
    ++d.left_out;
    note(d, {std::chrono::steady_clock::now(), -1, false, level});
    return false;
  }
  d.credit -= expected;
  return true;
}

const VSFrame* timed(VSFrame* f, const Request& r, const VSAPI* api) {
  VSMap* props = api->getFramePropertiesRW(f);
  if (r.shown) {
    api->mapSetInt(props, "_DurationNum", r.shown->num, maReplace);
    api->mapSetInt(props, "_DurationDen", r.shown->den, maReplace);
  }
  if (r.time) api->mapSetFloat(props, "_AbsoluteTime", *r.time, maReplace);
  return f;
}

// Nothing when it had to ask for another frame
const VSFrame* make(Filter& d, const Position& at, Request& r, VSFrameContext* ctx, VSCore* core, const VSAPI* api) {
  const auto get = [&](int64_t n) { return Frame(api->getFrameFilter(static_cast<int>(n), d.node, ctx), FreeFrame{api}); };
  const Frame a = get(at.frame), b = at.t > 0 ? get(at.frame + 1) : Frame(nullptr, FreeFrame{api});

  const std::optional<Duration> source = duration(a.get(), d.in, api);
  std::optional<Duration>& shown = r.shown = d.target ? Duration{d.out.fpsDen, d.out.fpsNum} : source;
  if (!d.target && shown) {  // the output frame covers step source frames from `at` on
    const Duration first = *shown;
    const int64_t from = std::llround(at.t * static_cast<double>(d.step.den)), beyond = from + d.step.num - d.step.den;
    shown = times(first, d.step.num - std::max<int64_t>(beyond, 0), d.step.den);
    if (beyond > 0) shown = plus(*shown, times(duration(b.get(), d.in, api).value_or(first), beyond, d.step.den));
  }
  int none = 0;
  const double start = api->mapGetFloat(api->getFramePropertiesRO(a.get()), "_AbsoluteTime", 0, &none);
  if (!none && source) r.time = start + r.within * source->seconds();

  VSFrame* out = nullptr;
  const VSFrame* nearer = a.get();
  if (d.realtime && shown) {
    constexpr double kMost = 100;  // ms: a pause of the GPU is not made up for with a longer one of the player
    const std::lock_guard<std::mutex> lock(d.seen_mutex);
    d.credit = std::min(d.credit + 1e3 * d.realtime * shown->seconds(), kMost);
  }
  if (b) heed(d, core, api);
  if (b && (d.now.load().level < 0 || d.failed)) {
    if (at.t > 0.5) nearer = b.get();
  } else if (b) {
    const rife_frame pa = picture(a.get(), d.ids + at.frame, api), pb = picture(b.get(), d.ids + at.frame + 1, api);
    const rife_change change = rife_compare(&d.video, &pa, &pb);
    if (change.cut <= d.cut && change.brightest >= d.same) {
      const float gap = d.gap;
      const int level = pick_level(d, shown, source, gap);
      if (level >= 0) d.started = true;
      const double expected = level < 0 ? 0 : rife_level_milliseconds(d.network->get(), level) * (1 + gap);
      if (level >= 0 && affordable(d, level, expected)) {
        out = api->newVideoFrame(&d.out.format, d.out.width, d.out.height, a.get(), core);
        rife_output po = output_of(out, api);
        if (rife_interpolate_one_of(d.network->get(), &pa, &pb, static_cast<float>(at.t), level, r.beside, &po)) {
          api->freeFrame(out), out = nullptr;
          give_up(d, core, api);
        } else {
          const std::lock_guard<std::mutex> lock(d.seen_mutex);
          const double limit = shown ? 1e3 * shown->seconds() : INFINITY, took = po.milliseconds * (1 + gap);
          d.seen.add(po.milliseconds, limit);
          note(d, {std::chrono::steady_clock::now(), po.milliseconds, took > limit, level});
          ++d.levels[level];
          d.credit += expected - took;
        }
      }
      if (!out && at.t > 0.5) nearer = b.get();
    }
  }
  if (!out && d.video.given_width && d.started && !d.failed) {
    const rife_frame shown_as_it_is = picture(nearer, d.ids + at.frame + (nearer == b.get()), api);
    rife_output po = output_of(out = api->newVideoFrame(&d.out.format, d.out.width, d.out.height, nearer, core), api);
    if (rife_pass(d.network->get(), &shown_as_it_is, &po)) {
      api->freeFrame(out), out = nullptr;
      give_up(d, core, api);
    } else {
      const std::lock_guard<std::mutex> lock(d.seen_mutex);
      d.credit -= po.milliseconds * (1 + d.gap);
    }
  }
  if (!out && d.scaled) {
    r.plain = static_cast<int>(at.frame) + (nearer == b.get());
    api->requestFrameFilter(*r.plain, d.scaled, ctx);
    return nullptr;
  }
  return timed(out ? out : api->copyFrame(nearer, core), r, api);
}

const VSFrame* VS_CC get_frame(int n, int reason, void* instance, void** frame_data, VSFrameContext* ctx, VSCore* core, const VSAPI* api) {
  Filter& d = *static_cast<Filter*>(instance);
  Request*& r = reinterpret_cast<Request*&>(*frame_data);
  const VSFrame* out = nullptr;
  try {
    if (reason == arInitial) {
      r = new Request;
      request(d, *r, n, ctx, api);
      return nullptr;
    }
    if (reason == arAllFramesReady) {
      if (!r->at) {
        const Frame f(api->getFrameFilter(static_cast<int>(r->reading), d.node, ctx), FreeFrame{api});
        const std::optional<Duration> t = duration(f.get(), d.in, api);
        Duration known = t ? *t : d.starts.before(r->reading);
        if (known.num <= 0) known = {d.out.fpsDen, d.out.fpsNum};  // the only frame, such as the cover of an album
        d.starts.add(r->reading, known);
        request(d, *r, n, ctx, api);
        return nullptr;
      }
      if (r->plain) {
        const Frame f(api->getFrameFilter(*r->plain, d.scaled, ctx), FreeFrame{api});
        out = timed(api->copyFrame(f.get(), core), *r, api);
      } else if (out = make(d, *r->at, *r, ctx, core, api); !out) {
        return nullptr;
      }
    }
  } catch (const std::exception& e) {
    api->setFilterError(e.what(), ctx);
  }
  delete r;
  r = nullptr;
  return out;
}

// One line about what was played: the mean alone would hide the frames that a viewer notices. No streams: beside another copy of the C++ library in the
// process, as numpy brings one, those of a plugin fail to write numbers
std::string summary(const Filter& d) {
  const Times& t = d.seen;
  char line[256];
  std::snprintf(
      line, sizeof(line),
      "%dx%d: %zu new frames, GPU ms per frame: mean %.2f, P90 %.2f, P95 %.2f, P99 %.2f, maximum %.2f; %.2f%% late, %d left out; frames per level:", d.in.width,
      d.in.height, t.ms.size(), t.mean(), at_share(t.ms, 0.9), at_share(t.ms, 0.95), at_share(t.ms, 0.99), at_share(t.ms, 1), 100 * t.late_share(), d.left_out);
  std::string s = line;
  if (d.video.given_width) s.insert(s.find(':'), " to " + std::to_string(d.out.width) + 'x' + std::to_string(d.out.height));
  for (const int n : d.levels) s += ' ' + std::to_string(n);
  return s;
}

void VS_CC free_filter(void* instance, VSCore* core, const VSAPI* api) {
  Filter* d = static_cast<Filter*>(instance);
  if (!d->seen.ms.empty() || d->left_out) {
    const std::string line = summary(*d);
    api->logMessage(mtInformation, ("RIFE " + line).c_str(), core);
    if (!d->log.empty()) std::ofstream(std::filesystem::u8path(d->log), std::ios::app) << line << '\n';
  }
  if (!d->written.empty()) {  // unless the file is that of the next filter already: a player may start it before it ends this one
    std::string now;
    std::getline(std::ifstream(std::filesystem::u8path(d->status)), now);
    std::error_code none;
    if (now == d->written) std::filesystem::remove(std::filesystem::u8path(d->status), none);
  }
  if (d->gap != 0) rife_set_gap(d->network->get(), 0);
  if (!d->failed) Network::keep(std::move(d->network));
  api->freeNode(d->node), api->freeNode(d->scaled);
  delete d;
}

// The size of the output: as large as fits into so many pixels, 0 for any number, in the shape of the clip and with even sides
void fit(rife_video& v, int64_t most_w, int64_t most_h) {
  if (most_w < 0 || most_h < 0) throw std::runtime_error("max_width and max_height are numbers of pixels");
  double scale = 1;
  if (most_w) scale = std::min(scale, static_cast<double>(most_w) / v.width);
  if (most_h) scale = std::min(scale, static_cast<double>(most_h) / v.height);
  if (scale == 1) return;
  v.given_width = v.width, v.given_height = v.height;
  v.width = std::max(16, static_cast<int>(std::lround(v.given_width * scale / 2)) * 2),
  v.height = std::max(16, static_cast<int>(std::lround(v.given_height * scale / 2)) * 2);
}

VSNode* resized(VSNode* node, int width, int height, VSCore* core, const VSAPI* api) {
  VSMap* const args = api->createMap();
  api->mapSetNode(args, "clip", node, maReplace), api->mapSetInt(args, "width", width, maReplace), api->mapSetInt(args, "height", height, maReplace);
  VSMap* const made = api->invoke(api->getPluginByID("com.vapoursynth.resize", core), "Bilinear", args);
  const char* const wrong = api->mapGetError(made);
  const std::string why = wrong ? wrong : "";
  VSNode* const out = wrong ? nullptr : api->mapGetNode(made, "clip", 0, nullptr);
  api->freeMap(args), api->freeMap(made);
  if (!out) throw std::runtime_error(why);
  return out;
}

std::string models_beside_plugin(VSCore* core, const VSAPI* api) {
  const std::string plugin = api->getPluginPath(api->getPluginByNamespace("rifecpp", core));
  return plugin.substr(0, plugin.find_last_of("/\\") + 1) + "models";
}

const char* device_name(bool cuda, int gpu) {
  if (!cuda) return rife_gpu_name(gpu);
  const rife_gpu* const device = rife_describe_cuda_gpu(gpu);
  return device ? device->name : nullptr;
}

void VS_CC create(const VSMap* args, VSMap* result, void*, VSCore* core, const VSAPI* api) {
  auto d = std::make_unique<Filter>();
  try {
    const auto integer = [&](const char* name, int64_t otherwise) {
      int none = 0;
      const int64_t v = api->mapGetInt(args, name, 0, &none);
      return none ? otherwise : v;
    };
    const auto real = [&](const char* name, double otherwise) {
      int none = 0;
      const double v = api->mapGetFloat(args, name, 0, &none);
      return none ? otherwise : v;
    };
    d->node = api->mapGetNode(args, "clip", 0, nullptr);
    d->in = d->out = *api->getVideoInfo(d->node);
    const VSVideoFormat& f = d->in.format;
    if (!vsh::isConstantVideoFormat(&d->in)) throw std::runtime_error("the format of the clip must not change");
    if ((f.colorFamily != cfYUV && f.colorFamily != cfRGB) || f.sampleType != stInteger || f.bitsPerSample > 16 || f.subSamplingW > 1 || f.subSamplingH > 1)
      throw std::runtime_error("the clip must be YUV 4:2:0, 4:2:2, 4:4:4 or RGB with 8 to 16 bit integers");
    d->video = {d->in.width, d->in.height, f.bitsPerSample, f.subSamplingW, f.subSamplingH, f.colorFamily == cfRGB, 0, 0, 0};
    fit(d->video, integer("max_width", 0), integer("max_height", 0));
    d->out.width = d->video.width, d->out.height = d->video.height;

    const int64_t factor_num = integer("factor_num", 2), factor_den = integer("factor_den", 1), fps_num = integer("fps_num", 0),
                  fps_den = integer("fps_den", 1);
    d->target = fps_num != 0, d->keep = integer("keep_source", 0);
    if (d->target) {
      if (fps_num < 0 || fps_den < 1) throw std::runtime_error("fps_num / fps_den is not a frame rate");
      d->by_time = !d->in.fpsNum;
      if (!d->by_time)
        d->step = Step(d->in.fpsNum * fps_den, d->in.fpsDen * fps_num);
      else if (d->in.numFrames < INT_MAX / 16)  // a player's clip has no end
        throw std::runtime_error("the clip has a variable frame rate, so its number of output frames is unknown: give a factor instead of fps_num");
      d->out.fpsNum = fps_num, d->out.fpsDen = fps_den;
      vsh::reduceRational(&d->out.fpsNum, &d->out.fpsDen);
    } else {
      if (factor_num < 1 || factor_den < 1) throw std::runtime_error("factor_num / factor_den is not a factor");
      if (d->keep) throw std::runtime_error("keep_source needs fps_num: a factor divides every source frame by itself");
      d->step = Step(factor_den, factor_num);
      if (d->in.fpsNum) vsh::muldivRational(&d->out.fpsNum, &d->out.fpsDen, factor_num, factor_den);
    }
    if (!d->by_time && d->step.num >= d->step.den) throw std::runtime_error("the output needs a higher frame rate than the clip");
    d->out.numFrames = d->by_time ? INT_MAX : static_cast<int>(std::min<int64_t>(d->step.frames(d->in.numFrames), INT_MAX));

    d->cut = real("cut", kCut), d->same = real("same", kSame), d->realtime = real("realtime", 0);
    if (d->realtime < 0) throw std::runtime_error("realtime is a share of the playing time, 0 to 1");
    int none = 0;
    const char* name = api->mapGetData(args, "model", 0, &none);
    const std::string model = model_file(models_beside_plugin(core, api), none ? kDefaultModel : name);
    const char* const off = api->mapGetData(args, "off", 0, &none);
    const int parts = none ? 0 : parts_of(off);
    const char* const filter = api->mapGetData(args, "output_filter", 0, &none);  // null: that of the model
    const char* const arithmetic = api->mapGetData(args, "arithmetic", 0, &none);
    const char* const npu_wait = api->mapGetData(args, "npu_wait", 0, &none);
    const char* const backend = api->mapGetData(args, "backend", 0, &none);
    const bool cuda = backend && std::string(backend) == "cuda";
    const bool named = cuda || api->mapNumElements(args, "gpu_id") >= 0;
    static std::mutex wrong_mutex;
    static std::set<std::string> wrong;  // models that the GPU which nobody has named computes wrongly. A script runs again at every seek
    const std::lock_guard<std::mutex> lock(wrong_mutex);
    const int gpu = !named && wrong.count(model) ? RIFE_PROCESSOR : static_cast<int>(integer("gpu_id", cuda ? 0 : rife_best_gpu()));
    const auto say = [&](const std::string& what) { api->logMessage(mtInformation, ("RIFE: " + what).c_str(), core); };
    if (gpu == RIFE_PROCESSOR && !named && !wrong.count(model)) say(without_gpu());
    rife_options options{model.c_str(), gpu,     static_cast<int>(integer("network_height", 0)), d->realtime > 0, nullptr, 0, parts, filter, arithmetic,
                         backend,       npu_wait};
    const auto text = [&](const char* key, const char* otherwise) {
      const char* const v = api->mapGetData(args, key, 0, &none);
      return std::string(none ? otherwise : v);
    };
    d->log = text("log", ""), d->status = text("status", ""), d->limit = text("limit", "");
    static std::atomic<uint64_t> filters{0};
    d->ids = filters++ << 32;
    try {
      d->network = Network::open(options, d->video);
    } catch (const WrongPicture&) {
      if (named || gpu == RIFE_PROCESSOR || !processor_instead()) throw;
      say(instead_of_gpu()), wrong.insert(model);
      options.gpu = RIFE_PROCESSOR, d->network = Network::open(options, d->video);
    }
    const char* const device = device_name(cuda, options.gpu);
    if (!device) throw std::runtime_error(rife_error());
    d->device = device;
    d->processor = options.gpu == RIFE_PROCESSOR;
    d->levels.resize(rife_levels(d->network->get()));
    d->level = rife_find_level(d->network->get(), text("level", "quality").c_str()), d->now = d->level;
    if (d->level.level < 0) throw std::runtime_error(rife_error());
    d->started = !d->realtime || rife_level_ready(d->network->get(), d->level.level) == 1;  // else it is made ready from now on
    if (d->realtime && d->video.given_width) d->scaled = resized(d->node, d->out.width, d->out.height, core, api);
  } catch (const std::exception& e) {
    if (d->realtime > 0 && dynamic_cast<const WrongPicture*>(&e)) {  // the film as it is
      give_up(*d, core, api);
      api->mapConsumeNode(result, "clip", d->node, maReplace);
      return;
    }
    api->mapSetError(result, (std::string("RIFE: ") + e.what()).c_str());
    api->freeNode(d->node);
    return;
  }
  const VSFilterDependency from[] = {{d->node, rpGeneral}, {d->scaled, rpGeneral}};
  const int sources = d->scaled ? 2 : 1;
  Filter* filter = d.release();
  api->createVideoFilter(result, "RIFE", &filter->out, get_frame, free_filter, fmParallel, from, sources, filter, core);
}

void VS_CC devices(const VSMap* args, VSMap* result, void*, VSCore*, const VSAPI* api) {
  int none = 0;
  const char* const backend = api->mapGetData(args, "backend", 0, &none);
  const bool cuda = backend && std::string(backend) == "cuda";
  if (backend && !cuda && std::string(backend) != "vulkan") return api->mapSetError(result, "backend must be vulkan or cuda");
  const int n = cuda ? rife_cuda_gpu_count() : rife_gpu_count();
  if (n < 0) return api->mapSetError(result, rife_error());
  for (int i = 0; i < n; ++i) {
    const char* const name = device_name(cuda, i);
    if (!name) return api->mapSetError(result, rife_error());
    api->mapSetData(result, "name", name, -1, dtUtf8, maAppend);
  }
}

// Network::kept() and its thread outlive the script, so the plugin must stay in memory when VapourSynth unloads it (elsewhere: linker flag nodelete)
void stay_loaded() {
#ifdef _WIN32
  HMODULE self;
  GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_PIN | GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS, reinterpret_cast<LPCWSTR>(&stay_loaded), &self);
#endif
}

}  // namespace

VS_EXTERNAL_API(void) VapourSynthPluginInit2(VSPlugin* plugin, const VSPLUGINAPI* api) {
  stay_loaded();
  api->configPlugin("com.github.playeriv65.rifecpp", "rifecpp", "RIFE frame interpolation with Vulkan", VS_MAKE_VERSION(0, 1), VAPOURSYNTH_API_VERSION, 0,
                    plugin);
  api->registerFunction("RIFE",
                        "clip:vnode;model:data:opt;factor_num:int:opt;factor_den:int:opt;fps_num:int:opt;fps_den:int:opt;network_height:int:opt;keep_source:"
                        "int:opt;cut:float:opt;same:float:opt;realtime:float:opt;gpu_id:int:opt;log:data:opt;level:data:opt;status:data:opt;off:data:opt;"
                        "output_filter:data:opt;max_width:int:opt;max_height:int:opt;limit:data:opt;arithmetic:data:opt;npu_wait:data:opt;backend:data:opt;",
                        "clip:vnode;", create, nullptr, plugin);
  api->registerFunction("Devices", "backend:data:opt;", "name:data[]:opt;", devices, nullptr, plugin);
}
