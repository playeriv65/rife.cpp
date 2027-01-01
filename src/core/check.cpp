#include "check.h"

#include <algorithm>
#include <cmath>
#include <cstdio>

namespace {

constexpr size_t kStep = 37;  // every so many samples of the picture is in the model file, four in a number

// Integers only, so that tools/check.py makes the same frames
int corner(int x, int y, uint32_t seed) {
  uint32_t h = static_cast<uint32_t>(x) * 374761393u + static_cast<uint32_t>(y) * 668265263u + seed * 2246822519u;
  h = (h ^ h >> 13) * 1274126177u;
  return static_cast<int>(h >> 24);
}
int noise(int x, int y, int cell, uint32_t seed) {  // random values at the corners of cells, between them bilinear; 0 to 255
  x += 1 << 14, y += 1 << 14;
  const int i = x / cell, j = y / cell, u = x % cell, v = y % cell;
  const int upper = corner(i, j, seed) * (cell - u) + corner(i + 1, j, seed) * u, lower = corner(i, j + 1, seed) * (cell - u) + corner(i + 1, j + 1, seed) * u;
  return (upper * (cell - v) + lower * v) / (cell * cell);
}

}  // namespace

std::vector<uint8_t> Check::frame(int n) {
  std::vector<uint8_t> out;
  out.reserve(static_cast<size_t>(kWidth) * kHeight * 3 / 2);
  for (int plane = 0; plane < 3; ++plane) {
    const int s = plane ? 2 : 1;
    const auto seed = static_cast<uint32_t>(10 * plane);
    for (int y = 0; y < kHeight; y += s)
      for (int x = 0; x < kWidth; x += s) {
        const bool front = std::abs(x - 320 + 14 * n) < 120 && std::abs(y - 180 - 6 * n) < 80;
        const int p = front ? x + 14 * n : x - 9 * n, q = front ? y - 6 * n : y + 5 * n;
        const uint32_t which = seed + (front ? 3 : 0);
        const int v = (2 * noise(p, q, 48, which) + noise(p, q, 11, which + 1) + noise(p, q, 4, which + 2)) / 4;
        out.push_back(static_cast<uint8_t>(plane ? 64 + v / 2 : 16 + v * 219 / 255));
      }
  }
  return out;
}

double Check::psnr(const std::vector<uint8_t>& picture, const std::vector<int>& expected, size_t offset) {
  double sum = 0;
  size_t n = 0;
  for (size_t i = 0; i < picture.size(); i += kStep, ++n) {
    const int d = picture[i] - (static_cast<uint32_t>(expected.at(offset + n / 4)) >> 8 * (n % 4) & 255);
    sum += static_cast<double>(d) * d;
  }
  return std::min(99.0, 20 * std::log10(255.0) - 10 * std::log10(std::max(sum / static_cast<double>(n), 1e-9)));
}

std::vector<Check::Stage> Check::stages(int blocks, bool rgb) {
  std::vector<Stage> all = {{"picture", rgb ? 4 : 1}, {"features", 4}};
  for (int k = 0; k < blocks; ++k) all.push_back({"block." + std::to_string(k), 5});  // what it adds to the flow, and its mask
  all.push_back({"correction", 2});
  return all;
}

std::pair<int, int> Check::place(int i, int rows, int columns) {  // spread over the map by the golden ratio
  const uint64_t part = static_cast<uint32_t>(i) * 2654435769u;
  const int at = static_cast<int>(part * static_cast<uint64_t>(rows) * static_cast<uint64_t>(columns) >> 32);
  return {at / columns, at % columns};
}

std::string Check::compare(int blocks, bool rgb, const std::vector<float>& made, const std::vector<float>& expected, size_t* first_wrong) {
  constexpr double kWrong = 25;  // dB; with right kernels every stage has more
  std::string first, all;
  size_t at = 0, count = 0;
  const auto names = stages(blocks, rgb);
  if (first_wrong) *first_wrong = names.size();
  for (const Stage& s : names) count += static_cast<size_t>(s.channels) * kPlaces;
  if (made.size() != count || expected.size() != count) return "";
  for (size_t i = 0; i < names.size(); ++i) {
    const Stage& s = names[i];
    double values = 0, errors = 0;
    for (const size_t end = at + static_cast<size_t>(s.channels) * kPlaces; at < end; ++at) {
      const double right = expected[at], d = made[at] - right;
      values += right * right, errors += d * d;
    }
    if (values == 0) continue;  // nothing was computed
    double db = 10 * std::log10(std::max(values, 1e-12) / std::max(errors, 1e-12));
    db = std::isnan(db) ? -99 : std::clamp(db, -99.0, 99.0);
    if (first.empty() && db < kWrong) {
      first = s.name;
      if (first_wrong) *first_wrong = i;
    }
    char number[16];
    std::snprintf(number, sizeof(number), " %.1f", db);
    all += (all.empty() ? "" : ", ") + s.name + number;
  }
  return "wrong from " + (first.empty() ? "output" : first) + " on: " + all;
}
