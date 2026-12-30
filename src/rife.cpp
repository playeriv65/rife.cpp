// The C interface: checks arguments, turns exceptions into return values.
#include "rife.h"

#include <algorithm>
#include <atomic>
#include <condition_variable>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <functional>
#include <initializer_list>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>
#ifdef __ANDROID__
#include <android/log.h>
#endif

#include "checked.h"
#include "core/compare.h"
#include "core/failure.h"
#include "core/levels.h"
#include "core/model.h"
#include "core/shown.h"
#include "engine/engine.h"
#include "tuned.h"

namespace {

thread_local std::string last_error;
thread_local rife_status last_code = RIFE_OK;

// f(), or `failed` when it throws
template <class F, class R>
R guarded(F f, R failed) noexcept {
  try {
    return f();
  } catch (const std::exception& e) {
    const Failure* const known = dynamic_cast<const Failure*>(&e);
    last_code = known ? known->code : RIFE_FAILED;
    last_error = e.what();
    return failed;
  }
}

template <class F>
rife_status status(F f) noexcept {
  return guarded([&] { return f(), RIFE_OK; }, RIFE_FAILED) == RIFE_OK ? RIFE_OK : last_code;
}

void require(bool ok, const std::string& what) {
  if (!ok) throw Failure(RIFE_BAD_ARGUMENT, what);
}
// Programs that were built with 0.2.1 give structures of this shape
static_assert(sizeof(void*) != 8 || (sizeof(rife_frame) == 72 && offsetof(rife_frame, buffer) == 64 && offsetof(rife_frame, shared) == 64));
static_assert(sizeof(void*) != 8 || (sizeof(rife_output) == 64 && offsetof(rife_output, buffer) == 56 && offsetof(rife_output, shared) == 56));

#ifdef RIFE_CUDA
const char* const kOwn = "cuda";  // the backend of this library itself
#elif defined(RIFE_METAL)
const char* const kOwn = "metal";
#else
const char* const kOwn = "vulkan";
#endif

[[maybe_unused]] void require_other(const std::string& backend) {
  require(backend == kOther, "backend \"" + backend + "\" is neither " + kOwn + " nor " + kOther);
}

const std::vector<Engine::Gpu>& gpus() {
  static const std::vector<Engine::Gpu> all = Engine::gpus();
  return all;
}

const Engine::Gpu* gpu_at(int gpu) {
  return guarded(
      [&] {
#ifndef RIFE_CUDA
        if (gpu == RIFE_PROCESSOR) return &describe_cpu();
#endif
        const int n = static_cast<int>(gpus().size());
        require(gpu >= 0 && gpu < n, "GPU " + std::to_string(gpu) + " does not exist, there are " + std::to_string(n));
        return &gpus()[gpu];
      },
      static_cast<const Engine::Gpu*>(nullptr));
}

const char* text_of(int gpu, std::string Engine::Gpu::* text) {
  const Engine::Gpu* const g = gpu_at(gpu);
  return g ? (g->*text).c_str() : nullptr;
}

struct Description {
  std::vector<rife_feature> features;
  rife_gpu gpu;
  explicit Description(const Engine::Gpu& g) {
    for (const Engine::Feature& f : g.features) features.push_back({f.id.c_str(), f.name.c_str(), f.technical.c_str(), f.value.c_str(), f.present, f.use});
    gpu = {g.name.c_str(),
           g.id.c_str(),
           g.driver.c_str(),
           g.kernels.c_str(),
           g.kind.c_str(),
           g.vulkan.c_str(),
           g.memory,
           g.missing.empty() ? nullptr : g.missing.c_str(),
           features.data(),
           static_cast<int>(features.size()),
           g.untried.empty() ? nullptr : g.untried.c_str()};
  }
};

}  // namespace

