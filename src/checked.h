// Whether a GPU computes right pictures: found out with the test picture of the model file before a network is opened there for the first time, and remembered
// in the folder for the cache, one file per GPU. A driver that computes wrongly reports nothing, and one that crashes would do so at every start.
#pragma once
#include <memory>
#include <string>
#include <vector>

#include "core/model.h"
#include "engine/engine.h"
#include "rife.h"

constexpr char kPlain[] = "plain";  // Engine::Gpu::kernels without matrix units

// The kernels to compute with: those of the GPU, or the plain ones if those are wrong, fail or have crashed. Throws RIFE_WRONG_PICTURE if none is left. `model`
// is as the file has it. Those that nobody has tried on such a GPU only count after a right picture, which with `try_new` it computes
std::string checked_kernels(const Model& model, const rife_options& options, const Engine::Gpu& gpu, bool try_new = false);

// The engine that the options name, of this library
std::unique_ptr<Engine> open_engine(const Model& model, const rife_options& options, const rife_video& video, const std::string& kernels,
                                    const Cuts& cuts = {});

// Of a test picture that this process computes now, else 0 of 0; rife_level_kernels
Engine::Kernels kernels_of_check();

struct CheckNote {  // a line of the file; rife_check
  std::string model, kernels, result;
  double db = 0;
  std::string detail;
  std::string weights;  // which: a number made of the picture that they give
};
// Of this version of the library, the oldest first; none that a program has given up itself. A check without an end is "unfinished"
std::vector<CheckNote> notes_of(const std::string& gpu_id, const std::string& driver, const std::string& cache);

// Whether other programs with matrix units may run there: none have crashed, and if nobody had tried them, they have been right
bool matrix_works(const Engine::Gpu& gpu);
