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
#include <numeric>
#include <vector>

#include "compare.h"

namespace {

constexpr int kBlock = 4;
constexpr float kClear = 0.5;  // with less than this left the search ends

template <class Sample, class Sum = uint32_t>
Cells shrink(const rife_video& v, const rife_frame& f) {
  const int size = Cells::size(v);
  Cells s(v);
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

// Of a frame that is larger than those that come back: what the pixels of cell `at` on one axis are made of, as scale.slang does it. every: of these pixels
struct Weighed {
  int first;
  std::vector<int16_t> weights;  // of the samples that are given, from the first one on
  float share;                   // 1 / their sum
};
std::vector<Weighed> weighed(int given, int size, int cell, int every) {
  constexpr double kOne = 256;
  const double step = static_cast<double>(given) / size;
  std::vector<Weighed> all;
  for (int at = 0; at < size / cell; ++at) {
    const auto from = [&](int pixel) { return static_cast<int>(std::floor((at * cell + pixel - 0.5) * step)); };
    const int first = std::max(from(0), 0), last = std::min(from(cell + 2), given - 1);
    std::vector<double> sum(last - first + 1);
    for (int pixel = 0; pixel < cell; pixel += every) {
      const double centre = (at * cell + pixel + 0.5) * step;
      for (int i = static_cast<int>(std::ceil(centre - step - 0.5)); i + 0.5 < centre + step; ++i) {
        const double d = std::min(std::abs(i + 0.5 - centre) / step, 1.0);
        sum[std::clamp(i, first, last) - first] += (2 * d - 3) * d * d + 1;
      }
    }
    Weighed& w = all.emplace_back(Weighed{first, {}, 0});
    for (const double x : sum) w.weights.push_back(static_cast<int16_t>(std::lround(kOne * x)));
    w.share = 1.f / static_cast<float>(std::accumulate(w.weights.begin(), w.weights.end(), 0));
  }
  return all;
}

// Factor: numbers with a sign, of which the processor multiplies and adds the most at a time. Samples of 16 bits do not fit into those
template <class Sample, class Factor = int16_t, class Sum = uint32_t>
Cells shrink_larger(const rife_video& v, const rife_frame& f) {
  const int size = Cells::size(v), samples = Samples(v).of_a_pixel, red = Samples(v).blue_first ? 2 : 0;
  const std::vector<Weighed> rows = weighed(v.given_height, v.height, size, size < 8 ? 1 : 2), columns = weighed(v.given_width, v.width, size, 1);
  const float unit = v.bits == 32 ? 255.f : 1.f / static_cast<float>(1 << (v.bits - 8));
  Cells s(v);
  s.means.assign(static_cast<size_t>(s.h) * s.w, 0);
  int next = 0;  // the first cell that needs the present row
  std::vector<float> means(s.w);
  for (int y = 0; y < v.given_height && next < s.h; ++y) {
    const Sample* const row = reinterpret_cast<const Sample*>(static_cast<const char*>(f.plane[0]) + y * f.stride[0]) + red;
    for (int x = 0; x < s.w; ++x) {
      const int16_t* const w = columns[x].weights.data();
      const int n = static_cast<int>(columns[x].weights.size()), first = columns[x].first;
      Sum sum = 0;
      if (samples == 1)
        for (int i = 0; i < n; ++i) sum += static_cast<Factor>(row[first + i]) * w[i];
      else
        for (int i = 0; i < n; ++i) sum += static_cast<Factor>(row[(first + i) * samples]) * w[i];
      means[x] = static_cast<float>(sum);
    }
    for (int c = next; c < s.h && rows[c].first <= y; ++c) {
      const int at = y - rows[c].first, last = static_cast<int>(rows[c].weights.size()) - 1;
      for (int x = 0; at <= last && x < s.w; ++x) s.means[static_cast<size_t>(c) * s.w + x] += static_cast<float>(rows[c].weights[at]) * means[x];
      if (at == last) next = c + 1;
    }
  }
  for (int y = 0; y < s.h; ++y)
    for (int x = 0; x < s.w; ++x) s.means[static_cast<size_t>(y) * s.w + x] *= unit * rows[y].share * columns[x].share;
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
  if (v.given_width)
    return v.bits == 8    ? shrink_larger<uint8_t>(v, f)
           : v.bits == 32 ? shrink_larger<float, float, float>(v, f)
           : v.bits == 16 ? shrink_larger<uint16_t, uint32_t>(v, f)
                          : shrink_larger<uint16_t>(v, f);
  return v.bits == 8 ? shrink<uint8_t>(v, f) : v.bits == 32 ? shrink<float, float>(v, f) : shrink<uint16_t>(v, f);
}

rife_change compare(const Cells& a, const Cells& b) {
  rife_change c{std::min(unpredicted(a, b), 1.f), 0};
  if (c.cut > kClear) c.cut = std::min(c.cut, unpredicted(b, a));
  for (size_t i = 0; i < a.means.size(); ++i) c.brightest = std::max(c.brightest, std::abs(a.means[i] - b.means[i]));
  return c;
}

rife_change rife_compare(const rife_video* video, const rife_frame* a, const rife_frame* b) { return compare(cells_of(*video, *a), cells_of(*video, *b)); }
