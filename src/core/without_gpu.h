// When a program takes the processor though nobody has asked for it, and what it says then.
#pragma once
#include <string>

#include "rife.h"

inline std::string without_gpu() {
  const int n = rife_gpu_count();
  const rife_gpu* const gpu = n > 0 ? rife_describe_gpu(0) : nullptr;
  const std::string why = n < 0          ? rife_error()
                          : !gpu         ? "there is none"
                          : gpu->missing ? std::string(gpu->name) + ": " + gpu->missing
                                         : std::string(gpu->name) + " is software";
  return "no GPU here runs the engine (" + why + "); the processor computes: " + rife_gpu_name(RIFE_PROCESSOR);
}

// Behind a rife_open that has failed on a GPU that nobody has named: whether the processor takes its place, as its pictures are right
inline bool processor_instead() { return rife_error_code() == RIFE_WRONG_PICTURE && !rife_describe_gpu(RIFE_PROCESSOR)->missing; }
inline std::string instead_of_gpu() { return std::string(rife_error()) + "; the processor computes: " + rife_gpu_name(RIFE_PROCESSOR); }
