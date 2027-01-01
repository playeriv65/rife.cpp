// Shapes of the Metal kernels. A pipeline can allow fewer threads than its device.
#pragma once
#include <cstddef>

#include "kernel_args.h"

struct MetalLimits {
  size_t memory, threads;
  constexpr bool fits(size_t lanes, size_t fixed, size_t dynamic) const { return lanes <= threads && fixed <= memory && dynamic <= memory - fixed; }
};

struct MetalGroup {
  enum Kind { Fixed, Encoder, Head, Conv } kind;
  int x, y, z;
  int tiles = 0, sharing = 0, pixels = 0;
  bool small = false;
  int more = 1;  // groups along x for the same number of pixels

  constexpr size_t threads() const { return static_cast<size_t>(x) * y * z; }
  constexpr size_t shared() const { return sharing > 1 ? threads() * tiles * pixels * 8 : 0; }
  constexpr bool fits(MetalLimits limit, size_t fixed) const { return limit.fits(threads(), fixed, shared()); }

  // Recompile after a change of shape. Keep the order of the sum whenever possible.
  constexpr bool reduce(MetalLimits limit, size_t fixed) {
    if (kind == Encoder) {
      if (fixed > limit.memory) {
        if (small) return false;
        small = true;
      } else {
        if (x <= 32) return false;
        x /= 2;
      }
    } else if (kind == Head && !small) {
      small = true;
      y = 8;
    } else if (kind == Conv) {
      if (x > 32 * sharing) {
        x /= 2;
        more *= 2;
      } else if (pixels > 1 && threads() <= limit.threads) {
        pixels /= 2;
        more *= 2;
      } else if (sharing > 1) {
        sharing /= 2;
        x /= 2;
      } else
        return false;
    } else
      return false;
    return true;
  }
};
