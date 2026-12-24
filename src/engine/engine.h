// The network on the GPU, as the C interface needs it. Reports errors as exceptions.
#pragma once
#include <memory>
#include <string>
#include <vector>

#include "../core/model.h"
#include "rife.h"

class Engine {
 public:
  Engine(const Model& model, const rife_options& options, const rife_video& video);
  ~Engine();
  struct Beside;  // rife_interpolate_beside: method and area
  // See rife_interpolate; returns the GPU time in milliseconds, copies included
  double interpolate(const rife_frame& a, const rife_frame& b, float t, int level, const rife_output& out, const Beside* beside = nullptr);
  double pass(const rife_frame& a, const rife_output& out);       // rife_pass; also the time
  rife_change compare(const rife_frame& a, const rife_frame& b);  // rife_compare on the GPU
  bool ready(int level);                                          // rife_level_ready
  // Both only with options.realtime, see LevelChoice
  double milliseconds(int level) const;
  int pick(double most, int best);
  // Nothing more is prepared. Whether the destructor has to wait for what the driver or the GPU has begun
  bool stop();
  void set_gap(float gap);  // rife_set_gap

  struct Feature {
    std::string id, name, technical, value;
    bool present;
    rife_use use;
  };
  struct Gpu {
    std::string name, id, driver, kernels, kind, vulkan;
    size_t memory;
    std::string missing;  // empty: it runs the engine
    std::vector<Feature> features;
  };
  static std::vector<Gpu> gpus();
  static rife_rates measure(int gpu);  // see rife_measure_gpu

 private:
  struct State;
  std::unique_ptr<State> state_;
};

#ifdef RIFE_OPPONENTS
struct Engine::Beside {
  rife_method method;
  rife_area area;
};
#endif
