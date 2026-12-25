// How the layers of a network are cut into waves on a GPU that has been asked for its fastest ways (rife_tune), in place of the rules in Network::conv.
#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdlib>
#include <iterator>
#include <map>
#include <string>

struct Cuts {
  // With matrix steps: tiles of output channels per wave, waves that share a sum, tiles of pixels per group; with those of 64 x 64 the waves of the whole layer
  // alone. Without: pixels in a row per group, lanes that share a sum, and 1 for buffers that are bound instead of pointers. 0: by the rules
  using Cut = std::array<int, 3>;
  std::map<std::string, std::map<int, Cut>> layers;  // by kind and channels, then by the places of the map

  // Of the map that is closest in size, if it is close: films come in other shapes than those that were timed
  Cut of(const std::string& layer, int places) const {
    constexpr double kClose = 1.25;
    const auto known = layers.find(layer);
    if (known == layers.end()) return {};
    const auto apart = [&](const auto& c) { return std::abs(std::log(static_cast<double>(c.first) / places)); };
    const auto best = std::min_element(known->second.begin(), known->second.end(), [&](const auto& a, const auto& b) { return apart(a) < apart(b); });
    return best != known->second.end() && apart(*best) < std::log(kClose) ? best->second : Cut{};
  }
  bool any() const {
    return std::any_of(layers.begin(), layers.end(),
                       [](const auto& l) { return std::any_of(l.second.begin(), l.second.end(), [](const auto& c) { return c.second != Cut{}; }); });
  }
};
