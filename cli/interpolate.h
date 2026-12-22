// New frames for a whole video.
#pragma once
#include <string>
#include <vector>

#include "action.h"
#include "media.h"

struct Job {
  std::string input, output;
  Video video;
  Fraction fps;         // of the output
  double slowdown = 1;  // the output lasts this many times as long
  std::string sound;    // slow, keep or none; ignored without slowdown
  std::string model;    // file
  int level = 0;        // of the model
  int gpu = 0;
};

Json interpolate(const Job& job, const Run& run);
