#include "weights.h"

#include <algorithm>
#include <cmath>
#include <cstring>

namespace {

uint16_t float_to_half(float v) {
  uint32_t u = 0;
  std::memcpy(&u, &v, 4);
  const uint32_t s = u >> 16 & 0x8000u, a = u & 0x7fffffffu;
  if (a >= 0x7f800000u) return static_cast<uint16_t>(s | (a > 0x7f800000u ? 0x7e00u : 0x7c00u));
  if (a >= 0x477ff000u) return static_cast<uint16_t>(s | 0x7c00u);
  if (a < 0x38800000u) return static_cast<uint16_t>(s | static_cast<uint32_t>(std::lrint(std::fabs(v) * 0x1p24f)));
  const uint32_t m = a - 0x38000000u, h = m >> 13, rest = m & 0x1fffu;
  return static_cast<uint16_t>(s | (h + (rest > 0x1000u || (rest == 0x1000u && (h & 1)))));
}

}  // namespace

float half_to_float(uint16_t h) {
  const uint32_t sign = static_cast<uint32_t>(h & 0x8000) << 16, rest = h & 0x7fff;
  float v = 0;
  if (rest >= 0x7c00) return rest > 0x7c00 ? NAN : sign ? -INFINITY : INFINITY;
  if (rest < 0x400) return (sign ? -1.f : 1.f) * static_cast<float>(rest) * 0x1p-24f;
  const uint32_t u = sign | ((rest << 13) + 0x38000000);
  std::memcpy(&v, &u, 4);
  return v;
}

Layer::Layer(const Model& m, const std::string& name, int values) {
  const Tensor &weight = m[name + ".weight"], &bias = m[name + ".bias"];
  const auto add_bias = [&](int channel) { b.push_back(half_to_float(bias.data[channel])); };
  if (weight.shape[3] == 3) {  // [n, k, 3, 3]
    n = weight.shape[0], k = weight.shape[1], taps = 9;
    for (int o = 0; o < n; ++o) {
      for (int t = 0; t < taps; ++t)
        for (int i = 0; i < k; ++i) w.push_back(weight.data[(static_cast<size_t>(o) * k + i) * 9 + t]);
      add_bias(o);
    }
    return;
  }
  // Transposed, [k, channels, 4, 4], stride 2, padding 1: output pixel (2 y + py, 2 x + px) reads the input pixels (y + py - 1 + ty, x + px - 1 + tx) with
  // the element (3 - 2 ty - py, 3 - 2 tx - px)
  const int channels = weight.shape[1], pixels = values ? 4 : 1;
  if (!values) values = channels;
  k = weight.shape[0], taps = 4, n = 4 * pixels * values;
  for (int parity = 0; parity < 4; ++parity)
    for (int j = 0; j < pixels; ++j)
      for (int v = 0; v < values; ++v) {
        const int channel = v * pixels + j, py = parity >> 1, px = parity & 1;
        for (int t = 0; t < taps; ++t)
          for (int i = 0; i < k; ++i)
            w.push_back(weight.data[(static_cast<size_t>(i) * channels + channel) * 16 + (3 - 2 * (t >> 1) - py) * 4 + 3 - 2 * (t & 1) - px]);
        add_bias(channel);
      }
}

Rows rows(int first, int n) {
  Rows r;
  for (int i = 0; i < n; ++i) r.push_back(first + i);
  return r;
}
Rows level_rows() {
  Rows r;
  for (int p = 0; p < 16; ++p)
    for (int v = 0; v < 16; ++v) r.push_back(v < 5 ? p * 13 + v : v < 8 ? -1 : p * 13 + v - 3);
  return r;
}
Rows flow_rows(int values) {
  Rows r;
  for (int p = 0; p < 16; ++p)
    for (int v = 0; v < 8; ++v) r.push_back(v < 5 ? p * values + v : -1);
  return r;
}
Rows frame_rows(int parity) {
  Rows r;
  for (int j = 0; j < 4; ++j)
    for (int v = 0; v < 4; ++v) r.push_back((parity * 4 + j) * 5 + v);
  for (int j = 0; j < 4; ++j) r.push_back((parity * 4 + j) * 5 + 4);
  return r;
}

std::vector<uint16_t> fragments(const Layer& l, const Rows& r, int N) {
  const int count = static_cast<int>(r.size()), nt = tiles(count, N), chunks = tiles(l.k, 16);
  std::vector<uint16_t> f;
  f.reserve(static_cast<size_t>(nt) * l.taps * chunks * N * 16);
  for (int j = 0; j < nt; ++j)
    for (int t = 0; t < l.taps; ++t)
      for (int c = 0; c < chunks; ++c)
        for (int n = j * N; n < (j + 1) * N; ++n)
          for (int k = 0; k < 16; ++k) f.push_back(n < count ? l.at(r[n], t, c * 16 + k) : 0);
  return f;
}

std::vector<uint16_t> plain_filter(const Layer& l, const Rows& r, int CO) {
  std::vector<uint16_t> f;
  for (size_t n = 0; n < r.size(); n += CO)
    for (int t = 0; t < l.taps; ++t)
      for (int i = 0; i < tiles(l.k, 16) * 16; i += 4)
        for (int j = 0; j < CO; j += 4)
          for (int k = 0; k < 4; ++k)
            for (int o = 0; o < 4; ++o) f.push_back(n + j + o < r.size() ? l.at(r[n + j + o], t, i + k) : 0);
  return f;
}

std::vector<uint16_t> encoder_filters(const Layer& conv1, const Layer& conv2, const Layer& conv3) {
  std::vector<uint16_t> f = fragments(conv1, rows(0, 16), 16);
  const std::vector<uint16_t> g = fragments(conv2, rows(0, 16), 16);
  f.insert(f.end(), g.begin(), g.end());
  for (int t = 0; t < 9; ++t)
    for (int n = 0; n < 16; ++n) {
      const int parity = n >> 2, y = t / 3 - (parity >> 1), x = t % 3 - (parity & 1);
      for (int k = 0; k < 16; ++k) f.push_back(y >= 0 && y < 2 && x >= 0 && x < 2 ? conv3.at(n, y * 2 + x, k) : 0);
    }
  return f;
}

std::vector<float> biases(const Layer& l, const Rows& r, int N) {
  std::vector<float> b(static_cast<size_t>(tiles(static_cast<int>(r.size()), N)) * N, 0);
  for (size_t i = 0; i < r.size(); ++i) b[i] = l.bias(r[i]);
  return b;
}

void uniform_filter(std::vector<float>& f, const Layer& l, const Rows& r) {
  for (int t = 0; t < l.taps; ++t)
    for (int i = 0; i < l.k; i += 4)
      for (size_t j = 0; j < r.size(); j += 4)
        for (int k = 0; k < std::min(l.k, 4); ++k)
          for (int n = 0; n < 4; ++n) f.push_back(half_to_float(l.at(r[j + n], t, i + k)));
}

std::vector<float> uniform(const Layer& l, const Rows& r) {
  std::vector<float> f;
  uniform_filter(f, l, r);
  for (const int i : r) f.push_back(l.bias(i));
  return f;
}

std::vector<float> uniform_transposed(const Layer& l) {
  std::vector<float> f;
  for (int p = 0; p < 4; ++p) uniform_filter(f, l, rows(4 * p, 4));
  for (int i = 0; i < 4; ++i) f.push_back(l.bias(i));
  return f;
}

std::vector<uint16_t> halves(const std::vector<float>& v) {
  std::vector<uint16_t> h;
  h.reserve(v.size());
  for (const float x : v) h.push_back(float_to_half(x));
  return h;
}