namespace {

// Engines that are closed while the driver still compiles kernels, which nothing can stop and which takes seconds on some GPUs: each ends on a thread of its
// own. The process waits for them at its exit, as the driver may not go before they are done; on Windows threads end before libraries clean up
class Closing {
 public:
  static void add(std::function<void()> close) {
    static Closing* all;
    static std::once_flag made;
    std::call_once(made, [] { all = new Closing; });  // never destroyed, a thread may still look at it
    {
      const std::lock_guard<std::mutex> lock(all->mutex_);
      ++all->count_;
    }
#ifndef _WIN32
    // Every time: handlers run in reverse order, and a compiler registers those of its own parts when it first needs them
    std::atexit([] {
      std::unique_lock<std::mutex> lock(all->mutex_);
      all->change_.wait(lock, [] { return !all->count_; });
    });
#endif
    std::thread([close = std::move(close)] {
      close();
      {
        const std::lock_guard<std::mutex> lock(all->mutex_);
        --all->count_;
      }
      all->change_.notify_all();
    }).detach();
  }

 private:
  std::mutex mutex_;
  std::condition_variable change_;
  int count_ = 0;
};

}  // namespace

struct rife {
  std::shared_ptr<const Model> model;  // none: the other library has it
  Levels levels;
  std::vector<std::string> names;  // of the levels
  std::string kernels, alone;      // what it computes with; since the DSP has failed
  std::atomic<int> in_use{-1};     // the last level that rife_pick_level chose

  rife(const rife_options& o, const rife_video& v);
  ~rife() {
    if (replacing_.joinable()) replacing_.join();
  }
  rife(const rife&) = delete;
  rife& operator=(const rife&) = delete;

  double interpolate(const rife_frame& a, const rife_frame& b, float t, int level, int outputs, const rife_output& out, const Engine::Beside* beside);
  bool ready(int level);
  int pick(double milliseconds, int level);
  void set_gap(float gap);
  const char* computes_with() const { return state_ == kWhole ? kernels.c_str() : alone.c_str(); }
  // For what does not need the network
  std::shared_ptr<Engine> engine() const {
    const std::lock_guard<std::mutex> lock(mutex_);
    return engine_;
  }
  // Nothing more is prepared. Whether the destructor has to wait
  bool stop() { return engine()->stop() || state_ == kReplacing; }

 private:
  static void change(Model& m, const rife_options& o) {
    try {
      if (o.output_filter) m.filter = Model::filter_named(o.output_filter);
      if (o.arithmetic) m.choose_arithmetic(o.arithmetic);
    } catch (const std::exception& e) {
      throw Failure(RIFE_BAD_ARGUMENT, e.what());
    }
  }
  void name_levels(const Model& m, const rife_video& v) {
    levels = Levels(m.levels_for(v.width, v.height));
    for (const Level& l : levels.all) names.push_back(name_of(l));
  }
  std::shared_ptr<Engine> opened(const std::string& with);
  void lose_dsp(const std::shared_ptr<Engine>& old, const std::string& why);
  void replace(const std::string& why);
  std::shared_ptr<Engine> after_loss();

  // A DSP that fails while a film plays: another engine for the GPU alone takes the place of the first one, which goes on to pass frames until then
  enum State { kWhole, kReplacing, kReplaced };
  std::atomic<State> state_{kWhole};
  std::exception_ptr failure_;  // why there is no other engine
  mutable std::mutex mutex_;    // of these and of the engine's place
  std::condition_variable change_;
  std::thread replacing_;
  std::atomic<float> gap_{0};
  std::shared_ptr<Engine> engine_;

  rife_options options_;  // with these texts, as the caller's may go
  std::string file_, cache_, filter_, arithmetic_;
  rife_video video_;
  const Engine::Gpu* device_ = nullptr;
};

static void warn(const std::string& text) {
#ifdef __ANDROID__
  __android_log_write(ANDROID_LOG_WARN, "rife", text.c_str());
#else
  std::fprintf(stderr, "rife: %s\n", text.c_str());
#endif
}

