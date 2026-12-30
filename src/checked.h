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

// "matrix 64x64x16 + Hexagon v81 1f3a5c7e": the kernels of the GPU, and what computes beside them (Engine::Gpu::dsp)
bool with_dsp(const std::string& kernels);
std::string without_dsp(const std::string& kernels);

enum class Kinds { kAll, kGpuAlone, kUntried };  // kUntried: also Engine::Gpu::untried, of which the first right picture is computed

// What to compute with: the GPU's kernels together with the DSP, else they alone, else the plain ones: the first that is not wrong, does not fail and has not
// crashed. Throws RIFE_WRONG_PICTURE if none is left. `model` is as the file has it. A model without a test picture gets no DSP
std::string checked_kernels(const Model& model, const rife_options& options, const Engine::Gpu& gpu, Kinds which = Kinds::kAll);

// Remembers for rife_checks that the DSP of these kernels did not start for a film, or has stopped in one. It gets its test picture again before the next film
void note_dsp_failure(const Model& model, const rife_options& options, const Engine::Gpu& gpu, const std::string& kernels, bool started,
                      const std::string& why);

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

// Whether two programs have ended while they checked matrix kernels there, which are not used since then. cache: rife_options
bool matrix_given_up(const Engine::Gpu& gpu, const char* cache);

// Whether other programs with matrix units may run there: none have crashed twice, and if nobody had tried them, they have been right
bool matrix_works(const Engine::Gpu& gpu);
