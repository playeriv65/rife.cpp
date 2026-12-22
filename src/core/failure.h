// An error with the reason that the C interface names (rife_error_code)
#pragma once
#include <stdexcept>
#include <string>

#include "rife.h"

struct Failure : std::runtime_error {
  Failure(rife_status code, const std::string& message) : std::runtime_error(message), code(code) {}
  rife_status code;
};
