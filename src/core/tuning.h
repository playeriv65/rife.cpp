// What times say about ways to compute the same: which one is faster beyond the noise.
#pragma once
#include <algorithm>
#include <cmath>
#include <vector>

#include "times.h"

// Whether times of the same work belong to a GPU that does nothing else and keeps its clock
inline bool steady(const std::vector<double>& ms) {
  constexpr double kNear = 0.05, kMost = 0.2;  // of the middle one; share of those that are farther from it
  const double middle = at_share(ms, 0.5);
  const auto off = std::count_if(ms.begin(), ms.end(), [&](double t) { return std::abs(t - middle) > kNear * middle; });
  return !ms.empty() && static_cast<double>(off) <= kMost * static_cast<double>(ms.size());
}

// Whether something is faster, from its times as shares of those of the other one, each pair taken at the same moment
inline bool faster(const std::vector<double>& shares, double margin) {
  constexpr double kMostly = 0.75;
  const auto wins = std::count_if(shares.begin(), shares.end(), [](double s) { return s < 1; });
  return !shares.empty() && at_share(shares, 0.5) < 1 - margin && static_cast<double>(wins) >= kMostly * static_cast<double>(shares.size());
}

// rounds[i][w]: the time of way w in round i. The way to take instead of way 0, or 0. The first half of the rounds picks it and the second half has to confirm
// it: of many equal ways one always looks fast
inline size_t fastest_way(const std::vector<std::vector<double>>& rounds) {
  constexpr double kMargin = 0.01;
  const size_t half = rounds.size() / 2;
  const auto shares = [&](size_t way, size_t from, size_t to) {
    std::vector<double> s;
    for (size_t i = from; i < to; ++i) s.push_back(rounds[i][way] / rounds[i][0]);
    return s;
  };
  size_t best = 0;
  double least = 1;
  for (size_t w = 1; half && w < rounds[0].size(); ++w)
    if (const double s = at_share(shares(w, 0, half), 0.5); s < least) least = s, best = w;
  return best && faster(shares(best, half, rounds.size()), kMargin) ? best : 0;
}
