// Names of the parts of the engine that can be turned off (rife_part), for programs and players: "shared_run,correction", or "all"
#pragma once
#include <sstream>
#include <string>

#include "failure.h"

constexpr struct {
  int bit;
  const char* name;
} kParts[] = {{RIFE_SHARED_RUN, "shared_run"},
              {RIFE_LOCAL_CORRECTION, "local_correction"},
              {RIFE_CORRECTION, "correction"},
              {RIFE_SPARSE_MOTION, "sparse_motion"},
              {RIFE_ALL_PARTS, "all"}};

inline int parts_of(const std::string& names) {
  int bits = 0;
  std::istringstream list(names);
  for (std::string name; std::getline(list, name, ',');) {
    int bit = 0;
    for (const auto& part : kParts)
      if (name == part.name) bit = part.bit;
    if (!bit)
      throw Failure(RIFE_BAD_ARGUMENT, "the engine has no part " + name + "; there are shared_run, local_correction, correction, sparse_motion, and all");
    bits |= bit;
  }
  return bits;
}
