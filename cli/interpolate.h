// New frames for a whole video, and new pictures between others.
#pragma once
#include <string>
#include <vector>

#include "action.h"
#include "media.h"

struct Computing {
  std::string model;  // file
  int gpu = 0;
  int below_best = 0;  // levels
};

struct Job {
  std::string input, output;
  Video video;
  Computing computing;
  Fraction fps;         // of the output
  double slowdown = 1;  // the output lasts this many times as long
  std::string sound;    // slow, keep or none; ignored without slowdown
};
Json interpolate(const Job& job, const Run& run);

struct PictureJob {
  struct Output {
    size_t first;  // between this input and the next one
    float t;
    std::string file;
  };
  std::vector<std::string> inputs;
  std::vector<Output> outputs;
  Computing computing;
  bool cuts = false;  // nothing is computed between pictures of different scenes
  float webp_quality = 100;
};
void interpolate(const PictureJob& job, const Run& run);
