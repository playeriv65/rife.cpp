// The C interface: checks arguments, turns exceptions into return values.
#include "rife.h"

#include <algorithm>
#include <atomic>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "checked.h"
#include "core/failure.h"
#include "core/levels.h"
#include "core/model.h"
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
void require_buffers_exist(bool given) {
#ifdef __ANDROID__
  (void)given;
#else
  require(!given, "only Android has such buffers");
#endif
}

#ifdef RIFE_CUDA
const char* const kOwn = "cuda";  // the backend of this library itself
#elif defined(RIFE_METAL)
const char* const kOwn = "metal";
#else
const char* const kOwn = "vulkan";
#endif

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

struct rife {
  std::unique_ptr<const Model> model;  // none: the other library has it
  std::unique_ptr<Engine> engine;
  Levels levels;
  std::vector<std::string> names;  // of the levels
  std::string kernels;
  std::atomic<int> in_use{-1};  // the last level that rife_pick_level chose
  static void change(Model& m, const rife_options& o) {
    try {
      if (o.output_filter) m.filter = Model::filter_named(o.output_filter);
      if (o.arithmetic) m.choose_arithmetic(o.arithmetic);
    } catch (const std::exception& e) {
      throw Failure(RIFE_BAD_ARGUMENT, e.what());
    }
  }
  rife(const rife_options& o, const rife_video& v) {
    const std::string backend = o.backend ? o.backend : kOwn;
    if (backend != kOwn) {
#ifdef RIFE_CUDA
      throw Failure(RIFE_BAD_ARGUMENT, "this library computes with CUDA only");
#else
      require(backend == "cuda", "backend \"" + backend + "\" is neither " + kOwn + " nor cuda");
      engine = open_cuda(o, v), kernels = describe_cuda_gpu(o.gpu)->kernels;
      name_levels(Model(o.model), v);
      return;
#endif
    }
    const Engine::Gpu* const device = gpu_at(o.gpu);
    if (!device) throw Failure(RIFE_NO_DEVICE, last_error);
    auto m = std::make_unique<Model>(o.model);
    kernels = checked_kernels(*m, o, *device);
    change(*m, o), model = std::move(m);
    engine = open_engine(*model, o, v, kernels, tuned(*device, o.cache, kernels).cuts);
    name_levels(*model, v);
  }
  void name_levels(const Model& m, const rife_video& v) {
    levels = Levels(m.levels_for(v.width, v.height));
    for (const Level& l : levels.all) names.push_back(name_of(l));
  }
};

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