rife::rife(const rife_options& o, const rife_video& v)
    : options_(o),
      file_(o.model),
      cache_(o.cache ? o.cache : ""),
      filter_(o.output_filter ? o.output_filter : ""),
      arithmetic_(o.arithmetic ? o.arithmetic : ""),
      video_(v) {
  const std::string backend = o.backend ? o.backend : kOwn;
  if (backend != kOwn) {
#ifdef RIFE_CUDA
    throw Failure(RIFE_BAD_ARGUMENT, "this library computes with CUDA only");
#else
    require_other(backend);
    engine_ = open_other(o, v), kernels = describe_other_gpu(o.gpu)->kernels;
    name_levels(Model(o.model), v);
    return;
#endif
  }
  device_ = gpu_at(o.gpu);
  if (!device_) throw Failure(RIFE_NO_DEVICE, last_error);
  options_.model = file_.c_str(), options_.backend = nullptr;
  options_.cache = o.cache ? cache_.c_str() : nullptr;
  options_.output_filter = o.output_filter ? filter_.c_str() : nullptr, options_.arithmetic = o.arithmetic ? arithmetic_.c_str() : nullptr;
  auto m = std::make_shared<Model>(o.model);
  kernels = checked_kernels(*m, o, *device_);
  change(*m, o), model = std::move(m);
  try {
    engine_ = opened(kernels);
  } catch (const DspFailure& e) {
    warn(std::string(e.what()) + "; the GPU computes alone");
    const Model whole(file_);  // as it is checked, without the options
    note_dsp_failure(whole, o, *device_, kernels, false, e.what());
    kernels = checked_kernels(whole, o, *device_, Kinds::kGpuAlone), engine_ = opened(kernels);
  }
  if (!engine_->with_dsp()) kernels = without_dsp(kernels);  // it has no room for this size of video
  if (kernels == kPlain && device_->kernels != kPlain && matrix_given_up(*device_, options_.cache))
    warn(device_->name + " computes with the slower plain kernels in place of " + device_->kernels +
         ": two programs ended while they checked those. That is forgotten with another driver, or when checks-" + device_->id +
         ".txt in the folder of the cache is deleted");
  name_levels(*model, v);
}

std::shared_ptr<Engine> rife::opened(const std::string& with) {
  // It reads the model until it is gone, which may be after this object
  const auto close = [model = model](Engine* e) {
    if (e->stop())
      Closing::add([model, e] { delete e; });
    else
      delete e;
  };
  return {open_engine(*model, options_, video_, with, tuned(*device_, options_.cache, without_dsp(with)).cuts).release(), close};
}

void rife::lose_dsp(const std::shared_ptr<Engine>& old, const std::string& why) {
  const std::lock_guard<std::mutex> lock(mutex_);
  if (state_ != kWhole || engine_ != old) return;
  alone = without_dsp(kernels), state_ = kReplacing, in_use = -1;
  replacing_ = std::thread([this, why] { replace(why); });
}

void rife::replace(const std::string& why) {
  std::shared_ptr<Engine> next;
  std::exception_ptr failure;
  try {
    warn(why + "; the GPU goes on alone");
    const Model whole(file_);
    note_dsp_failure(whole, options_, *device_, kernels, true, why);
    next = opened(checked_kernels(whole, options_, *device_, Kinds::kGpuAlone));
    next->set_gap(gap_);
  } catch (...) {
    failure = std::current_exception();
  }
  {
    const std::lock_guard<std::mutex> lock(mutex_);
    if (next) engine_.swap(next);
    failure_ = failure, state_ = kReplaced;
  }
  change_.notify_all();
}

// The engine that has taken the other one's place. Waits for it, unless a film plays: nothing then
std::shared_ptr<Engine> rife::after_loss() {
  std::unique_lock<std::mutex> lock(mutex_);
  if (!options_.realtime) change_.wait(lock, [&] { return state_ == kReplaced; });
  if (failure_) std::rethrow_exception(failure_);
  return state_ == kReplaced ? engine_ : nullptr;
}

double rife::interpolate(const rife_frame& a, const rife_frame& b, float t, int level, int outputs, const rife_output& out, const Engine::Beside* beside) {
  if (state_ == kWhole) {
    const std::shared_ptr<Engine> e = engine();
    try {
      return e->interpolate(a, b, t, level, outputs, out, beside);
    } catch (const DspFailure& why) {
      lose_dsp(e, why.what());
    }
  }
  const std::shared_ptr<Engine> next = after_loss();
  // A film goes on with its own frames until the kernels for the GPU alone are there
  if (!next || (options_.realtime && !next->ready(level))) return engine()->pass(t < 0.5f ? a : b, out);
  return next->interpolate(a, b, t, level, outputs, out, beside);
}

