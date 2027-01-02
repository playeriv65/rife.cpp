// Which source frames an output frame lies between.
#pragma once
#include <cstdint>
#include <numeric>
#include <optional>

#include "shown.h"

struct Position {
  int64_t frame;  // the last source frame that is not later
  double t;       // from there to the next one, 0 to 1
};

// The source frame itself where that is shown instead of a new one. seconds: between the two source frames
inline Position settled(const Position& p, double seconds) {
  const Shown shown = shown_at(0, seconds, p.t * seconds);
  return shown == Shown::kNew ? p : Position{p.frame + (shown == Shown::kSecond), 0};
}

// Source frames per output frame, as an exact fraction
struct Step {
  int64_t num, den;
  Step(int64_t n, int64_t d) : num(n / std::gcd(n, d)), den(d / std::gcd(n, d)) {}
  Position at(int64_t n) const { return {n * num / den, static_cast<double>(n * num % den) / static_cast<double>(den)}; }
};

// How many new frames lie between the source frames around output frame n, as far as it matters: 0 if n is none, 1 if it is the only one, 2 for more.
// at(n): its Position, or nothing beyond the source frames that are known
template <class At>
int new_frames_beside(int64_t n, const At& at) {
  const auto new_after = [&](int64_t m) -> int64_t {
    const std::optional<Position> p = m < 0 ? std::nullopt : std::optional<Position>(at(m));
    return p && p->t > 0 ? p->frame : -1;
  };
  const int64_t here = new_after(n);
  return here < 0 ? 0 : new_after(n - 1) == here || new_after(n + 1) == here ? 2 : 1;
}
