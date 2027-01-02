// Stands in for the network where the tests are about everything around it: the output is the nearer of the two frames. RIFE_STUB_LOG names a file that gets a
// line per engine and per computed frame; RIFE_STUB_FAIL is the number of calls after which every one fails; RIFE_STUB_MS is the time a computation takes, one
// after the other as on a GPU, at the best level and proportionally less at the others. RIFE_STUB_BESIDE: ms that a computation takes beside the GPU, which no
// figure of the engine has. RIFE_STUB_PREPARE is how many seconds it takes to make a level ready: first the one that is asked for, then those below it, then
// those above. Without it all are ready at once. RIFE_STUB_KERNELS (the fastest ones; behind those for matrices are the plain ones) and RIFE_STUB_DRIVER are
// what the GPU says of itself; RIFE_STUB_FAULTS, such as "matrix=wrong plain=crash", are what its kernels do, "cpu=wrong" what the processor does.
// RIFE_STUB_GPUS: "none", "no Vulkan", "old" for only the one that does not run the engine, "software" for one that is a program on the processor.
// RIFE_STUB_CPU: what the processor lacks. RIFE_STUB_DSP is the signal processor beside the GPU, "dsp=" in RIFE_STUB_FAULTS what the two do together; also
// "absent": it does not start, "other": it has no room, and "lost": it stops, after RIFE_STUB_LOSE frames of a film. RIFE_STUB_BUSY: rife_tune finds other
// programs on the GPU.
#include <algorithm>
#include <atomic>
#include <chrono>
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <thread>

#include "../src/core/check.h"
#include "../src/core/choice.h"
#include "../src/core/compare.h"
#include "../src/core/failure.h"
#include "../src/core/levels.h"
#include "../src/engine/engine.h"
#include "../src/engine/prepared.h"
#ifdef _WIN32
#include <windows.h>
#endif

class StubEngine : public Engine {
 public:
  // faulty: which of RIFE_STUB_FAULTS are its own
  StubEngine(const Model& model, const rife_options& options, const rife_video& video, const std::string& faulty);
  ~StubEngine() override;
  double interpolate(const rife_frame& a, const rife_frame& b, float t, int level, int outputs, const rife_output& out, const Beside* beside) override;
  void benchmark_frame(int level) override;
  void prepare(const rife_frame& f, int level) override;
  void release(uint64_t id) override;
  double pass(const rife_frame& a, const rife_output& out) override;
  rife_change compare(const rife_frame& a, const rife_frame& b) override;
  bool ready(int level) override;
  Kernels kernels(int level) const override;
  double milliseconds(int level) const override;
  int pick(double most, int best) override;
  bool stop() override;
  void set_gap(float gap) override;
  bool with_dsp() const override;
  void before_gpu_alone(std::function<void()>&& check) override { check_gpu_ = std::move(check); }
  std::vector<float> stages(int, uint64_t) override { return {}; }

 private:
  std::function<void()> check_gpu_;
  struct State;
  std::unique_ptr<State> state_;
};

struct StubEngine::State {
  Copies copies;
  Prepared<HostCopy> prepared;
  rife_frame lying(const rife_frame& f) {
    const HostCopy* const copy = prepared.find(f);
    return copy ? copy->frame : f;
  }
  rife_video video;
  Levels levels;
  double ms;
  std::string fault;  // of its kernels: wrong, error, crash or hang
  bool dsp = false;
  std::atomic<int> until{INT_MAX};  // calls until the DSP is gone
  std::mutex gpu, choice_mutex;
  std::mutex copying;
  std::unique_ptr<LevelChoice> choice;

  // Seconds per level, and when the first one was asked for
  double prepare = 0;
  std::vector<int> unready;  // in their order, when there is one
  std::chrono::steady_clock::time_point begun;
  void ask(int level) {  // with choice_mutex
    const auto now = std::chrono::steady_clock::now();
    if (prepare && !choice) {
      choice = std::make_unique<LevelChoice>(std::vector<double>(levels.size()), levels.automatic), begun = now, unready = {level};
      for (int l = level - 1; l >= 0; --l) unready.push_back(l);
      for (int l = level + 1; l < levels.size(); ++l) unready.push_back(l);
    }
    for (; !unready.empty() && now - begun > std::chrono::duration<double>(prepare); begun = now)
      choice->ready(unready.front(), takes(unready.front())), unready.erase(unready.begin());
  }

