// Cuts and repeated frames, measured on a small copy of the first plane.
//
// The copy has about 36 rows. Every 4 x 4 cells of one frame are searched in the other one, up to 4 cells away in every direction, and up to 8 (240 pixels at
// 1080p) if they are not found. `cut` is the difference that remains, relative to the difference between the cells and their mean: how well the other frame
// predicts them, compared to a plain patch. If much remains, the other direction is tried too, and the better one counts.
//
// Measured on 2026-12-23 on pictures of 180 rows, share of pairs with `cut` above 0.8 (in brackets: only the narrow search, limit 0.7, as before): 92% (98%) of
// 940 cuts in films, animation and web video; the rest are mostly shots that resemble each other. 0.7% (5.8%) of 7151 pairs with fast motion or a change of
// light and no cut (shaking cameras, sport, action films, drawings held on twos): 7 of them turned out to be cuts, 36 are flashes and fades, 8 (0.1%) are
// motion. A mixed frame at a missed cut shows for a sixtieth of a second, a held frame in fast motion is a stutter: hence the high limit. tools/check_cuts.py
// repeats the part with web video. Share with `brightest` below 1 (2026-12-22): 74 to 100% of drawings shown again, after x264 with crf 28 to 18, none of 1200
// pairs of new drawings, 1% of calm real motion.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

#include "compare.h"

namespace {

constexpr int kBlock = 4;
constexpr float kClear = 0.5;  // with less than this left the search ends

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
      spread += kBlock * kBlock;  // one step per cell is noise, and keeps an even picture from dividing by zero
      for (const int reach : {4, 8}) {
        if (best <= kClear * spread) break;  // the wide search takes four times as long
        for (int v = std::max(y - reach, 0); v <= std::min(y + reach, from.h - kBlock); ++v)
          for (int u = std::max(x - reach, 0); u <= std::min(x + reach, from.w - kBlock); ++u) {
            float d = 0;
            for (int i = 0; i < kBlock; ++i)
              for (int j = 0; j < kBlock; ++j) d += std::abs(to.at(y + i, x + j) - from.at(v + i, u + j));
            best = std::min(best, d);
          }
      }
      remains += best, plain += spread;
    }
  return plain > 0 ? remains / plain : 0;
}

}  // namespace

Cells cells_of(const rife_video& v, const rife_frame& f) {
  return v.bits == 8 ? shrink<uint8_t>(v, f) : v.bits == 32 ? shrink<float, float>(v, f) : shrink<uint16_t>(v, f);
}

rife_change compare(const Cells& a, const Cells& b) {
  rife_change c{std::min(unpredicted(a, b), 1.f), 0};
  if (c.cut > kClear) c.cut = std::min(c.cut, unpredicted(b, a));
  for (size_t i = 0; i < a.means.size(); ++i) c.brightest = std::max(c.brightest, std::abs(a.means[i] - b.means[i]));
  return c;
}

rife_change rife_compare(const rife_video* video, const rife_frame* a, const rife_frame* b) {
  rife_video given = *video;
  if (given.given_width) given.width = given.given_width, given.height = given.given_height;
  return compare(cells_of(given, *a), cells_of(given, *b));
}