bool rife::ready(int level) {
  if (state_ == kWhole) {
    const std::shared_ptr<Engine> e = engine();
    try {
      return e->ready(level);
    } catch (const DspFailure& why) {
      lose_dsp(e, why.what());
    }
  }
  const std::shared_ptr<Engine> next = after_loss();
  return next && next->ready(level);
}

int rife::pick(double milliseconds, int level) {
  if (state_ == kWhole) {
    const std::shared_ptr<Engine> e = engine();
    try {
      return e->pick(milliseconds, level);
    } catch (const DspFailure& why) {
      lose_dsp(e, why.what());
    }
  }
  std::shared_ptr<Engine> next;
  try {
    next = after_loss();
  } catch (const std::exception&) {
    return level;  // whoever computes with it gets the reason
  }
  return next ? next->pick(milliseconds, level) : -1;
}

void rife::set_gap(float gap) {
  gap_ = gap;
  engine()->set_gap(gap);
}

static void require_memory(const rife* r, std::initializer_list<const rife_shared*> uses) {
#ifndef __ANDROID__  // there the same place has an AHardwareBuffer
  for (const rife_shared* const s : uses)
    require(!s || r->engine()->owns(s->memory), "a frame or an output names shared memory that was not imported for this network");
#else
  (void)r, (void)uses;
#endif
}

static void require_level(const rife* r, int level) {
  require(level >= 0 && level < r->levels.size(), "level " + std::to_string(level) + " does not exist, the model has " + std::to_string(r->levels.size()));
}

rife* rife_open(const rife_options* options, const rife_video* video) {
  return guarded(
      [&] {
        require(options && options->model, "no model file is given");
        require(video && video->width > 0 && video->height > 0, "the video has no size");
        require((video->bits >= 8 && video->bits <= 16) || (video->bits == 32 && video->order),
                "the video has " + std::to_string(video->bits) + " bits per sample; there are 8 to 16, and 32 with an order");
        require((video->subsample_x | video->subsample_y | 1) == 1, "the chroma planes may have full or half size only");
        require(video->given_width || video->given_height ? video->given_width >= video->width && video->given_height >= video->height : true,
                "the frames that are given are smaller than those that come back");
        require(video->order >= RIFE_PLANES && video->order <= RIFE_BGRA && (!video->order || video->rgb), "order is none of rife_order, or without rgb");
        require(!video->rgb || !(video->subsample_x | video->subsample_y), "RGB planes have the same size");
        require(options->network_height >= 0 && options->network_height <= 16384, "network_height is not a number of lines");
        require((options->off & ~RIFE_ALL_PARTS) == 0, "off names a part that does not exist");
        return new rife(*options, *video);
      },
      static_cast<rife*>(nullptr));
}

void rife_close(rife* r) {
  if (r && r->stop())
    Closing::add([r] { delete r; });
  else
    delete r;
}

int rife_level_ready(rife* r, int level) {
  return guarded(
      [&] {
        require(r, "an argument is NULL");
        require_level(r, level);
        return r->ready(level) ? 1 : 0;
      },
      -1);
}

rife_status rife_level_kernels(const rife* r, int level, int* done, int* needed) {
  return status([&] {
    require(done && needed, "an argument is NULL");
    if (r) require_level(r, level);
    const Engine::Kernels k = r ? r->engine()->kernels(level) : kernels_of_check();
    *done = k.done, *needed = k.needed;
  });
}

// make(): the frame, and how long it took
template <class F>
static rife_status interpolated(rife* r, const rife_frame* a, const rife_frame* b, float t, int level, rife_output* out, F make) {
  return status([&] {
    require(r && a && b && out, "an argument is NULL");
    require_memory(r, {a->shared, b->shared, out->shared});
    require(t >= 0 && t <= 1, "t is not between 0 and 1");
    require_level(r, level);
    out->milliseconds = make();
  });
}

