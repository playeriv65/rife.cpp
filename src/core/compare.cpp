// Cuts and repeated frames, measured on a small copy of the first plane.
//
// The copy has about 36 rows. Every 4 x 4 cells of one frame are searched in the other one, up to 4 cells away in every direction (120 pixels at 1080p). `cut`
// is the difference that remains, relative to the difference between the cells and their mean: how well the other frame predicts them, compared to a plain
// patch. The two directions are tried and the better one counts.
//
// Measured on 2026-12-22 (tools/check_cuts.py), share of frame pairs with `cut` above 0.7: 94% of 209 cuts in web video (ClipShots, AutoShot; the rest are cuts
// within one scene, where the background stays), 0 of 2163 calm pairs (Pexels), 1.0% of 1080 pairs with strong motion (DAVIS), 0.4% of 1200 pairs of animation
// (ATD-12K). Share with `brightest` below 1: 74 to 100% of drawings shown again, after x264 with crf 28 to 18, none of 1200 pairs of new drawings, 1% of calm
// real motion.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

#include "compare.h"

namespace {

constexpr int kBlock = 4, kReach = 4;

template <class Sample, class Sum = uint32_t>
Cells shrink(const rife_video& v, const rife_frame& f) {
  const int size = Cells::size(v);
  Cells s{v.height / size, v.width / size, {}};
  s.means.reserve(static_cast<size_t>(s.h) * s.w);
  const int step = size < 8 ? 1 : 2;  // every second row is enough of a large cell
  const int counted = (size + step - 1) / step * size;
  const float unit = (v.bits == 32 ? 255.f : 1.f / static_cast<float>(1 << (v.bits - 8))) / static_cast<float>(counted);
  std::vector<Sum> sums(s.w);
  const int samples = Samples(v).of_a_pixel, red = Samples(v).blue_first ? 2 : 0;  // of three planes the first one is looked at
  for (int y = 0; y < s.h; ++y) {
    std::fill(sums.begin(), sums.end(), 0);
    for (int i = 0; i < size; i += step) {
      const Sample* row = reinterpret_cast<const Sample*>(static_cast<const char*>(f.plane[0]) + (y * size + i) * f.stride[0]);
      for (int x = 0; x < s.w; ++x) {
        Sum sum = 0;
        for (int j = 0; j < size; ++j) sum += row[(x * size + j) * samples + red];
        sums[x] += sum;
      }
    }
    for (const Sum sum : sums) s.means.push_back(static_cast<float>(sum) * unit);
  }
  return s;
}

// How badly `from` predicts `to`
float unpredicted(const Cells& from, const Cells& to) {
  float remains = 0, plain = 0;
  for (int y = 0; y + kBlock <= to.h; y += kBlock)
    for (int x = 0; x + kBlock <= to.w; x += kBlock) {
      float mean = 0, spread = 0, best = INFINITY;
      for (int i = 0; i < kBlock * kBlock; ++i) mean += to.at(y + i / kBlock, x + i % kBlock) / (kBlock * kBlock);
      for (int i = 0; i < kBlock * kBlock; ++i) spread += std::abs(to.at(y + i / kBlock, x + i % kBlock) - mean);
      for (int v = std::max(y - kReach, 0); v <= std::min(y + kReach, from.h - kBlock); ++v)
        for (int u = std::max(x - kReach, 0); u <= std::min(x + kReach, from.w - kBlock); ++u) {
          float d = 0;
          for (int i = 0; i < kBlock; ++i)
            for (int j = 0; j < kBlock; ++j) d += std::abs(to.at(y + i, x + j) - from.at(v + i, u + j));
          best = std::min(best, d);
        }
      remains += best, plain += spread + kBlock * kBlock;  // one step per cell is noise, and keeps an even picture from dividing by zero
    }
  return plain > 0 ? remains / plain : 0;
}

}  // namespace

rife_change compare(const Cells& a, const Cells& b) {
  rife_change c{std::min({unpredicted(a, b), unpredicted(b, a), 1.f}), 0};
  for (size_t i = 0; i < a.means.size(); ++i) c.brightest = std::max(c.brightest, std::abs(a.means[i] - b.means[i]));
  return c;
}

rife_change rife_compare(const rife_video* video, const rife_frame* a, const rife_frame* b) {
  rife_video given = *video;
  if (given.given_width) given.width = given.given_width, given.height = given.given_height;
  const auto shrunk = given.bits == 8 ? shrink<uint8_t> : given.bits == 32 ? shrink<float, float> : shrink<uint16_t>;
  return compare(shrunk(given, *a), shrunk(given, *b));
}