  double takes(int level) const { return ms * (level + 1) / levels.size(); }
  std::atomic<int> left{INT_MAX};  // calls until the GPU is gone
  void work() {
    if (--left < 0) throw Failure(RIFE_FAILED, "the \"GPU\" is gone");
  }
  // Scaled down by leaving out pixels. area: only this part, else everything
  void show(const rife_frame& from, const rife_output& out, const int* area = nullptr) const {
    const rife_video& v = video;
    const int given_w = v.given_width ? v.given_width : v.width, given_h = v.given_width ? v.given_height : v.height,
              bytes = (v.bits + 7) / 8 * Samples(v).of_a_pixel;
    for (int i = 0; i < (v.order ? 1 : 3); ++i) {
      const int sub_x = i ? v.subsample_x : 0, sub_y = i ? v.subsample_y : 0, w = (v.width + sub_x) >> sub_x, h = (v.height + sub_y) >> sub_y;
      const int x0 = area ? area[0] >> sub_x : 0, x1 = area ? (area[0] + area[2]) >> sub_x : w, y0 = area ? area[1] >> sub_y : 0,
                y1 = area ? (area[1] + area[3]) >> sub_y : h;
      for (int y = y0; y < y1; ++y) {
        const char* const row = static_cast<const char*>(from.plane[i]) + static_cast<int64_t>(y) * given_h / v.height * from.stride[i];
        char* const to = static_cast<char*>(out.plane[i]) + y * out.stride[i];
        for (int x = x0; x < x1; ++x) std::memcpy(to + static_cast<ptrdiff_t>(x) * bytes, row + static_cast<int64_t>(x) * given_w / v.width * bytes, bytes);
      }
    }
  }
};

namespace {

// The variables as they are now. The C runtime inside a Windows library keeps those from the time when it was loaded
std::string environment(const char* name) {
#ifdef _WIN32
  char value[1024];
  return std::string(value, GetEnvironmentVariableA(name, value, sizeof(value)));
#else
  const char* value = std::getenv(name);
  return value ? value : "";
#endif
}

std::mutex log_mutex;  // outside the template, which would have one for every list of types

template <class... Args>
void log(const char* format, Args... args) {
  const std::string path = environment("RIFE_STUB_LOG");
  if (path.empty()) return;
  const std::lock_guard<std::mutex> lock(log_mutex);
  if (FILE* f = std::fopen(path.c_str(), "a")) std::fprintf(f, format, args...), std::fclose(f);
}

}  // namespace

StubEngine::StubEngine(const Model& model, const rife_options& options, const rife_video& video, const std::string& faulty) : state_(new State) {
  const std::string faults = environment("RIFE_STUB_FAULTS"), own = faulty + "=";
  if (const size_t at = faults.find(own); at != std::string::npos) state_->fault = faults.substr(at + own.size(), faults.find(' ', at) - at - own.size());
  state_->dsp = faulty == "dsp" && state_->fault != "other" && !(state_->fault == "small" && video.width != Check::kWidth);
  if (state_->fault == "no_timeline" && use_semaphore(options.npu_wait)) throw Failure(RIFE_BAD_ARGUMENT, "no timeline semaphores");
  if (state_->fault == "absent") throw DspFailure("the \"DSP\" does not start");
  if (state_->fault == "matrix") throw DspFailure("the DSP matrix product is wrong");
  if (state_->fault == "lost" || state_->fault == "timeout" || state_->fault == "remote_crash") {
    const std::string frames = environment("RIFE_STUB_LOSE");
    if (frames.empty() || video.width != Check::kWidth) state_->until = std::atoi(frames.c_str());
  }
  state_->video = video, state_->levels = Levels(model.levels_for(video.width, video.height)),
  state_->ms = std::max(1e-3, std::atof(environment("RIFE_STUB_MS").c_str()));
  if (const std::string fail = environment("RIFE_STUB_FAIL"); !fail.empty()) state_->left = std::atoi(fail.c_str());
  std::vector<double> alone;
  for (int l = 0; l < state_->levels.size(); ++l) alone.push_back(state_->takes(l));
  state_->prepare = std::atof(environment("RIFE_STUB_PREPARE").c_str());
  if (!state_->prepare) state_->choice = std::make_unique<LevelChoice>(alone, state_->levels.automatic);
  log("open %dx%d %d bit, network %d rows, off %d, filter %s, %s\n", video.width, video.height, video.bits, options.network_height, options.off,
      options.output_filter ? options.output_filter : "of the model", model.int8 ? "int8" : "fp16");
}

StubEngine::~StubEngine() { log("close%s\n", ""); }

