// What a screen shows at a time between two frames: one of them, or a new one. The one rule for all programs and packages (rife_shown_at); tests/times.tsv
// has cases that each of them is held to
#pragma once
#include <algorithm>

enum class Shown { kFirst, kNew, kSecond };  // as rife_shown

// from, to: when the two frames are shown, s. Nobody sees a millisecond, and files round their times to one: a time that was meant to be that of a frame is
// up to that far from it. Where frames follow each other fast that would be too much
inline Shown shown_at(double from, double to, double time) {
  const double close = std::min(1e-3, (to - from) / 8);
  if (time - from <= close) return Shown::kFirst;
  return to - time <= close ? Shown::kSecond : Shown::kNew;
}
