// Which source frames an output frame lies between, for a constant frame rate.
#pragma once
#include <cstdint>
#include <numeric>

struct Position {
  int64_t frame;  // the last source frame that is not later
  double t;       // from there to the next one, 0 to 1
};

// Source frames per output frame, as an exact fraction
struct Step {
  int64_t num, den;
  Step(int64_t n, int64_t d) : num(n / std::gcd(n, d)), den(d / std::gcd(n, d)) {}
  Position at(int64_t n) const { return {n * num / den, static_cast<double>(n * num % den) / static_cast<double>(den)}; }
  int64_t frames(int64_t source) const { return (source * den + num - 1) / num; }  // output frames within `source` source frames
};
