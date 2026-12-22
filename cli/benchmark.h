// How long new frames take on this computer.
#pragma once
#include <string>

#include "action.h"

struct Benchmark {
  std::string model;  // file
  int gpu, width, height;
  double fps;      // of the result; the source is film with 24
  double seconds;  // of playback per level
};

Json benchmark(const Benchmark& b, const Run& run);
