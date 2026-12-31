#pragma once
#include <algorithm>
#include <cstddef>
#include <cstring>
#include <vector>

#include "rife.h"

// How the samples of a pixel lie in plane 0
struct Samples {
  int of_a_pixel;
  bool blue_first;
  explicit Samples(const rife_video& v) : of_a_pixel(!v.order ? 1 : v.order == RIFE_RGB || v.order == RIFE_BGR ? 3 : 4), blue_first(v.order >= RIFE_BGR) {}
};

// The small copy of a frame's first plane that frames are compared by
struct Cells {
  int h = 0, w = 0;
  std::vector<float> means;  // in 8-bit steps
  Cells() = default;
  explicit Cells(const rife_video& v, const void* from = nullptr)  // of a frame as it comes back; without `from` the means are still to come
      : h(v.height / size(v)), w(v.width / size(v)) {
    if (from) {
      means.resize(static_cast<size_t>(h) * w);
      std::memcpy(means.data(), from, means.size() * sizeof(float));
    }
  }
  float at(int y, int x) const { return means[static_cast<size_t>(y) * w + x]; }
  static int size(const rife_video& v) { return std::max(1, (std::min(v.width, v.height) + 18) / 36); }  // pixels per side, so that there are about 36 rows
};
Cells cells_of(const rife_video& v, const rife_frame& f);  // looks at plane 0
rife_change compare(const Cells& a, const Cells& b);

// Limits for the result of rife_compare that suit video (measured with tools/check_cuts.py, see compare.cpp)

constexpr double kCut = 0.8;   // `cut` above it: another scene
constexpr double kSame = 1.0;  // `brightest` below it: the same picture, encoded again
inline rife_motion motion_of(const rife_change& c) { return c.brightest < kSame ? RIFE_STILL : c.cut > kCut ? RIFE_CUT : RIFE_MOVES; }
