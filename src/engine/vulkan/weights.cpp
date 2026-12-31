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

// Calls put(element of the file's filter, output channel, input channel) for the elements of `w` in their order, and add(output channel) behind each row.
// inputs: the input channels in their new order, -1: zero
template <class Put, class Add>
void Layer::walk(const Tensor& weight, int values, const std::vector<int>& inputs, const Put& put, const Add& add) {
  const bool transposed = weight.shape[3] == 4;
  const int channels = weight.shape[transposed ? 1 : 0], own = weight.shape[transposed ? 0 : 1], parities = transposed ? 4 : 1,
            pixels = transposed && values ? 4 : 1;
  if (!transposed || !values) values = channels;
  k = static_cast<int>(inputs.size()), taps = transposed ? 4 : weight.shape[2] * weight.shape[3], n = parities * pixels * values;
  for (int parity = 0; parity < parities; ++parity)
    for (int j = 0; j < pixels; ++j)
      for (int v = 0; v < values; ++v) {
        const int c = v * pixels + j, py = parity >> 1, px = parity & 1;
        for (int t = 0; t < taps; ++t)
          for (const int i : inputs) {
            const size_t in = std::max(i, 0);
            // Transposed, [k, channels, 4, 4], stride 2, padding 1: output pixel (2 y + py, 2 x + px) reads the input pixels (y + py - 1 + ty, x + px - 1 + tx)
            // with the element (3 - 2 ty - py, 3 - 2 tx - px); the others are [n, k, 3, 3]
            put(transposed ? (in * channels + c) * 16 + (3 - 2 * (t >> 1) - py) * 4 + 3 - 2 * (t & 1) - px : (static_cast<size_t>(c) * own + in) * taps + t, c,
                i);
          }
        add(c);
      }
}

// The inputs of a block of a network that sees RGB as the kernels have them: as if it saw red instead of luma, and behind that green and blue of both pictures.
// The first block has no mask, whose place is empty
static std::vector<int> rgb_order(int inputs) {
  constexpr int kPictures = 6, kFirst = 15;  // colours of both; inputs of the first block
  std::vector<int> order = {0, 3};
  for (int i = kPictures; i < inputs; ++i) order.push_back(i);
  if (inputs == kFirst) order.push_back(-1);
  for (const int i : {1, 2, 4, 5}) order.push_back(i);
  return order;
}

Layer::Layer(const Model& m, const std::string& name, int values) {
  if (m.int8) {
    integers(m, name, values);
    return;
  }
  const Tensor& weight = m[name + ".weight"];
  const Tensor* const bias = m.has(name + ".bias") ? &m[name + ".bias"] : nullptr;
  const bool colours = m.rgb && name.size() > 7 && name.compare(name.size() - 7, 7, "entry.0") == 0;
  walk(
      weight, values, colours ? rgb_order(weight.shape[1]) : rows(0, weight.shape[weight.shape[3] == 4 ? 0 : 1]),
      [&](size_t i, int, int from) { w.push_back(from < 0 ? 0 : weight.value<uint16_t>(i)); },
      [&](int c) { b.push_back(bias ? half_to_float(bias->value<uint16_t>(c)) : 0); });
}

