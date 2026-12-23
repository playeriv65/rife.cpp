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
  void pass(const rife_frame& a, const rife_output& out);         // the frame as it is
  rife_change compare(const rife_frame& a, const rife_frame& b);  // rife_compare on the GPU
  double milliseconds(int level) const;  // that nine calls in ten of this level keep to at the present load; only with options.realtime

  struct Gpu {
    std::string name, id, kernels;
  };
  static std::vector<Gpu> gpus();

 private:
  struct State;
  std::unique_ptr<State> state_;
};
