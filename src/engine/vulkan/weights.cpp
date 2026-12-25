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
  const Tensor& weight = m[name + ".weight"];
  if (m.int8) {
    integers(m, name, values);
    return;
  }
  const uint16_t* const bias = m.has(name + ".bias") ? m[name + ".bias"].data : nullptr;
  const auto add_bias = [&](int channel) { b.push_back(bias ? half_to_float(bias[channel]) : 0); };
  if (weight.shape[3] != 4) {  // [n, k, 3, 3]
    n = weight.shape[0], k = weight.shape[1], taps = weight.shape[2] * weight.shape[3];
    for (int o = 0; o < n; ++o) {
      for (int t = 0; t < taps; ++t)
        for (int i = 0; i < k; ++i) w.push_back(weight.data[(static_cast<size_t>(o) * k + i) * taps + t]);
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

void Layer::integers(const Model& m, const std::string& name, int values) {
  const Tensor& weight = m["int8." + name + ".weight"];
  const std::string at = name.substr(0, name.rfind('.') + 1);  // block.K.
  const bool encoder = at == "encoder.", transposed = weight.shape[3] == 4,
             first = !encoder && name.size() > 7 && name.compare(name.size() - 7, 7, "entry.0") == 0,
             wide = !encoder && (transposed || first),  // filters of 16 bits
      head = first && m.blocks[std::stoi(name.substr(6))].scale == 1;
  const auto step = [&](const std::string& map) { return m["int8." + map + ".step"].as<float>(); };
  const int channels = weight.shape[transposed ? 1 : 0], inputs = weight.shape[transposed ? 0 : 1];
  std::vector<float> in(inputs, 1), out(channels, 1);  // values of a code of the input map; what the output gets for a code
  std::vector<int> order(inputs);                      // of the input channels
  for (int i = 0; i < inputs; ++i) order[i] = i;
  if (encoder) {
    const char* maps[] = {"picture", "encoder.0", "encoder.1", "encoder.2"};
    const int i = name.back() - '0';
    std::copy_n(step(maps[i]), inputs, in.begin());
    if (!transposed) std::copy_n(step(name), channels, out.begin());
  } else if (head) {  // head.slang computes with values and makes codes; of the features it reads codes / 127
    const float* s = step(at.substr(0, at.size() - 6) + "input");
    for (int i = 0; i < inputs; ++i) in[i] = (i > 1 && i < 10) || (i > 11 && i < 20) ? 1.f / 127 : s[i];
  } else if (first) {  // input8.slang: the features of both frames and of the previous block as codes; then luma, time, mask, flow as values
    const float* s = step(at.substr(0, at.size() - 6) + "input");
    order.clear();
    for (int i = 2; i < 10; ++i) order.push_back(i);
    for (int i = 12; i < 20; ++i) order.push_back(inputs > 11 ? i : -1);
    for (const int i : {0, 1, 10, 11, 20, 21, 22, 23}) order.push_back(i < inputs ? i : -1), in[std::min(i, inputs - 1)] = i < inputs ? s[i] : in[inputs - 1];
  } else if (transposed) {
    const float* s = step(at + "level");
    for (int c = 0; c < channels; ++c) out[c] = c / 4 < 5 ? s[c / 4] : 1;  // flow and mask as values
  }
  const float unit = wide ? 1.f / 256 : 1.f;
  const auto code = [&](size_t i) { return static_cast<float>(wide ? weight.as<int16_t>()[i] : weight.as<int8_t>()[i]) * unit; };
  const auto* bias = m["int8." + name + ".bias"].as<int32_t>();
  const auto* factor = m["int8." + name + ".factor"].as<int16_t>();
  const auto* shift = m["int8." + name + ".shift"].as<int8_t>();
  // a layer that reads a map of 16 bits shifts its sums by 8 bits: such maps hold their codes in fp16 here, the shift is part of the scale
  const bool resconv = name.find(".res.") != std::string::npos;
  const bool shifted = wide || at.rfind("block.0.", 0) == 0 || at.rfind("block.1.", 0) == 0 || name == "block.2.entry.1" || name == "block.3.entry.1";
  const auto add = [&](int c) {
    const float f = std::ldexp(static_cast<float>(factor[c]), -shift[c]) * out[c], s = shifted ? f / 256 : f;
    scale.push_back(encoder ? 1 : s / unit);
    b.push_back(static_cast<float>(bias[c]) * s);
    residual.push_back(resconv ? static_cast<float>(m["int8." + name + ".residual"].as<int16_t>()[c]) * s : 0);
  };
  k = static_cast<int>(order.size());
  const auto put = [&](size_t i, int c, int from) {  // element i of the filter
    const float f = std::ldexp(static_cast<float>(factor[c]), -shift[c]) * out[c];
    w.push_back(from < 0 ? 0 : float_to_half(code(i) / in[from] * (encoder || head ? f : 1)));
  };
  if (!transposed) {
    n = channels, taps = 9;
    for (int o = 0; o < n; ++o) {
      for (int t = 0; t < taps; ++t)
        for (const int i : order) put((static_cast<size_t>(o) * inputs + std::max(i, 0)) * 9 + t, o, i);
      add(o);
    }
    return;
  }
  const int pixels = values ? 4 : 1;
  if (!values) values = channels;
  taps = 4, n = 4 * pixels * values;
  for (int parity = 0; parity < 4; ++parity)
    for (int j = 0; j < pixels; ++j)
      for (int v = 0; v < values; ++v) {
        const int c = v * pixels + j, py = parity >> 1, px = parity & 1;
        for (int t = 0; t < taps; ++t)
          for (int i = 0; i < k; ++i) put((static_cast<size_t>(i) * channels + c) * 16 + (3 - 2 * (t >> 1) - py) * 4 + 3 - 2 * (t & 1) - px, c, i);
        add(c);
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

Rows cell_rows() { return {0, 1, 2, 3, 4, -1, -1, -1}; }

std::vector<uint16_t> fragments(const Layer& l, const Rows& r, int N, std::vector<int> steps, bool rows) {
  if (steps.empty()) steps.assign(tiles(l.k, 16), 16);
  const int count = static_cast<int>(r.size());
  std::vector<uint16_t> f;
  for (int j = 0; j < tiles(count, N); ++j)
    for (const int size : {16, 8})
      for (int t = 0; t < l.taps; ++t) {
        int first = 0;
        for (const int K : steps) {
          for (int i = 0; i < N * K && K == size; ++i) {
            const int n = j * N + (rows ? i % N : i / K), k = rows ? i / N : i % K;
            f.push_back(n < count ? l.at(r[n], t, first + k) : 0);
          }
          first += K;
        }
      }
  return f;
}

std::vector<int8_t> fragments8(const Layer& l, const Rows& r, int N) {
  std::vector<int8_t> f;
  for (const uint16_t w : fragments(l, r, N)) f.push_back(static_cast<int8_t>(std::lrint(half_to_float(w))));
  return f;
}

std::vector<float> scales(const Layer& l, const Rows& r, int N) {
  std::vector<float> v(static_cast<size_t>(tiles(static_cast<int>(r.size()), N)) * N * 4, 0);
  for (size_t i = 0; i < r.size(); ++i)
    if (r[i] >= 0) v[4 * i] = l.scale[r[i]], v[4 * i + 1] = l.b[r[i]], v[4 * i + 2] = l.residual[r[i]];
  return v;
}

std::vector<uint16_t> plain_filter(const Layer& l, const Rows& r, int CO) {
  std::vector<uint16_t> f;
  for (size_t n = 0; n < r.size(); n += CO)
    for (int t = 0; t < l.taps; ++t)
      for (int i = 0; i < tiles(l.k, 8) * 8; i += 4)
        for (int j = 0; j < CO; j += 4)
          for (int k = 0; k < 4; ++k)
            for (int o = 0; o < 4; ++o) f.push_back(n + j + o < r.size() ? l.at(r[n + j + o], t, i + k) : 0);
  return f;
}

std::vector<uint16_t> encoder_filters(const Layer& conv1, const Layer& conv2, const Layer& conv3) {
  std::vector<uint16_t> f = fragments(conv1, rows(0, 16), 16);
  const std::vector<uint16_t> g = fragments(conv2, rows(0, 16), 16);
  f.insert(f.end(), g.begin(), g.end());
  if (conv3.taps == 9) {
    const std::vector<uint16_t> h = fragments(conv3, rows(0, 4), 16);
    f.insert(f.end(), h.begin(), h.end());
    return f;
  }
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