namespace {

// Networks that are closed while the driver still compiles kernels, which nothing can stop and which takes seconds on some GPUs: each ends on a thread of its
// own. The process waits for them at its exit, as the driver may not go before they are done; on Windows threads end before libraries clean up
class Closing {
 public:
  static void add(rife* r) {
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
    std::thread([r] {
      delete r;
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

void rife_close(rife* r) {
  if (r && r->engine->stop())
    Closing::add(r);
  else
    delete r;
}

int rife_level_ready(rife* r, int level) {
  return guarded(
      [&] {
        require(r, "an argument is NULL");
        require_level(r, level);
        return r->engine->ready(level) ? 1 : 0;
      },
      -1);
}

rife_status rife_level_kernels(const rife* r, int level, int* done, int* needed) {
  return status([&] {
    require(done && needed, "an argument is NULL");
    if (r) require_level(r, level);
    const Engine::Kernels k = r ? r->engine->kernels(level) : kernels_of_check();
    *done = k.done, *needed = k.needed;
  });
}

// make(engine): the frame, and how long it took
template <class F>
static rife_status interpolated(rife* r, const rife_frame* a, const rife_frame* b, float t, int level, rife_output* out, F make) {
  return status([&] {
    require(r && a && b && out, "an argument is NULL");
    require_buffers_exist(a->buffer || b->buffer || out->buffer);
    require(t >= 0 && t <= 1, "t is not between 0 and 1");
    require_level(r, level);
    out->milliseconds = make(*r->engine);
  });
}

rife_status rife_interpolate(rife* r, const rife_frame* a, const rife_frame* b, float t, int level, rife_output* out) {
  return interpolated(r, a, b, t, level, out, [&](Engine& e) { return e.interpolate(*a, *b, t, level, *out, nullptr); });
}

#ifdef RIFE_OPPONENTS
rife_status rife_interpolate_beside(rife* r, const rife_frame* a, const rife_frame* b, float t, int level, rife_method method, rife_area area,
                                    rife_output* out) {
  return interpolated(r, a, b, t, level, out, [&](Engine& e) {
    require(method == RIFE_DIS || method == RIFE_MEMC, "there is no such method");
    require(area.x >= 0 && area.y >= 0 && area.width > 0 && area.height > 0, "the area is empty or begins outside of the picture");
    const Engine::Beside beside = {method, area};
    return e.interpolate(*a, *b, t, level, *out, &beside);
  });
}
#endif

rife_status rife_pass(rife* r, const rife_frame* a, rife_output* out) {
  return status([&] {
    require(r && a && out, "an argument is NULL");
    require_buffers_exist(a->buffer || out->buffer);
    out->milliseconds = r->engine->pass(*a, *out);
  });
}

rife_status rife_compare_on_gpu(rife* r, const rife_frame* a, const rife_frame* b, rife_change* change) {
  return status([&] {
    require(r && a && b && change, "an argument is NULL");
    require_buffers_exist(a->buffer || b->buffer);
    *change = r->engine->compare(*a, *b);
  });
}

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

const char* rife_kernels(const rife* r) { return r->kernels.c_str(); }

double rife_level_milliseconds(const rife* r, int level) { return level < 0 || level >= r->levels.size() ? 0 : r->engine->milliseconds(level); }

int rife_pick_level(rife* r, double milliseconds, rife_wish wish) {
  const int level = std::clamp(wish.level, 0, r->levels.size() - 1);
  if (!wish.stays) return r->in_use = r->engine->pick(milliseconds, level);
  if (r->in_use != level && rife_level_ready(r, level)) r->in_use = level;  // also if it cannot be made ready: whoever computes with it gets the reason
  return r->in_use;
}

rife_status rife_set_gap(rife* r, float gap) {
  return status([&] {
    require(r, "an argument is NULL");
    require(gap >= 0 && gap <= 10, "the gap is a share of the work, 0 to 10");
    r->engine->set_gap(gap);
  });
}

int rife_gpu_count(void) {
  return guarded([] { return static_cast<int>(gpus().size()); }, -1);
}

const char* rife_gpu_name(int gpu) { return text_of(gpu, &Engine::Gpu::name); }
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

#ifdef RIFE_CUDA
int rife_cuda_gpu_count(void) { return rife_gpu_count(); }
const rife_gpu* rife_describe_cuda_gpu(int gpu) { return rife_describe_gpu(gpu); }
#else
int rife_cuda_gpu_count(void) { return guarded(count_cuda_gpus, -1); }
const rife_gpu* rife_describe_cuda_gpu(int gpu) {
  return guarded([&] { return describe_cuda_gpu(gpu); }, static_cast<const rife_gpu*>(nullptr));
}
#endif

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
    checked_kernels(model, *options, *g);  // the plain ones first: a film that is opened meanwhile then waits for nothing
    checked_kernels(model, *options, *g, true);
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
    const std::string kernels = checked_kernels(model, *options, *g);
    const bool plain = kernels == kPlain;
    const std::vector<rife_video> all(videos, videos + count);
    const Tuning found = Engine::tune(model, *options, plain, all, [&](double done) { return !progress || progress(user, done); });
    for (const rife_video& v : all) {  // the next film finds its kernels in the cache
      const std::unique_ptr<Engine> engine = Engine::open(model, *options, v, plain, found.cuts);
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