rife_status rife_interpolate(rife* r, const rife_frame* a, const rife_frame* b, float t, int level, rife_output* out) {
  return rife_interpolate_one_of(r, a, b, t, level, 0, out);
}

rife_status rife_interpolate_one_of(rife* r, const rife_frame* a, const rife_frame* b, float t, int level, int outputs, rife_output* out) {
  return interpolated(r, a, b, t, level, out, [&] { return r->interpolate(*a, *b, t, level, outputs, *out, nullptr); });
}

rife_status rife_prepare(rife* r, const rife_frame* frame, int level) {
  return status([&] {
    require(r && frame, "an argument is NULL");
    require(frame->plane[0] && !frame->buffer, "only a frame in the memory of the computer can be prepared");
    require_level(r, level);
    const std::shared_ptr<Engine> e = r->engine();
    require(!e->with_dsp(), "frames cannot be prepared for an NPU");
    e->prepare(*frame, level);
  });
}

void rife_release(rife* r, uint64_t id) {
  if (r) r->engine()->release(id);
}

rife_memory* rife_import_memory(rife* r, const rife_memory_info* info) {
  return guarded(
      [&] {
        require(r && info, "an argument is NULL");
        return r->engine()->import(*info);
      },
      static_cast<rife_memory*>(nullptr));
}

void rife_free_memory(rife* r, rife_memory* memory) {
  if (r && memory) r->engine()->free(memory);
}

#ifdef RIFE_OPPONENTS
rife_status rife_interpolate_beside(rife* r, const rife_frame* a, const rife_frame* b, float t, int level, rife_method method, rife_area area,
                                    rife_output* out) {
  return interpolated(r, a, b, t, level, out, [&] {
    require(method == RIFE_DIS || method == RIFE_MEMC, "there is no such method");
    require(area.x >= 0 && area.y >= 0 && area.width > 0 && area.height > 0, "the area is empty or begins outside of the picture");
    const Engine::Beside beside = {method, area};
    return r->interpolate(*a, *b, t, level, 0, *out, &beside);
  });
}
#endif

rife_status rife_pass(rife* r, const rife_frame* a, rife_output* out) {
  return status([&] {
    require(r && a && out, "an argument is NULL");
    require_memory(r, {a->shared, out->shared});
    out->milliseconds = r->engine()->pass(*a, *out);
  });
}

rife_status rife_compare_on_gpu(rife* r, const rife_frame* a, const rife_frame* b, rife_change* change) {
  return status([&] {
    require(r && a && b && change, "an argument is NULL");
    require_memory(r, {a->shared, b->shared});
    *change = r->engine()->compare(*a, *b);
  });
}

rife_motion rife_motion_of(rife_change change) { return motion_of(change); }
rife_shown rife_shown_at(double from, double to, double time) { return static_cast<rife_shown>(shown_at(from, to, time)); }

int rife_levels(const rife* r) { return r->levels.size(); }

const char* rife_level_name(const rife* r, int level) { return level < 0 || level >= r->levels.size() ? "" : r->names[level].c_str(); }

rife_wish rife_find_level(const rife* r, const char* name) {
  return guarded(
      [&] {
        require(name, "an argument is NULL");
        const Levels::Wish wish = (r ? r->levels : Levels(std::vector<Level>(1))).find(name);
        require(wish.level >= 0, "\"" + std::string(name) + "\" is no level: " + kLevelHelp);
        return rife_wish{wish.level, wish.stays};
      },
      rife_wish{-1, 0});
}

const char* rife_kernels(const rife* r) { return r->computes_with(); }

double rife_level_milliseconds(const rife* r, int level) { return level < 0 || level >= r->levels.size() ? 0 : r->engine()->milliseconds(level); }

int rife_pick_level(rife* r, double milliseconds, rife_wish wish) {
  const int level = std::clamp(wish.level, 0, r->levels.size() - 1);
  if (!wish.stays) return r->in_use = r->pick(milliseconds, level);
  if (r->in_use != level && rife_level_ready(r, level)) r->in_use = level;  // also if it cannot be made ready: whoever computes with it gets the reason
  return r->in_use;
}