void Layer::integers(const Model& m, const std::string& name, int values) {
  const Tensor& weight = m["int8." + name + ".weight"];
  const std::string at = name.substr(0, name.rfind('.') + 1);  // block.K.
  const bool encoder = at == "encoder.", transposed = weight.shape[3] == 4,
             first = !encoder && name.size() > 7 && name.compare(name.size() - 7, 7, "entry.0") == 0,
             wide = !encoder && (transposed || first),  // filters of 16 bits
      head = first && m.blocks[std::stoi(name.substr(6))].scale == 1;
  const auto step = [&](const std::string& map) -> const Tensor& { return m["int8." + map + ".step"]; };
  const int channels = weight.shape[transposed ? 1 : 0], inputs = weight.shape[transposed ? 0 : 1];
  std::vector<float> in(inputs, 1), out(channels, 1);  // values of a code of the input map; what the output gets for a code
  std::vector<int> order(inputs);                      // of the input channels
  for (int i = 0; i < inputs; ++i) order[i] = i;
  if (encoder) {
    const char* maps[] = {"picture", "encoder.0", "encoder.1", "encoder.2"};
    const int i = name.back() - '0';
    std::memcpy(in.data(), step(maps[i]).data, in.size() * sizeof(float));
    if (!transposed) std::memcpy(out.data(), step(name).data, out.size() * sizeof(float));
  } else if (head) {  // head.slang computes with values and makes codes; of the features it reads codes / 127
    const Tensor& s = step(at.substr(0, at.size() - 6) + "input");
    for (int i = 0; i < inputs; ++i) in[i] = (i > 1 && i < 10) || (i > 11 && i < 20) ? 1.f / 127 : s.value<float>(i);
  } else if (first) {  // input8.slang: the features of both frames and of the previous block as codes; then luma, time, mask, flow as values
    const Tensor& s = step(at.substr(0, at.size() - 6) + "input");
    order.clear();
    for (int i = 2; i < 10; ++i) order.push_back(i);
    for (int i = 12; i < 20; ++i) order.push_back(inputs > 11 ? i : -1);
    for (const int i : {0, 1, 10, 11, 20, 21, 22, 23})
      order.push_back(i < inputs ? i : -1), in[std::min(i, inputs - 1)] = i < inputs ? s.value<float>(i) : in[inputs - 1];
  } else if (transposed) {
    const Tensor& s = step(at + "level");
    for (int c = 0; c < channels; ++c) out[c] = c / 4 < 5 ? s.value<float>(c / 4) : 1;  // flow and mask as values
  }
  const float unit = wide ? 1.f / 256 : 1.f;
  const auto code = [&](size_t i) { return static_cast<float>(wide ? weight.value<int16_t>(i) : weight.value<int8_t>(i)) * unit; };
  const Tensor& bias = m["int8." + name + ".bias"];
  const Tensor& factor = m["int8." + name + ".factor"];
  const Tensor& shift = m["int8." + name + ".shift"];
  // a layer that reads a map of 16 bits shifts its sums by 8 bits: such maps hold their codes in fp16 here, the shift is part of the scale
  const bool resconv = name.find(".res.") != std::string::npos;
  const bool shifted = wide || at.rfind("block.0.", 0) == 0 || at.rfind("block.1.", 0) == 0 || name == "block.2.entry.1" || name == "block.3.entry.1";
  const auto add = [&](int c) {
    const float f = std::ldexp(static_cast<float>(factor.value<int16_t>(c)), -shift.value<int8_t>(c)) * out[c], s = shifted ? f / 256 : f;
    scale.push_back(encoder ? 1 : s / unit);
    b.push_back(static_cast<float>(bias.value<int32_t>(c)) * s);
    residual.push_back(resconv ? static_cast<float>(m["int8." + name + ".residual"].value<int16_t>(c)) * s : 0);
  };
  const auto put = [&](size_t i, int c, int from) {  // element i of the filter
    const float f = std::ldexp(static_cast<float>(factor.value<int16_t>(c)), -shift.value<int8_t>(c)) * out[c];
    w.push_back(from < 0 ? 0 : float_to_half(code(i) / in[from] * (encoder || head ? f : 1)));
  };
  walk(weight, values, order, put, add);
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
Rows close_rows(const Rows& flow) {
  Rows r;
  for (int p = 0; p < 16; p += 4) {
    for (int i = 0; i < 16; ++i) r.push_back(flow[(p + i / 4) * 8 + i % 4]);
    for (int j = 0; j < 8; ++j) r.push_back(j < 4 ? flow[(p + j) * 8 + 4] : -1);
  }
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

std::vector<uint16_t> shared_filter(const Layer& l, const Rows& r, int eights, const std::array<int, 128>& places) {
  const int whole = eights / 4 * l.taps, left = eights % 4, units = l.taps * left, rounds = whole + tiles(units, 4);
  std::vector<uint16_t> f;
  for (size_t j = 0; j < r.size(); j += 8)
    for (int round = 0; round < rounds; ++round)
      for (int lane = 0; lane < 32; ++lane)
        for (int i = 0; i < 8; ++i) {
          const int place = places[lane * 4 + i % 4], input = place / 8, part = input % 8 / 2,
                    unit = 4 * (round - whole) + part;  // unit: 8 channels of a tap among those left over
          const int tap = round < whole ? round % l.taps : unit / left, eight = round < whole ? round / l.taps * 4 + part : eights / 4 * 4 + unit % left;
          f.push_back(round < whole || unit < units ? l.at(r[j + place % 8], tap, eight * 8 + i / 4 * 4 + input / 8 * 2 + input % 2) : 0);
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

std::vector<uint16_t> plain_filter(const Layer& l, const Rows& r, int CO, bool half_products) {
  std::vector<uint16_t> f;
  for (size_t n = 0; n < r.size(); n += CO)
    for (int t = 0; t < l.taps; ++t)
      for (int i = 0; i < tiles(l.k, 8) * 8; i += 4)
        for (int j = 0; j < CO; j += 4)
          for (int k = 0; k < 4; ++k)
            for (int o = 0; o < 4; ++o) f.push_back(n + j + o < r.size() ? l.at(r[n + j + o], t, i + k) : 0);
  // On GPUs that flush small half products to zero, keep two more powers of two. plain.slang undoes it before the bias.
  if (half_products)
    for (uint16_t& x : f) x = float_to_half(4 * half_to_float(x));
  return f;
}

std::vector<uint16_t> encoder_filters(const Layer& conv1, const Layer& conv2, const Layer& conv3) {
  std::vector<uint16_t> f;
  for (const Layer* const l : {&conv1, &conv2, &conv3})
    for (int t = 0; t < 9; ++t)
      for (int n = 0; n < 16; ++n)
        for (int k = 0; k < 16; ++k) f.push_back(l->at3x3(n, t, k));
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
        for (int k = 0; k < (l.k == 3 ? 4 : std::min(l.k, 4)); ++k)  // three are the colours of a picture, and zeros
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
