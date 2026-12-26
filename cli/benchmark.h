// How long new frames take on this computer.
#pragma once
#include "action.h"
#include "network.h"

struct Benchmark {
  Computing computing;  // at every level
  int width, height;
  double fps;      // of the result; the source is film with 24
  double seconds;  // of playback per level
};

Json benchmark(const Benchmark& b, const Run& run);

// What the presets mean on this computer (src/core/levels.h), from times of about ten seconds, and what memory and arithmetic of the GPU
// reach now. briefly: for 1080p only, in about five seconds
Json find_presets(const Computing& c, bool briefly, const Run& run);
// The same from the `sizes` of an earlier result, without a GPU: the rule may have changed since. Throws if they are none
Json presets_of(const std::string& model, const std::string& sizes);
Json rates(const rife_rates& r);  // those that the GPU has