rife_status rife_set_gap(rife* r, float gap) {
  return status([&] {
    require(r, "an argument is NULL");
    require(gap >= 0 && gap <= 10, "the gap is a share of the work, 0 to 10");
    r->set_gap(gap);
  });
}

int rife_gpu_count(void) {
  return guarded([] { return static_cast<int>(gpus().size()); }, -1);
}

const char* rife_gpu_name(int gpu) { return text_of(gpu, &Engine::Gpu::name); }
int rife_gpu_of_adapter(const void* luid) {
  return guarded(
      [&] {
        require(luid, "an argument is NULL");
        std::vector<int> like;
        for (int i = 0; i < static_cast<int>(gpus().size()); ++i) {
          const Engine::Gpu& g = gpus()[i];
          if (!g.luid.empty() && !std::memcmp(g.luid.data(), luid, g.luid.size())) return i;
          if (!g.luid.empty() && g.same_adapter && g.same_adapter(g.luid, luid)) like.push_back(i);
        }
        // Windows has a second adapter for a GPU while a program for remote desktops brings a screen of its own, and Vulkan knows one of the two
        if (like.size() != 1) throw Failure(RIFE_NO_DEVICE, "no GPU of Vulkan is this adapter");
        return like[0];
      },
      -1);
}
const char* rife_gpu_id(int gpu) { return text_of(gpu, &Engine::Gpu::id); }
const char* rife_gpu_driver(int gpu) { return text_of(gpu, &Engine::Gpu::driver); }
const char* rife_gpu_kernels(int gpu) { return text_of(gpu, &Engine::Gpu::kernels); }

const rife_gpu* rife_describe_gpu(int gpu) {
  const Engine::Gpu* const g = gpu_at(gpu);
  if (!g) return nullptr;
  if (gpu < 0) {
    static const Description processor(*g);
    return &processor.gpu;
  }
  static const std::vector<Description> all = [] {
    std::vector<Description> v;
    v.reserve(gpus().size());
    for (const Engine::Gpu& each : gpus()) v.emplace_back(each);
    return v;
  }();
  return &all[gpu].gpu;
}

// With one of the backends, this library's own or the other one
static int count_with(const char* backend) {
  if (!std::strcmp(backend, kOwn)) return rife_gpu_count();
  return guarded([&] { return require_other(backend), count_other_gpus(); }, -1);
}
static const rife_gpu* describe_with(const char* backend, int gpu) {
  if (!std::strcmp(backend, kOwn)) return rife_describe_gpu(gpu);
  return guarded([&] { return require_other(backend), describe_other_gpu(gpu); }, static_cast<const rife_gpu*>(nullptr));
}
int rife_cuda_gpu_count(void) { return count_with("cuda"); }
const rife_gpu* rife_describe_cuda_gpu(int gpu) { return describe_with("cuda", gpu); }
int rife_vulkan_gpu_count(void) { return count_with("vulkan"); }
const rife_gpu* rife_describe_vulkan_gpu(int gpu) { return describe_with("vulkan", gpu); }

int rife_best_gpu(void) {
#ifndef RIFE_CUDA
  return guarded(
      [] {
        static const std::vector<Engine::Gpu> none;
        const std::vector<Engine::Gpu>& all = rife_gpu_count() < 0 ? none : gpus();
        const auto first = [&](bool software) {  // some drivers for Vulkan compute on the processor, far slower than the engine for it
          const auto it = std::find_if(all.begin(), all.end(), [&](const Engine::Gpu& g) { return g.missing.empty() && (software || g.kind != "cpu"); });
          return it == all.end() ? RIFE_PROCESSOR : static_cast<int>(it - all.begin());
        };
        if (const int gpu = first(false); gpu >= 0 || describe_cpu().missing.empty()) return gpu;
        return std::max(first(true), 0);
      },
      0);
#else
  return 0;
#endif
}

// What rife_checks has returned in this thread. Not inside of the function: nothing in an exported one may be local to a thread
static thread_local std::vector<CheckNote> last_notes;
static thread_local std::vector<rife_check> last_checks;

