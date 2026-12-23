#pragma once
#include <algorithm>
#include <cstddef>
#include <vector>

#include "rife.h"

// The small copy of a frame's first plane that frames are compared by
struct Cells {
  int h, w;
  std::vector<float> means;  // in 8-bit steps
  float at(int y, int x) const { return means[static_cast<size_t>(y) * w + x]; }
  static int size(const rife_video& v) { return std::max(1, (std::min(v.width, v.height) + 18) / 36); }  // pixels per side, so that there are about 36 rows
};
rife_change compare(const Cells& a, const Cells& b);

// Limits for the result of rife_compare that suit video (measured with tools/check_cuts.py, see compare.cpp)

constexpr double kCut = 0.7;   // `cut` above it: another scene
constexpr double kSame = 1.0;  // `brightest` below it: the same picture, encoded again
