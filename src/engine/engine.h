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
  void interpolate(const rife_frame& a, const rife_frame& b, float t, int level, const rife_output& out);  // see rife_interpolate
  double milliseconds(int level) const;                                                                    // recent GPU time of a call, copies included

  struct Gpu {
    std::string name, id;
  };
  static std::vector<Gpu> gpus();

 private:
  struct State;
  std::unique_ptr<State> state_;
};