int rife_checks(const rife_gpu* gpu, const char* cache, const rife_check** checks) {
  return guarded(
      [&] {
        require(gpu && checks, "an argument is NULL");
        last_notes = notes_of(gpu->id, gpu->driver, cache ? cache : ""), last_checks.clear();
        for (const CheckNote& n : last_notes) last_checks.push_back({n.model.c_str(), n.kernels.c_str(), n.result.c_str(), n.db, n.detail.c_str()});
        *checks = last_checks.data();
        return static_cast<int>(last_checks.size());
      },
      0);
}

static rife_status measured(int gpu, rife_rates* rates, bool briefly) {
  return status([&] {
    require(rates, "an argument is NULL");
    require(gpu != RIFE_PROCESSOR, "only GPUs are measured");
    *rates = Engine::measure(gpu, gpu >= 0 && gpu < static_cast<int>(gpus().size()) && !matrix_works(gpus()[gpu]), briefly);
  });
}
rife_status rife_measure_gpu(int gpu, rife_rates* rates) { return measured(gpu, rates, false); }
rife_status rife_measure_gpu_briefly(int gpu, rife_rates* rates) { return measured(gpu, rates, true); }

rife_status rife_try_kernels(const rife_options* options) {
  return status([&] {
    require(options && options->model, "no model file is given");
    const Engine::Gpu* const g = gpu_at(options->gpu);
    if (!g) throw Failure(RIFE_NO_DEVICE, last_error);
    if (g->untried.empty()) return;
    const Model model(options->model);
    checked_kernels(model, *options, *g, Kinds::kGpuAlone);  // the plain ones first: a film that is opened meanwhile then waits for nothing
    checked_kernels(model, *options, *g, Kinds::kUntried);
  });
}

rife_status rife_tune(const rife_options* options, const rife_video* videos, int count, int (*progress)(void*, double), void* user) {
  return status([&] {
    require(options && options->model && videos && count > 0, "no model file or no kind of video is given");
    require(!options->backend || !std::strcmp(options->backend, kOwn), "only this library's own backend is tuned");
    const Engine::Gpu* const g = gpu_at(options->gpu);
    if (!g) throw Failure(RIFE_NO_DEVICE, last_error);
    require(options->gpu != RIFE_PROCESSOR, "only GPUs are tuned");
    const Model model(options->model);
    const std::string kernels = checked_kernels(model, *options, *g, Kinds::kGpuAlone);
    const bool plain = kernels == kPlain;
    const std::vector<rife_video> all(videos, videos + count);
    const Tuning found = Engine::tune(model, *options, plain, all, [&](double done) { return !progress || progress(user, done); });
    for (const rife_video& v : all) {  // the next film finds its kernels in the cache
      const std::unique_ptr<Engine> engine = Engine::open(model, *options, v, plain, false, found.cuts);
      for (int l = static_cast<int>(model.levels_for(v.width, v.height).size()); l-- > 0;)
        while (!engine->ready(l)) std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    remember(*g, options->cache, kernels, found);
  });
}

static thread_local std::vector<rife_gain> last_gains;

int rife_gains(const rife_gpu* gpu, const char* cache, const rife_gain** gains) {
  return guarded(
      [&] {
        require(gpu && gains, "an argument is NULL");
        const Remembered r = remembered(gpu->id, gpu->driver, cache);
        last_gains = r.tuning.gains, *gains = last_gains.data();
        return r.old ? -1 : static_cast<int>(last_gains.size());
      },
      0);
}

rife_status rife_untune(const rife_gpu* gpu, const char* cache) {
  return status([&] {
    require(gpu, "an argument is NULL");
    forget(gpu->id, cache);
  });
}

rife_status rife_error_code(void) { return last_code; }

const char* rife_error(void) { return last_error.c_str(); }

#define RIFE_TEXT(number) #number
#define RIFE_DOTTED(major, minor, patch) RIFE_TEXT(major) "." RIFE_TEXT(minor) "." RIFE_TEXT(patch)
const char* rife_version(void) { return RIFE_DOTTED(RIFE_VERSION_MAJOR, RIFE_VERSION_MINOR, RIFE_VERSION_PATCH); }
