// Names for the levels of a model, in programs and players. Models have different numbers of levels, so the names count from the best one down; where a model
// has fewer than five, those below its fastest one mean the fastest.
#pragma once
#include <algorithm>
#include <iterator>
#include <string>

constexpr const char* kQualities[] = {"fastest", "fast", "balanced", "high", "best"};
constexpr int kBest = static_cast<int>(std::size(kQualities)) - 1;

inline int level_of(const std::string& quality, int levels) {  // -1: no such name
  const auto* const name = std::find(std::begin(kQualities), std::end(kQualities), quality);
  return name == std::end(kQualities) ? -1 : std::max(0, levels - 1 - kBest + static_cast<int>(name - kQualities));
}
inline const char* quality_of(int level, int levels) { return kQualities[std::max(0, kBest - (levels - 1 - level))]; }
