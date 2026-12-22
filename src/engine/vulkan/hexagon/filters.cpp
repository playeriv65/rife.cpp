#include "filters.h"

#include <functional>
#include <string>

#include "../weights.h"

namespace {

constexpr int T = 32;  // channels of a tile
using Value = std::function<float(int out, int tap, int in)>;

// A layer of n x k channels and `taps` taps; what lies outside is zero
void add(std::vector<uint16_t>& all, int n, int taps, int k, const Value& weight, const std::function<float(int)>& bias) {
  std::vector<float> v;
  const int outs = tiles(n, T), ins = tiles(k, T);
  v.reserve(static_cast<size_t>(outs) * taps * ins * T * T + static_cast<size_t>(outs) * T * 2);
  for (int o = 0; o < outs; ++o)
    for (int t = 0; t < taps; ++t)
      for (int i = 0; i < ins; ++i)
        for (int pair = 0; pair < T / 2; ++pair)
          for (int c = 0; c < T; ++c)
            for (int half = 0; half < 2; ++half) {
              const int out = o * T + c, in = i * T + 2 * pair + half;
              v.push_back(out < n && in < k ? weight(out, t, in) : 0);
            }
  for (int o = 0; o < outs * T; ++o) v.insert(v.end(), 2, o < n ? bias(o) : 0);
  const std::vector<uint16_t> h = halves(v);
  all.insert(all.end(), h.begin(), h.end());
}

float at(const Layer& l, int out, int tap, int in) { return half_to_float(l.at(out, tap, in)); }

// The filter element of a 3 x 3 convolution that gives output channel `out` of pixel `pixel` (0, 1) of a pair, for a tap on pairs: row 0-2, pair 0-1, whose
// channels are 16 of the left and 16 of the right pixel. `element`: of (out, row, column, in), 0 outside of the filter
using Element = std::function<float(int out, int row, int column, int in)>;
float of_pair(const Element& element, int out, int pixel, int tap, int in) {
  const int column = (tap % 2) * 2 + in / 16 - 1 - pixel + 1;  // the pairs hold the pixels x - 1 .. x + 2
  return column < 0 || column > 2 ? 0 : element(out, tap / 2, column, in % 16);
}

void encoder(std::vector<uint16_t>& all, const Model& m) {
  // Luma: a tile holds 32 neighbouring columns of a row, from 28 b - 1 on, as channels. The 7 output pairs 7 b + i with their 5 columns inside have a filter
  // each
  const Layer first(m, "encoder.0");
  add(
      all, 7 * T, 3, T,
      [&](int out, int tap, int in) {
        const int i = out / T, pixel = out % T / 16, column = in - 4 * i - 2 * pixel;
        return column < 0 || column > 2 ? 0 : at(first, out % 16, tap * 3 + column, 0);
      },
      [&](int out) { return first.bias(out % 16); });
  for (const char* name : {"encoder.1", "encoder.2"}) {
    const Layer l(m, name);
    const Element element = [&](int out, int row, int column, int in) { return at(l, out, row * 3 + column, in); };
    add(all, T, 6, T, [&](int out, int tap, int in) { return of_pair(element, out % 16, out / 16, tap, in); }, [&](int out) { return l.bias(out % 16); });
  }
  // The features of the 2 x 4 pixels of an output pair: [row][column][feature]
  const Layer l(m, "encoder.3");
  const int values = l.n / 4;
  const Element element = [&](int out, int row, int column, int in) {  // out: [parity][feature]
    const int parity = out / values, y = row - (parity >> 1), x = column - (parity & 1);
    return y < 0 || y > 1 || x < 0 || x > 1 ? 0 : at(l, out, y * 2 + x, in);
  };
  const auto channel = [&](int out) { return ((out / 16) * 2 + out / values % 2) * values + out % values; };
  add(
      all, T, 6, T, [&](int out, int tap, int in) { return of_pair(element, channel(out), out / (2 * values) % 2, tap, in); },
      [&](int out) { return l.bias(channel(out)); });
}

void convolution(std::vector<uint16_t>& all, const Layer& l) {
  add(all, l.n, l.taps, l.k, [&](int out, int tap, int in) { return at(l, out, tap, in); }, [&](int out) { return l.bias(out); });
}
void residuals(std::vector<uint16_t>& all, const Model& m, const std::string& block,
               size_t count) {  // the input is added by the filter: 1 more on the diagonal
  for (size_t j = 0; j < count; ++j) {
    const Layer l(m, block + "res." + std::to_string(j));
    add(
        all, l.n, l.taps, l.k, [&](int out, int tap, int in) { return at(l, out, tap, in) + (tap == 4 && out == in ? 1.f : 0.f); },
        [&](int out) { return l.bias(out); });
  }
}

void coarse_block(std::vector<uint16_t>& all, const Model& m, int k) {
  const std::string block = "block." + std::to_string(k) + ".";
  convolution(all, Layer(m, block + "entry.0"));
  convolution(all, Layer(m, block + "entry.1"));
  residuals(all, m, block, m.blocks[k].dilations.size());
  // One layer per parity. A tile is a row of two neighbouring pixels with 16 values each
  const Layer l(m, block + "last", 13);
  const Rows r = level_rows();
  const int n = static_cast<int>(r.size()) / 4;
  for (int parity = 0; parity < 4; ++parity)
    add(
        all, n, l.taps, l.k, [&](int out, int tap, int in) { return at(l, r[parity * n + out], tap, in); },
        [&](int out) { return l.bias(r[parity * n + out]); });
}

void full_resolution_block(std::vector<uint16_t>& all, const Model& m, int k) {
  const std::string block = "block." + std::to_string(k) + ".";
  const Layer entry(m, block + "entry.1");  // stride 2: the pairs (2 x - 1, 2 x) and (2 x + 1, 2 x + 2)
  add(
      all, entry.n, 6, T,
      [&](int out, int tap, int in) {
        const int column = tap % 2 * 2 + in / 16;
        return column > 2 ? 0 : at(entry, out, tap / 2 * 3 + column, in % 16);
      },
      [&](int out) { return entry.bias(out); });
  residuals(all, m, block, m.blocks[k].dilations.size());
  // The 4 x 4 pixels of a cell: value v (flow 0-3, mask 4) of pixel (y, x) from 3 x 3 taps
  constexpr int kValues = 5;
  const Layer l(m, block + "last", kValues);
  const auto row = [&](int y, int x, int v) { return (((y >> 1) * 2 + (x >> 1)) * 4 + (y & 1) * 2 + (x & 1)) * kValues + v; };
  const auto element = [&](int y, int x, int v, int tap, int in) {
    const int ty = tap / 3 - (y >> 1), tx = tap % 3 - (x >> 1);
    return ty < 0 || ty > 1 || tx < 0 || tx > 1 ? 0 : at(l, row(y, x, v), ty * 2 + tx, in);
  };
  for (int half = 0; half < 2; ++half)  // two tiles with the flow of two rows each, from two rows of taps
    add(
        all, T, 6, l.k, [&](int out, int tap, int in) { return element(2 * half + out / 16, out / 4 % 4, out % 4, half * 3 + tap, in); },
        [&](int out) { return l.bias(row(2 * half + out / 16, out / 4 % 4, out % 4)); });
  add(
      all, 16, 9, l.k, [&](int out, int tap, int in) { return element(out / 4, out % 4, 4, tap, in); },
      [&](int out) { return l.bias(row(out / 4, out % 4, 4)); });
}

}  // namespace

std::vector<uint16_t> hexagon_filters(const Model& model) {
  std::vector<uint16_t> all;
  encoder(all, model);
  for (int k = 0; k < static_cast<int>(model.blocks.size()); ++k) {
    if (model.blocks[k].scale == 1)
      full_resolution_block(all, model, k);
    else
      coarse_block(all, model, k);
  }
  return all;
}
