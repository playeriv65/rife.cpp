// Limits for the result of rife_compare that suit video (measured with tools/check_cuts.py, see compare.cpp)
#pragma once

constexpr double kCut = 0.7;   // `cut` above it: another scene
constexpr double kSame = 1.0;  // `brightest` below it: the same picture, encoded again
