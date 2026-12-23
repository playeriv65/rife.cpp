// Stands in for the network where the tests are about everything around it: the output is the nearer of the two frames. RIFE_STUB_LOG names a file that gets a
// line per engine and per computed frame; RIFE_STUB_MS is the time a computation takes, one after the other as on a GPU, at the best level and
// proportionally less at the others.
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <thread>

#include "../src/core/choice.h"
#include "../src/engine/engine.h"
#ifdef _WIN32
#include <windows.h>
#endif

struct Engine::State {
  rife_video video;
  int levels;
  double ms;
  std::mutex gpu, choice_mutex;
  std::unique_ptr<LevelChoice> choice;

  double takes(int level) const { return ms * (level + 1) / levels; }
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

template <class... Args>
void log(const char* format, Args... args) {
  static std::mutex mutex;
  const std::string path = environment("RIFE_STUB_LOG");
  if (path.empty()) return;
  const std::lock_guard<std::mutex> lock(mutex);
  if (FILE* f = std::fopen(path.c_str(), "a")) std::fprintf(f, format, args...), std::fclose(f);
}

}  // namespace

Engine::Engine(const Model& model, const rife_options& options, const rife_video& video) : state_(new State) {
  state_->video = video, state_->levels = static_cast<int>(model.levels_for(video.width, video.height, options.realtime).size()),
  state_->ms = std::max(1e-3, std::atof(environment("RIFE_STUB_MS").c_str()));
  std::vector<double> alone;
  for (int l = 0; l < state_->levels; ++l) alone.push_back(state_->takes(l));
  state_->choice = std::make_unique<LevelChoice>(alone);
  log("open %dx%d %d bit, network %d rows, off %d, filter %s, %s\n", video.width, video.height, video.bits, options.network_height, options.off,
      options.output_filter ? options.output_filter : "of the model", model.int8 ? "int8" : "fp16");
}

Engine::~Engine() { log("close%s\n", ""); }

double Engine::interpolate(const rife_frame& a, const rife_frame& b, float t, int level, const rife_output& out) {
  {
    const std::lock_guard<std::mutex> lock(state_->gpu);
    std::this_thread::sleep_for(std::chrono::duration<double, std::milli>(state_->takes(level)));
  }
  const rife_frame& from = t < 0.5f ? a : b;
  const rife_video& v = state_->video;
  for (int i = 0; i < 3; ++i) {
    const int w = i ? (v.width + v.subsample_x) >> v.subsample_x : v.width, h = i ? (v.height + v.subsample_y) >> v.subsample_y : v.height;
    for (int y = 0; y < h; ++y)
      std::memcpy(static_cast<char*>(out.plane[i]) + y * out.stride[i], static_cast<const char*>(from.plane[i]) + y * from.stride[i],
                  static_cast<size_t>(w) * (v.bits > 8 ? 2 : 1));
  }
  log("frame %u %u t %.4f level %d full %d chroma %d\n", static_cast<unsigned>(a.id), static_cast<unsigned>(b.id), t, level, a.full_range, a.chroma_location);
  const std::lock_guard<std::mutex> lock(state_->choice_mutex);
  state_->choice->add(level, a.id, b.id, state_->takes(level), std::chrono::steady_clock::now());
  return state_->takes(level);
}

void Engine::set_gap(float gap) { log("gap %.2f\n", gap); }

int Engine::pick(double most, int best) const {
  const std::lock_guard<std::mutex> lock(state_->choice_mutex);
  return state_->choice->pick(most, best, std::chrono::steady_clock::now());
}

double Engine::milliseconds(int level) const {
  const std::lock_guard<std::mutex> lock(state_->choice_mutex);
  return state_->choice->milliseconds(level);
}

std::vector<Engine::Gpu> Engine::gpus() { return {{"stub", "0", "none 1", "none"}}; }
