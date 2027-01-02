#include "network.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <thread>

#include "../src/core/halves.h"
#include "../src/core/model.h"
#include "../src/core/without_gpu.h"
#include "action.h"
#include "json.h"
#include "media.h"
#include "process.h"

int gpu_count(const std::string& backend) {
  return backend == kBackendHere ? rife_gpu_count() : backend == "cuda" ? rife_cuda_gpu_count() : rife_vulkan_gpu_count();
}

const rife_gpu& described_gpu(const std::string& backend, int gpu) {
  const rife_gpu* const g = backend == kBackendHere ? rife_describe_gpu(gpu) : backend == "cuda" ? rife_describe_cuda_gpu(gpu) : rife_describe_vulkan_gpu(gpu);
  if (!g) throw Error("no_device", rife_error(), kNotRun);
  return *g;
}

std::vector<rife_check> checks_of(const rife_gpu& gpu) {
  const rife_check* all = nullptr;
  const int n = rife_checks(&gpu, nullptr, &all);
  return {all, all + n};
}

namespace {

std::atomic<Compiled> compiled_elsewhere{};  // by the process of check_kernels

bool is_known(const Model& model, const rife_gpu& gpu, const std::string& npu_wait) {
  bool dsp = false;
  for (int i = 0; i < gpu.feature_count; ++i)
    if (!std::strcmp(gpu.features[i].id, "dsp") && gpu.features[i].use == RIFE_USED) dsp = true;
  for (const rife_check& c : checks_of(gpu)) {
    if (c.model != model.name + " " + model.date || std::strcmp(c.result, "right") != 0) continue;
    if (!dsp || (std::strstr(c.kernels, " + ") && (std::strstr(c.kernels, " semaphore") != nullptr) == (npu_wait == "semaphore"))) return true;
  }
  return false;
}

}  // namespace

void check_kernels(const std::string& model, int gpu, const std::string& npu_wait) {
  const rife_gpu* const g = gpu == RIFE_PROCESSOR ? nullptr : rife_describe_gpu(gpu);
  if (!g || g->missing) return;
  try {
    if (const Model file(model); file.check.empty() || is_known(file, *g, npu_wait)) return;
  } catch (const std::exception&) {
    return;  // rife_open says what is wrong with the file
  }
  for (size_t before = checks_of(*g).size(), now;; before = now) {
    Process check({own_program(), "device.try", "model=" + model, "device=" + std::to_string(gpu), "npu_wait=" + npu_wait, "--progress"}, Process::kClosed,
                  Process::kClosed, Process::kPipe);
    for (std::string line; check.read_line(line);) {
      if (line.empty() || line[0] != '{') continue;
      if (const Json said = Json::read(line); said.has("kernels")) {
        const Json::Array& counts = said["kernels"]["test_picture"].array();
        compiled_elsewhere = {static_cast<int>(counts[0].integer()), static_cast<int>(counts[1].integer())};
      }
    }
    const int status = check.wait();
    compiled_elsewhere = Compiled{};
    now = checks_of(*g).size();
    if (!status || status == kNotRun || cancelled() || now == before) return;  // else it has crashed, or its time was over
  }
}

rife* Interpolator::open(const Computing& c, const rife_video& video, bool realtime) {
  const auto given = [](const std::string& s) { return s.empty() ? nullptr : s.c_str(); };
  rife_options options{c.model.c_str(),   c.gpu, 0, realtime, given(c.cache), c.gpu_mhz, c.off, given(c.output_filter), given(c.arithmetic), c.backend.c_str(),
                       c.npu_wait.c_str()};
  if (c.backend == kBackendHere && c.cache.empty()) check_kernels(c.model, c.gpu, c.npu_wait);
  if (rife* const r = rife_open_sized(&options, sizeof(options), &video)) return r;
  if (!c.named && processor_instead()) {
    static std::once_flag once;
    std::call_once(once, [] { std::fprintf(stderr, "%s\n", instead_of_gpu().c_str()); });
    options.gpu = gpu_ = RIFE_PROCESSOR;
    if (rife* const r = rife_open_sized(&options, sizeof(options), &video)) return r;
  }
  const int why = rife_error_code();
  throw Error(why == RIFE_BAD_ARGUMENT ? "bad_argument"
              : why == RIFE_BAD_MODEL  ? "model_missing"
              : why == RIFE_NO_DEVICE  ? "no_device"
              : why == RIFE_FAILED     ? "device_failed"
                                       : "wrong_picture",
              rife_error(), why == RIFE_FAILED || why == RIFE_WRONG_PICTURE ? kFailed : kNotRun);
}

int Interpolator::level(const std::string& name) const {
  const int level = rife_find_level(r_, name.c_str()).level;
  if (level < 0) throw Error("bad_argument", rife_error(), kNotRun);
  return level;
}

Compiled compiled(const rife* r, int level) {
  if (const Compiled c = compiled_elsewhere; !r && c.needed) return c;
  Compiled c = {};
  if (rife_level_kernels(r, level, &c.done, &c.needed)) throw Error("device_failed", rife_error());
  return c;
}

void Interpolator::prepare(const std::vector<int>& levels, const std::function<void()>& meanwhile) const {
  for (bool all = false; !all;) {
    all = true;
    for (const int level : levels) {
      const int ready = rife_level_ready(r_, level);
      if (ready < 0) throw Error("device_failed", rife_error());
      all &= ready == 1;
    }
    if (meanwhile) meanwhile();
    if (cancelled()) throw Error("cancelled", "cancelled");
    if (!all) std::this_thread::sleep_for(std::chrono::milliseconds(5));
  }
}

void Interpolator::interpolate(const rife_frame& a, const rife_frame& b, double t, int level, int outputs, rife_output& out, int beside) const {
#ifdef RIFE_OPPONENTS
  if (beside) {
    const rife_area half = {middle(video_), 0, video_.width - middle(video_), video_.height};
    if (rife_interpolate_beside(r_, &a, &b, static_cast<float>(t), level, static_cast<rife_method>(beside), half, &out))
      throw Error("device_failed", rife_error());
    return;
  }
#else
  (void)beside;
#endif
  if (rife_interpolate_one_of(r_, &a, &b, static_cast<float>(t), level, outputs, &out)) throw Error("device_failed", rife_error());
}
