// New frames for a whole video, and new pictures between others.
#pragma once
#include <string>
#include <vector>

#include "action.h"
#include "media.h"
#include "network.h"

struct Job {
  std::string input, output;
  Video video;
  Choice choice;
  Computing computing;
  Fraction fps;          // of the output
  double slowdown = 1;   // the output lasts this many times as long
  std::string sound;     // slow, keep or none; ignored without slowdown
  bool editing = false;  // the result is for a program that edits
  std::string right;     // what the right half shows instead, see kRight; empty: new frames like the left one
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