std::unique_ptr<Engine> Engine::open(const Model& model, const rife_options& options, const rife_video& video, const std::string& kernels, bool dsp,
                                     const Cuts& cuts) {
  if (const std::string missing = gpus()[options.gpu].missing; !missing.empty()) throw Failure(RIFE_NO_DEVICE, missing);
  if (dsp) log("npu_wait %s\n", options.npu_wait ? options.npu_wait : "event");
  if (cuts.any()) log("tuned%s\n", "");
  return std::make_unique<StubEngine>(model, options, video,
                                      dsp                               ? "dsp"
                                      : kernels.rfind("matrix", 0) == 0 ? "matrix"
                                      : kernels == kPlainFp32           ? "fp32"
                                                                        : "plain");
}

void StubEngine::prepare(const rife_frame& f, int level) {
  state_->prepared.add(f.id).take(state_->video, f, state_->copies);
  log("prepare %u level %d\n", static_cast<unsigned>(f.id), level);
}

void StubEngine::release(uint64_t id) {
  state_->prepared.release(id);
  log("release %u\n", static_cast<unsigned>(id));
}

double StubEngine::interpolate(const rife_frame& given_a, const rife_frame& given_b, float t, int level, int outputs, const rife_output& out,
                               const Beside* beside) {
  const rife_frame a = state_->lying(given_a), b = state_->lying(given_b);
  state_->work();
  if (state_->until-- <= 0) {
    if (state_->fault == "timeout") throw DspFailure("the DSP timed out");
    if (state_->fault == "remote_crash") throw DspFailure("the DSP process exited");
    throw DspFailure("the \"DSP\" is gone");
  }
  {
    const std::lock_guard<std::mutex> lock(state_->gpu);
    if (check_gpu_ && (state_->fault == "staged" || (state_->fault == "mixed" && level))) {
      check_gpu_();
      check_gpu_ = {};
    }
    std::this_thread::sleep_for(std::chrono::duration<double, std::milli>(state_->takes(level)));
  }
  if (const std::string beside_the_gpu = environment("RIFE_STUB_BESIDE"); !beside_the_gpu.empty()) {  // copies and waits, one after the other
    const std::lock_guard<std::mutex> lock(state_->copying);
    std::this_thread::sleep_for(std::chrono::duration<double, std::milli>(std::atof(beside_the_gpu.c_str())));
  }
  if (state_->fault == "crash") std::_Exit(3);
  while (state_->fault == "hang") std::this_thread::sleep_for(std::chrono::seconds(1));
  if (state_->fault == "error") throw Failure(RIFE_FAILED, "the \"GPU\" is gone");
  state_->show(t < 0.5f ? a : b, out);
  if (state_->fault == "wrong" || (state_->fault == "first" && level == 0))
    std::memset(out.plane[0], 128, static_cast<size_t>(out.stride[0]) * state_->video.height);
#ifdef RIFE_OPPONENTS
  if (beside) state_->show(t < 0.5f ? b : a, out, &beside->area.x);  // the other one of the two
#else
  (void)beside;
#endif
  log("frame %u %u t %.4f level %d full %d chroma %d of %d\n", static_cast<unsigned>(a.id), static_cast<unsigned>(b.id), t, level, a.full_range,
      a.chroma_location, outputs);
  const std::lock_guard<std::mutex> lock(state_->choice_mutex);
  if (state_->choice) state_->choice->add(level, a.id, b.id, state_->takes(level), std::chrono::steady_clock::now());
  return state_->takes(level);
}

void StubEngine::benchmark_frame(int level) { std::this_thread::sleep_for(std::chrono::duration<double, std::milli>(state_->takes(level))); }

void StubEngine::set_gap(float gap) { log("gap %.2f\n", gap); }

bool StubEngine::ready(int level) {
  const std::lock_guard<std::mutex> lock(state_->choice_mutex);
  state_->ask(level);
  return state_->choice->is_ready(level);
}

Engine::Kernels StubEngine::kernels(int level) const {
  constexpr int kOfALevel = 10;
  const std::lock_guard<std::mutex> lock(state_->choice_mutex);
  if (!state_->choice) return {0, 0};
  if (state_->choice->is_ready(level)) return {kOfALevel, kOfALevel};
  if (state_->unready.empty() || state_->unready.front() != level) return {0, kOfALevel};
  const double share = std::chrono::duration<double>(std::chrono::steady_clock::now() - state_->begun).count() / state_->prepare;
  return {std::min(kOfALevel, static_cast<int>(kOfALevel * share)), kOfALevel};
}

bool StubEngine::stop() { return false; }

bool StubEngine::with_dsp() const { return state_->dsp; }

