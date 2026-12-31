// What bench/clip.py writes: two frames and what the fp32 network computes between them. A line of text, then planes without gaps.
#pragma once
#include <algorithm>
#include <fstream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

#include "rife.h"

struct Clip {
  rife_video video{};
  int lines = 0;            // of the network's picture
  float time = 0;           // of the output frame
  int off = 0;              // the parts of the engine (rife_part) without which the expected frames are made
  std::vector<int> blocks;  // the last ones, an expected frame for each
  std::vector<std::vector<char>> frames, expected;

  int shorter() const { return std::min(video.width, video.height); }

  // Only the output after `block`, of a picture of `of` lines; whether the clip holds its expected frame
  bool choose(int of, int block) {
    const auto it = std::find(blocks.begin(), blocks.end(), block);
    const bool held = (of ? of : shorter()) == (lines ? lines : shorter()) && it != blocks.end();
    if (held) expected = {std::move(expected[it - blocks.begin()])};
    lines = of, blocks = {block};
    return held;
  }

  explicit Clip(const std::string& path) {
    std::ifstream f(path, std::ios::binary);
    std::string line, word;
    std::getline(f, line);
    std::istringstream head(line);
    head >> word >> video.width >> video.height >> video.bits >> video.subsample_x >> video.subsample_y >> video.rgb >> lines >> time;
    if (!head || word != "clip") throw std::runtime_error(path + " is not a file of clip.py");
    for (int k = 0; head >> k;) blocks.push_back(k);
    head.clear(), head >> word >> off;  // "off 4", if parts are missing
    const auto half = [](int n, int s) { return static_cast<size_t>((n + s) >> s); };
    const size_t samples = static_cast<size_t>(video.width) * video.height + 2 * half(video.width, video.subsample_x) * half(video.height, video.subsample_y);
    for (size_t i = 0; i < 2 + blocks.size(); ++i) {
      std::vector<char> p(samples * (video.bits > 8 ? 2 : 1));
      if (!f.read(p.data(), static_cast<std::streamsize>(p.size()))) throw std::runtime_error(path + " is cut off");
      (i < 2 ? frames : expected).push_back(std::move(p));
    }
  }
};
