// What bench/clip.py writes: two frames and what the fp32 network computes between them. A line of text, then planes without gaps.
#pragma once
#include <algorithm>
#include <fstream>
#include <map>
#include <sstream>
#include <stdexcept>
#include <string>
#include <tuple>
#include <vector>

#include "rife.h"

struct Clip {
  rife_video video{};
  int lines = 0;            // of the network's picture
  float time = 0;           // of the output frame
  int off = 0;              // the parts of the engine (rife_part) without which the expected frames are made
  std::vector<int> blocks;  // the last ones, an expected frame for each
  std::vector<std::vector<char>> frames;
  using Output = std::tuple<int, int, int, float, std::string>;  // lines, last block, older slot, time, filter override
  std::map<Output, std::vector<char>> expected;

  int shorter() const { return std::min(video.width, video.height); }

  const std::vector<char>* picture(int of, int last, int older, float t, const std::string& filter = {}) const {
    const auto it = expected.find({of ? of : shorter(), last, older, t, filter});
    return it == expected.end() ? nullptr : &it->second;
  }

  bool choose(int of, int block) {
    lines = of, blocks = {block};
    return picture(lines, block, 0, time) != nullptr;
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
    const auto read = [&] {
      std::vector<char> p(samples * (video.bits > 8 ? 2 : 1));
      if (!f.read(p.data(), static_cast<std::streamsize>(p.size()))) throw std::runtime_error(path + " is cut off");
      return p;
    };
    frames.push_back(read());
    frames.push_back(read());
    for (const int last : blocks) expected.emplace(Output{lines ? lines : shorter(), last, 0, time, ""}, read());
    for (; std::getline(f, line);) {
      std::istringstream entry(line);
      int of, last, older;
      float t;
      std::string filter;
      if (!(entry >> word >> of >> last >> older >> t >> filter) || word != "output") throw std::runtime_error(path + " has a bad output header");
      expected.emplace(Output{of ? of : shorter(), last, older, t, filter == "-" ? "" : filter}, read());
    }
  }
};