int StubEngine::pick(double most, int best) {
  const std::lock_guard<std::mutex> lock(state_->choice_mutex);
  state_->ask(best);
  return state_->choice->pick(most, best, std::chrono::steady_clock::now());
}

double StubEngine::pass(const rife_frame& given, const rife_output& out) {
  const rife_frame a = state_->lying(given);
  state_->work();
  state_->show(a, out);
  log("pass %u\n", static_cast<unsigned>(a.id));
  return state_->takes(0) / 4;
}

rife_change StubEngine::compare(const rife_frame& given_a, const rife_frame& given_b) {
  const rife_frame a = state_->lying(given_a), b = state_->lying(given_b);
  return rife_compare(&state_->video, &a, &b);
}

double StubEngine::milliseconds(int level) const {
  const std::lock_guard<std::mutex> lock(state_->choice_mutex);
  return state_->choice ? state_->choice->milliseconds(level) : 0;
}

std::vector<Engine::Gpu> Engine::gpus() {
  const std::string kernels = environment("RIFE_STUB_KERNELS"), driver = environment("RIFE_STUB_DRIVER"), dsp = environment("RIFE_STUB_DSP");
  std::vector<Gpu> all = {
      {"stub",
       "0",
       driver.empty() ? "none 1" : driver,
       kernels.rfind("matrix", 0) == 0 ? std::vector<std::string>{kernels, kPlain, kPlainFp32} : std::vector<std::string>{kernels.empty() ? "none" : kernels},
       "other",
       "1.3.0",
       size_t{8} << 30,
       "",
       {{"matrix", "matrix units", "none", "16x16x16", true, kernels.rfind("matrix", 0) == 0 ? RIFE_USED : RIFE_NOT_USED}},
       dsp},
      {"old", "1", "none 1", {"plain"}, "other", "1.1.0", size_t{1} << 30, "the driver has no storageBuffer16BitAccess; update the graphics driver", {}, ""}};
  const std::string faults = environment("RIFE_STUB_FAULTS");
  if (faults == "dsp=program" || faults == "dsp=permission") all[0].dsp.clear();
  if (!all[0].dsp.empty()) all[0].features.push_back({"dsp", "NPU", "Hexagon", "v81, 8 MB", true, RIFE_USED});
  const std::string which = environment("RIFE_STUB_GPUS");
  if (which == "no Vulkan") throw Failure(RIFE_NO_DEVICE, "Vulkan does not start");
  if (which == "none") all.clear();
  if (which == "old") all.erase(all.begin());
  if (which == "software") all.pop_back(), all[0].kind = "cpu";
  return all;
}

#ifndef RIFE_CUDA
std::unique_ptr<Engine> open_cpu(const Model& model, const rife_options& options, const rife_video& video) {
  if (const std::string missing = describe_cpu().missing; !missing.empty()) throw Failure(RIFE_NO_DEVICE, missing);
  log("cpu%s\n", "");
  return std::make_unique<StubEngine>(model, options, video, "cpu");
}
const Engine::Gpu& describe_cpu() {
  static const Engine::Gpu one = {"stub processor", "cpu", "none 1", {"avx2"}, "cpu", "", size_t{16} << 30, environment("RIFE_STUB_CPU"), {}, ""};
  return one;
}
#endif

Tuning Engine::tune(const Model& model, const rife_options&, const std::string&, const std::vector<rife_video>& videos,
                    const std::function<bool(double)>& progress) {
  if (!environment("RIFE_STUB_BUSY").empty()) throw Failure(RIFE_BUSY, "other programs use the GPU");
  for (int i = 0; i <= 10; ++i) {
    if (!progress(i / 10.)) throw Failure(RIFE_FAILED, "cancelled");
    std::this_thread::sleep_for(std::chrono::duration<double, std::milli>(std::max(20., std::atof(environment("RIFE_STUB_MS").c_str()))));
  }
  Tuning t;
  t.cuts.layers["res 24 24"][1000] = {1, 8, 1};
  for (const rife_video& v : videos)
    for (const Level& l : model.levels_for(v.width, v.height)) t.gains.push_back({v.width, v.height, l.lines, l.block + 1, 2, 1.9});
  return t;
}

rife_rates Engine::measure(int gpu, const std::string&, bool briefly) {
  if (gpu) throw Failure(RIFE_NO_DEVICE, "the driver has no storageBuffer16BitAccess; update the graphics driver");
  if (briefly) return {100, 0, 0, 8, 0, 0, 0, 0, 0};
  return {100, 80, 90, 8, 4, 0, 0, 50, 0};
}
