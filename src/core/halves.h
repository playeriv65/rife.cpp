// Two ways to show a film beside each other: new frames on the left, something else on the right.
#pragma once
#include <cstdint>
#include <cstring>

#include "rife.h"

// Where the right half begins, on a sample of every plane
inline int middle(const rife_video& v) { return v.width / 4 * 2; }

// The right half of `to` becomes that of `from`, a picture of the same size and format with three planes
inline void take_right_half(const rife_video& v, const void* const from[3], const ptrdiff_t from_stride[3], const rife_output& to) {
  const int bytes = v.bits > 8 ? 2 : 1;
  for (int i = 0; i < 3; ++i) {
    const int sub_x = i ? v.subsample_x : 0, sub_y = i ? v.subsample_y : 0, w = (v.width + sub_x) >> sub_x, h = (v.height + sub_y) >> sub_y,
              left = middle(v) >> sub_x;
    for (int y = 0; y < h; ++y)
      std::memcpy(static_cast<char*>(to.plane[i]) + y * to.stride[i] + static_cast<ptrdiff_t>(left) * bytes,
                  static_cast<const char*>(from[i]) + y * from_stride[i] + static_cast<ptrdiff_t>(left) * bytes, static_cast<size_t>(w - left) * bytes);
  }
}
