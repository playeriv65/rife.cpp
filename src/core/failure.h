// An error with the reason that the C interface names (rife_error_code)
#pragma once
#include <stdexcept>
#include <string>

#include "rife.h"

struct Failure : std::runtime_error {
  Failure(rife_status code, const std::string& message) : std::runtime_error(message), code(code) {}
  rife_status code;
};

// The signal processor beside the GPU does not start, or has stopped: the same can be computed without it
struct DspFailure : Failure {
  explicit DspFailure(const std::string& message, const std::string& gpu = {}) : Failure(RIFE_FAILED, message), gpu(gpu) {}
  std::string gpu;  // checked replacement when the GPU alone needs different kernels and the DSP itself is fine
};
