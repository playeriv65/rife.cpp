// The C interface: checks arguments, turns exceptions into return values.
#include "rife.h"

#include <cstring>
#include <exception>
#include <stdexcept>
#include <string>
#include <vector>

#include "core/model.h"
#include "engine/engine.h"

namespace {

thread_local std::string last_error;

template <class F>
auto guarded(F f, decltype(f()) failed) noexcept -> decltype(f()) {
  try {
    return f();
  } catch (const std::exception& e) {
    last_error = e.what();
    return failed;
  }
}

void require(bool ok, const std::string& what) {
  if (!ok) throw std::invalid_argument(what);
}

const std::vector<std::string>& gpus() {
  static const std::vector<std::string> names = Engine::gpus();
  return names;
}

}  // namespace

struct rife {
  Model model;
  Engine engine;
  rife(const rife_options& o, const rife_video& v) : model(o.model), engine(model, o, v) {}
  int exits() const { return static_cast<int>(model.exits.size()); }
};

rife* rife_open(const rife_options* options, const rife_video* video) {
  return guarded(
      [&] {
        require(options && options->model, "no model file is given");
        require(video && video->width > 0 && video->height > 0, "the video has no size");
        require(video->bits >= 8 && video->bits <= 16, "the video has " + std::to_string(video->bits) + " bits per sample, 8 to 16 are supported");
        require((video->subsample_x | video->subsample_y | 1) == 1, "the chroma planes may have full or half size only");
        require(options->network_height >= 0 && options->network_height <= video->height, "network_height exceeds the height of the video");
        const int n = static_cast<int>(gpus().size());
        require(options->gpu >= 0 && options->gpu < n, "GPU " + std::to_string(options->gpu) + " does not exist, there are " + std::to_string(n));
        return new rife(*options, *video);
      },
      nullptr);
}

void rife_close(rife* r) { delete r; }

int rife_interpolate(rife* r, const rife_frame* a, const rife_frame* b, float t, int exit, const rife_output* out) {
  return guarded(
      [&] {
        require(r && a && b && out, "an argument is NULL");
        require(t >= 0 && t <= 1, "t is not between 0 and 1");
        require(exit >= 0 && exit < r->exits(), "exit " + std::to_string(exit) + " does not exist, the model has " + std::to_string(r->exits()));
        r->engine.interpolate(*a, *b, t, exit, *out);
        return 0;
      },
      1);
}

int rife_exits(const rife* r) { return r->exits(); }

int rife_pick_exit(const rife* r, double milliseconds) {
  int exit = r->exits() - 1;
  while (exit && r->engine.milliseconds(exit) > milliseconds) --exit;
  return exit;
}

int rife_gpu_count(void) {
  return guarded([] { return static_cast<int>(gpus().size()); }, -1);
}

const char* rife_gpu_name(int gpu) {
  return guarded(
      [&] {
        require(gpu >= 0 && gpu < static_cast<int>(gpus().size()), "GPU " + std::to_string(gpu) + " does not exist");
        return gpus()[gpu].c_str();
      },
      nullptr);
}

const char* rife_error(void) { return last_error.c_str(); }

const char* rife_version(void) { return RIFE_VERSION; }
