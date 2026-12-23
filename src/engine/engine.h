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
  // See rife_interpolate; returns the GPU time in milliseconds, copies included
  double interpolate(const rife_frame& a, const rife_frame& b, float t, int level, const rife_output& out);
  double pass(const rife_frame& a, const rife_output& out);       // rife_pass; also the time
  rife_change compare(const rife_frame& a, const rife_frame& b);  // rife_compare on the GPU
  // Both only with options.realtime, see LevelChoice
  double milliseconds(int level) const;
  int pick(double most, int best) const;
  void set_gap(float gap);  // rife_set_gap

  struct Gpu {
    std::string name, id, driver, kernels;
  };
  static std::vector<Gpu> gpus();

 private:
  struct State;
  std::unique_ptr<State> state_;
};
