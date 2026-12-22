// How long things take: with the mean also the slow ones, which a viewer notices.
#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <numeric>
#include <vector>

// The value that a share of all values does not exceed: 0.9 what nine of ten keep to, 1 the largest. 0 without values
inline double at_share(std::vector<double> values, double share) {
  if (values.empty()) return 0;
  const auto n = static_cast<std::ptrdiff_t>(std::ceil(share * static_cast<double>(values.size())));
  const auto it = values.begin() + std::max<std::ptrdiff_t>(n, 1) - 1;
  std::nth_element(values.begin(), it, values.end());
  return *it;
}

// Milliseconds per frame, and which of them were too late
struct Times {
  std::vector<double> ms;
  int64_t late = 0;

  void add(double milliseconds, double limit) {
    ms.push_back(milliseconds);
    late += milliseconds > limit;
  }
  double mean() const { return ms.empty() ? 0 : std::accumulate(ms.begin(), ms.end(), 0.) / static_cast<double>(ms.size()); }
  double late_share() const { return ms.empty() ? 0 : static_cast<double>(late) / static_cast<double>(ms.size()); }
};
