// The network on the GPU, as the C interface needs it: what this library itself computes with (open), or another library (open_other). Reports errors as
// exceptions.
#pragma once
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

#include "../core/cuts.h"
#include "../core/failure.h"
#include "../core/model.h"
#include "rife.h"

inline bool use_semaphore(const char* wait) {
  if (!wait || std::string_view(wait) == "event") return false;
  if (std::string_view(wait) == "semaphore") return true;
  throw Failure(RIFE_BAD_ARGUMENT, "npu_wait must be event or semaphore");
}

struct Tuning {  // what rife_tune has found
  Cuts cuts;
  std::vector<rife_gain> gains;
};

// Engine::Gpu::kernels without matrix units: in fp16, and all in fp32
constexpr char kPlain[] = "plain", kPlainFp32[] = "plain fp32";

class Engine {
 public:
  // kernels: one of Gpu::kernels. dsp: together with Gpu::dsp; if that does not start or stops later, this and every function that computes throw DspFailure,
  // and the engine only does what needs no network any more
  static std::unique_ptr<Engine> open(const Model& model, const rife_options& options, const rife_video& video, const std::string& kernels, bool dsp,
                                      const Cuts& cuts = {});
  virtual ~Engine() = default;
  virtual void before_gpu_alone(std::function<void()>&&) {}  // for a DSP engine, before it times or uses the GPU on its own
  virtual bool used_dsp() const { return with_dsp(); }
  virtual void prepare_check(int, float) {}  // this engine will only compute the model's test picture
  struct Beside;                             // rife_interpolate_beside: method and area
  // See rife_interpolate_one_of; returns the GPU time in milliseconds, copies included
  virtual double interpolate(const rife_frame& a, const rife_frame& b, float t, int level, int outputs, const rife_output& out, const Beside* beside) = 0;
  virtual void benchmark_frame(int) { throw Failure(RIFE_BAD_ARGUMENT, "benchmark needs frames on the GPU"); }
  virtual void prepare(const rife_frame& f, int level) = 0;  // rife_prepare
  virtual void release(uint64_t id) = 0;                     // rife_release
  virtual rife_memory* import(const rife_memory_info&) { throw Failure(RIFE_BAD_ARGUMENT, "only the backend vulkan on a GPU computes from shared memory"); }
  virtual void free(rife_memory*) {}
  virtual bool owns(const rife_memory*) const { return false; }               // whether it was imported here and not freed
  virtual double pass(const rife_frame& a, const rife_output& out) = 0;       // rife_pass; also the time
  virtual rife_change compare(const rife_frame& a, const rife_frame& b) = 0;  // rife_compare on the GPU
  virtual bool ready(int level) = 0;                                          // rife_level_ready
  virtual bool with_dsp() const { return false; }                             // it was asked for, and has room for this model and size of video
  struct Kernels {
    int done, needed;
  };
  virtual Kernels kernels(int level) const = 0;  // rife_level_kernels
  // Both only with options.realtime, see LevelChoice
  virtual double milliseconds(int level) const = 0;
  virtual int pick(double most, int best) = 0;
  // Nothing more is prepared. Whether the destructor has to wait for what the driver or the GPU has begun
  virtual bool stop() = 0;
  virtual void set_gap(float gap) = 0;  // rife_set_gap
  // What the last call of `interpolate`, with this level and frame `a`, has left in the maps of the network: the values that Check::stages names
  virtual std::vector<float> stages(int level, uint64_t a) = 0;

  struct Feature {
    std::string id, name, technical, value;
    bool present;
    rife_use use;
  };
  struct Gpu {
    std::string name, id, driver;
    std::vector<std::string> kernels;  // that its driver has what is needed for, the fastest first; at least one
    std::string kind, vulkan;
    uint64_t memory;
    std::string missing;  // empty: it runs the engine
    std::vector<Feature> features;
    std::string dsp;     // a signal processor that computes beside it, with a number made of the program for it: "Hexagon v81 1f3a5c7e"; empty: none
    std::string luid{};  // the number of the adapter in Windows, 8 bytes; empty elsewhere
    bool (*same_adapter)(const std::string& luid, const void* other) = nullptr;  // whether another adapter of Windows is of a GPU like this one
  };
  static std::vector<Gpu> gpus();
  static rife_rates measure(int gpu, const std::string& kernels, bool briefly);  // see rife_measure_gpu
  // See rife_tune. progress: 0 to 1, returns whether to go on
  static Tuning tune(const Model& model, const rife_options& options, const std::string& kernels, const std::vector<rife_video>& videos,
                     const std::function<bool(double)>& progress);
};

#ifdef RIFE_OPPONENTS
struct Engine::Beside {
  rife_method method;
  rife_area area;
};
#endif

// The other engine, which is a library of its own beside this one (loaded.cpp), as most programs never need it: for CUDA, on a Mac for Vulkan
#ifdef RIFE_METAL
constexpr char kOther[] = "vulkan";
#else
constexpr char kOther[] = "cuda";
#endif
std::unique_ptr<Engine> open_other(const rife_options& options, const rife_video& video);
const rife_gpu* describe_other_gpu(int gpu);
int count_other_gpus();
// The engine on the processor of the computer (cpu/), a part of this library
std::unique_ptr<Engine> open_cpu(const Model& model, const rife_options& options, const rife_video& video);
const Engine::Gpu& describe_cpu();
