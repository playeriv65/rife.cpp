// Whether a GPU computes right pictures: found out with the test picture of the model file before a network is opened there for the first time, and remembered
// in the folder for the cache, one file per GPU. A driver that computes wrongly reports nothing, and one that crashes would do so at every start.
#pragma once
#include <string>
#include <vector>

#include "core/model.h"
#include "engine/engine.h"
#include "rife.h"

constexpr char kPlain[] = "plain";  // Engine::Gpu::kernels without matrix units

// The kernels to compute with: those of the GPU, or the plain ones if those are wrong, fail or have crashed. Throws RIFE_WRONG_PICTURE if none is left. `model`
// is as the file has it
std::string checked_kernels(const Model& model, const rife_options& options, const Engine::Gpu& gpu);

struct CheckNote {  // a line of the file; rife_check
  std::string model, kernels, result;
  double db = 0;
  std::string detail;
  std::string weights;  // which: a number made of the picture that they give
};
// Of this version of the library, the oldest first; none that a program has given up itself. A check without an end is "unfinished"
std::vector<CheckNote> notes_of(const std::string& gpu_id, const std::string& driver, const std::string& cache);

// Whether kernels with matrix units have crashed there, for programs that would run others of that kind
bool matrix_failed(const Engine::Gpu& gpu);
