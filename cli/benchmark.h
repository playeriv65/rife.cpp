// How long new frames take on this computer.
#pragma once
#include "action.h"
#include "network.h"

struct Benchmark {
  Computing computing;  // at every quality
  int width, height;
  double fps;      // of the result; the source is film with 24
  double seconds;  // of playback per level
};

Json benchmark(const Benchmark& b, const Run& run);
