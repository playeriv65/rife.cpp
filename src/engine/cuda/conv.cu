// Convolution of a map with the tensor cores (matrix.h). A wave computes 16 pixels times NT tiles of 8 output channels, 4 steps at a time, a step being one tap and
// 8 input channels. MODE:
//   LRELU  3x3 with stride 2, bias, leaky ReLU
//   RES    3x3, the same plus the input pixel (ResConv; its beta is folded into the filter)
//   LAST   transposed 4x4 with stride 2 and PixelShuffle: 4 x 4 level pixels per cell, 16 values each: flow 0-3, mask 4, features 8-15
//   FLOW   the same with only flow and mask, 8 values per level pixel
//   CELL   3x3 to one level pixel: flow 0-3, mask 4
//   CLOSE  FLOW without unused values: 24 for four level pixels (close_rows in ../vulkan/weights.h), only through group memory
// A small map has fewer tiles than the GPU has room for waves, and most of the time a wave waits for memory: WAVES of a group share the steps of a tile, each takes
// every WAVES-th part, and the first one adds up. AHEAD: parts that are loaded together. TILES: of pixels per group.
#include "kernel_args.h"
#include "matrix.h"

namespace conv {

enum Mode { LRELU, RES, LAST, FLOW, CELL, CLOSE };

// Pixels from the one of the output to the one that a tap reads
template <int MODE>
FN int offset(const CudaConvArgs& a, int tap, int parity) {
  if (MODE == LAST || MODE == FLOW) return ((parity >> 1) + (tap >> 1) - 1) * a.pitch + (parity & 1) + (tap & 1) - 1;
  const int r = tap / 3, s = tap - 3 * r;
  if (MODE == LRELU) return ((r != 1) * 2 + (s != 1)) * a.plane - (r == 0) * a.pitch - (s == 0);
  return ((r - 1) * a.pitch + s - 1) * a.dilation;
}

template <int MODE>
FN void store(const CudaConvArgs& a, int y, int x, int channel, float2 v) {  // two channels
  __half* const out = reinterpret_cast<__half*>(a.out);
  v = v + reinterpret_cast<const float2*>(a.bias)[channel >> 1];
  if (MODE == LRELU || MODE == RES) {
    if (MODE == RES) v = v + values(reinterpret_cast<const __half*>(a.x) + (a.base + y * a.pitch + x) * a.channels + channel);
    const int pixel = MODE == LRELU && a.oplane ? ((y & 1) * 2 + (x & 1)) * a.oplane + (y >> 1) * a.opitch + (x >> 1) : y * a.opitch + x;
    put(out + (a.obase + pixel) * a.ochannels + channel, lrelu(v));
    return;
  }
  constexpr int VALUES = MODE == LAST ? 16 : 8;
  int value = channel % VALUES, g = channel / VALUES;  // [parity][pixel of the 2 x 2]
  if (MODE == CLOSE) {
    const int c = channel % 24;
    value = c < 16 ? c & 3 : c < 20 ? 4 : 6, g = channel / 24 * 4 + (c < 16 ? c >> 2 : c & 3);
  }
  if (value == 6) return;
  if (MODE != CELL) y = 4 * y + 2 * (g >> 3) + (g >> 1 & 1), x = 4 * x + 2 * (g >> 2 & 1) + (g & 1);
  if (value == 4) {
    out[a.mask + y * a.mask_pitch + x] = __float2half_rn(v.x);
    if (MODE == CLOSE) out[a.mask + y * a.mask_pitch + x + 1] = __float2half_rn(v.y);
  } else {
    put(out + (value < 4 ? a.flow : a.features[value >= 12]) + y * a.level_pitch + x * 4 + (value & 3), v);
  }
}

template <int MODE, int NT, int WAVES, int AHEAD, int TILES>
FN void convolve(const CudaConvArgs& a) {
  __shared__ float2 shared[WAVES > 1 ? (WAVES - 1) * TILES * NT * 2 * 32 : 1];
  const int lane = threadIdx.x & 31, wave = (threadIdx.x >> 5) % WAVES, own = (threadIdx.x >> 5) / WAVES, part = lane & 3, row = lane >> 2;
  const int first = blockIdx.y * NT, pixels = a.h * a.w, p0 = (blockIdx.x * TILES + own) * 16 + row, p1 = p0 + 8;
  const auto place = [&](int p, int& y, int& x) {
    p = min(p, pixels - 1);
    y = static_cast<int>((static_cast<float>(p) + 0.5f) * a.per_row), x = p - y * a.w;
  };
  int y0, x0, y1, x1;
  place(p0, y0, x0), place(p1, y1, x1);
  const __half* const x = reinterpret_cast<const __half*>(a.x) + a.base * a.channels;
  const int from0 = y0 * a.pitch + x0, from1 = y1 * a.pitch + x1, parity = first * 8 / (MODE == LAST ? 64 : 32), parts = a.rounds * WAVES;
  const __half* const filter = reinterpret_cast<const __half*>(a.filter) + (first * parts + wave) * 256 + row * 32 + part * 8;
  float2 c[NT][2];
  EACH for (int j = 0; j < NT; ++j) EACH for (int i = 0; i < 2; ++i) c[j][i] = make_float2(0, 0);
#pragma unroll 1
  for (int round = 0; round < a.rounds; round += AHEAD) {
    uint4 A[AHEAD], B[AHEAD], F[AHEAD][NT];
    EACH for (int h = 0; h < AHEAD; ++h) {
      const bool is = round + h < a.rounds;
      const int r = is ? round + h : round, step = min((wave + r * WAVES) * 4 + part, a.steps - 1), tap = step / a.groups;
      const int by = offset<MODE>(a, tap, parity), group = (step - tap * a.groups) * 8;
      A[h] = load(x + (from0 + by) * a.channels + group);
      B[h] = load(x + (from1 + by) * a.channels + group);
      EACH for (int j = 0; j < NT; ++j) F[h][j] = load(filter + (j * parts + r * WAVES) * 256);
      if (!is) A[h] = B[h] = make_uint4(0, 0, 0, 0);
    }
    EACH for (int h = 0; h < AHEAD; ++h) EACH for (int j = 0; j < NT; ++j) matrix_step(c[j], A[h], B[h], F[h][j]);
  }
  if (WAVES > 1) {
    const auto at = [&](int q, int j, int i) -> float2& { return shared[(((own * (WAVES - 1) + q) * NT + j) * 2 + i) * 32 + lane]; };
    if (wave) EACH for (int j = 0; j < NT; ++j) EACH for (int i = 0; i < 2; ++i) at(wave - 1, j, i) = c[j][i];
    __syncthreads();
    if (wave) return;
    EACH for (int q = 0; q < WAVES - 1; ++q) EACH for (int j = 0; j < NT; ++j) EACH for (int i = 0; i < 2; ++i) c[j][i] = c[j][i] + at(q, j, i);
  }
  EACH for (int j = 0; j < NT; ++j) {
    const int channel = (first + j) * 8 + 2 * part;
    if (p0 < pixels) store<MODE>(a, y0, x0, channel, c[j][0]);
    if (p1 < pixels) store<MODE>(a, y1, x1, channel, c[j][1]);
  }
}

// RES, LAST and CLOSE through group memory, as in ../shaders/conv_shared.slang: a group copies what its HIGH rows of 16 pixels read, once, and every part of the
// filter that a wave loads serves MT rows. EIGHTS: of input channels; WIDE: tiles of output channels per group, NT each. The filter: 4 steps for a tap of 32
// channels, the taps of 32 channels one after the other; then the steps of the channels left over
// `pixel` puts one into the window: (its place there, row, column), the map's own ones from 0 on
template <int MODE, int EIGHTS, int HIGH, int MT, int NT, int WIDE, class Pixel>
FN void convolve_shared(const CudaConvArgs& a, const Pixel& pixel) {
  constexpr int TAPS = MODE == RES || MODE == LRELU ? 9 : 4, STRIDE = MODE == LRELU ? 2 : 1, COLUMNS = 15 * STRIDE + 3, ROWS = (HIGH - 1) * STRIDE + 3;
  constexpr int PITCH = EIGHTS | 1, ACROSS = HIGH / MT;  // an odd PITCH: the lanes read from different banks
  constexpr int WHOLE = EIGHTS / 4 * TAPS, LEFT = EIGHTS % 4, ROUNDS = WHOLE + (TAPS * LEFT + 3) / 4;
  __shared__ uint4 window[ROWS * COLUMNS * PITCH];
  const int x0 = blockIdx.x * 16, y0 = blockIdx.y * HIGH;
  constexpr int PIECES = MODE == LRELU ? 1 : EIGHTS;  // of a pixel, each from another lane
  for (int i = threadIdx.x; i < ROWS * COLUMNS * PIECES; i += 32 * ACROSS * WIDE) {
    const int p = i / PIECES, c = i - p * PIECES, r = p / COLUMNS, s = p - r * COLUMNS;
    pixel(window + p * PITCH + c, y0 * STRIDE + r - 1, x0 * STRIDE + s - 1, c);
  }
  __syncthreads();
  const int lane = threadIdx.x & 31, wave = threadIdx.x >> 5, part = lane & 3, column = lane >> 2;
  const int first = wave % ACROSS * MT, tile = (blockIdx.z * WIDE + wave / ACROSS) * NT, parity = TAPS == 9 ? 0 : tile / (MODE == LAST ? 8 : 3);
  if (y0 + first >= a.h) return;
  const __half* const filter = reinterpret_cast<const __half*>(a.filter) + (tile * ROUNDS * 32 + lane) * 8;
  float2 c[MT][NT][2];
  EACH for (int m = 0; m < MT; ++m) EACH for (int j = 0; j < NT; ++j) c[m][j][0] = c[m][j][1] = make_float2(0, 0);
  const auto round = [&](int r, int tap, int eight) {
    const int down = TAPS == 9 ? tap / 3 : (parity >> 1) + (tap >> 1), right = TAPS == 9 ? tap % 3 : (parity & 1) + (tap & 1);
    const uint4* const from = window + ((first * STRIDE + down) * COLUMNS + column * STRIDE + right) * PITCH + eight;
    uint4 F[NT];
    EACH for (int j = 0; j < NT; ++j) F[j] = load(filter + (j * ROUNDS + r) * 256);
    EACH for (int m = 0; m < MT; ++m) {
      const uint4 A = load_shared(from + m * STRIDE * COLUMNS * PITCH), B = load_shared(from + (m * COLUMNS + 8) * STRIDE * PITCH);
      EACH for (int j = 0; j < NT; ++j) matrix_step(c[m][j], A, B, F[j]);
    }
  };
#pragma unroll 1
  for (int g = 0; g < EIGHTS / 4; ++g) EACH for (int tap = 0; tap < TAPS; ++tap) round(g * TAPS + tap, tap, 4 * g + part);
  EACH for (int r = WHOLE; r < ROUNDS; ++r) {
    const int step = min(4 * (r - WHOLE) + part, TAPS * LEFT - 1), tap = step / max(LEFT, 1);
    round(r, tap, EIGHTS / 4 * 4 + step - tap * LEFT);
  }
  EACH for (int m = 0; m < MT; ++m) EACH for (int j = 0; j < NT; ++j) EACH for (int i = 0; i < 2; ++i) {
    const int channel = (tile + j) * 8 + 2 * part, y = y0 + first + m, z = x0 + column + 8 * i;
    if (y < a.h && z < a.w) store<MODE>(a, y, z, channel, c[m][j][i]);
  }
}
template <int MODE, int EIGHTS, int HIGH, int MT, int NT, int WIDE>
FN void convolve_shared(const CudaConvArgs& a) {
  const __half* const x = reinterpret_cast<const __half*>(a.x) + a.base * a.channels;
  convolve_shared<MODE, EIGHTS, HIGH, MT, NT, WIDE>(
      a, [&](uint4* to, int y, int z, int eight) { *to = load(x + (min(y, a.h) * a.pitch + min(z, a.w)) * a.channels + eight * 8); });
}

FN uint32_t pair(float a, float b) {
  const __half2 v = __floats2half2_rn(a, b);
  return *reinterpret_cast<const uint32_t*>(&v);
}
// The 28 channels of a block's input with INPUT_RGB and zeros, in the order of ../shaders/conv_shared.slang
FN void eights(uint4* to, float4 c, float4 e, float4 p, float4 q, float t, float m, float4 g, float4 h, float4 d) {
  to[0] = make_uint4(pair(c.x, e.x), pair(p.x, p.y), pair(p.z, p.w), pair(q.x, q.y));
  to[1] = make_uint4(pair(q.z, q.w), pair(t, m), pair(g.x, g.y), pair(g.z, g.w));
  to[2] = make_uint4(pair(h.x, h.y), pair(h.z, h.w), pair(d.x, d.y), pair(d.z, d.w));
  to[3] = make_uint4(pair(c.y, c.z), pair(e.y, e.z), 0, 0);
}
FN bool outside(uint4* to, int y, int z) {
  if (y >= 0 && z >= 0) return false;
  EACH for (int i = 0; i < 4; ++i) to[i] = make_uint4(0, 0, 0, 0);
  return true;
}
FN float4 operator+(float4 a, float4 b) { return make_float4(a.x + b.x, a.y + b.y, a.z + b.z, a.w + b.w); }
FN float4 operator*(float4 a, float s) { return make_float4(a.x * s, a.y * s, a.z * s, a.w * s); }
FN float4 flow_at(const CudaHeadArgs& a, int j, float u, float v) {
  const float s = a.scales[j];
  return tex2D<float4>(a.flow[j], u / s, v / s) * s;
}

FN void head(const CudaHeadArgs& a) {
  convolve_shared<LRELU, 4, 4, 1, 1, 2>(a.conv, [&](uint4* to, int y, int z, int) {
    if (outside(to, y, z)) return;
    const float u = z + 0.5f, v = y + 0.5f, half = a.stride == 2 ? 0.5f : 1.f, m = u / a.scales[3], n = v / a.scales[3];
    float4 d = make_float4(0, 0, 0, 0);
    d = d + flow_at(a, 0, u, v), d = d + flow_at(a, 1, u, v);
    if (a.flows > 2) d = d + flow_at(a, 2, u, v), d = d + flow_at(a, 3, u, v);
    eights(to, tex2D<float4>(a.luma[0], u + d.x, v + d.y), tex2D<float4>(a.luma[1], u + d.z, v + d.w), tex2D<float4>(a.features[0], (u + d.x) * half, (v + d.y) * half),
           tex2D<float4>(a.features[1], (u + d.z) * half, (v + d.w) * half), a.tstep, tex2D<float4>(a.mask, m, n).x, tex2D<float4>(a.previous[0], m, n),
           tex2D<float4>(a.previous[1], m, n), d);
  });
}

// Above full resolution, as ../shaders/taps.slang: the mean of the four taps in the centre of the pixel's s x s cell
template <int NT>
FN void cells(const CudaHeadArgs& a) {
  convolve_shared<LRELU, 4, 4, 1, NT, 2>(a.conv, [&](uint4* to, int y, int z, int) {
    if (outside(to, y, z)) return;
    const float x0 = a.s * z + a.s / 2, y0 = a.s * y + a.s / 2, half = a.stride == 2 ? 0.5f : 1.f;
    float4 at[4], fc = make_float4(0, 0, 0, 0);
    EACH for (int k = 0; k < 4; ++k) {
      const float u = x0 + (k & 1) - 0.5f, v = y0 + (k >> 1) - 0.5f;
      float4 f = flow_at(a, 0, u, v);
      if (a.flows > 1) f = f + flow_at(a, 1, u, v);
      if (a.flows > 2) f = f + flow_at(a, 2, u, v);
      fc = fc + f;
      at[k] = make_float4(u + f.x, v + f.y, u + f.z, v + f.w);
    }
    const auto mean = [&](CUtexObject image, int of, float scale) {
      float4 sum = tex2D<float4>(image, (of ? at[0].z : at[0].x) * scale, (of ? at[0].w : at[0].y) * scale);
      EACH for (int k = 1; k < 4; ++k) sum = sum + tex2D<float4>(image, (of ? at[k].z : at[k].x) * scale, (of ? at[k].w : at[k].y) * scale);
      return sum * 0.25f;
    };
    const float4 p = mean(a.features[0], 0, half), q = mean(a.features[1], 1, half), c = mean(a.luma[0], 0, 1.f), e = mean(a.luma[1], 1, 1.f);
    const float m = x0 / a.scales[3], n = y0 / a.scales[3];
    eights(to, c, e, p, q, a.tstep, tex2D<float4>(a.mask, m, n).x, tex2D<float4>(a.previous[0], m, n), tex2D<float4>(a.previous[1], m, n), fc * (0.25f / a.s));
  });
}

}  // namespace conv

// The shapes that Network::tensor chooses from (layers.cpp): conv_<mode>_<NT>_<WAVES>_<TILES>
#define SHAPE(name, MODE, NT, WAVES, TILES)                                                                    \
  extern "C" __global__ void conv_##name##_##NT##_##WAVES##_##TILES(const __grid_constant__ CudaConvArgs a) { \
    conv::convolve<conv::MODE, NT, WAVES, 2, TILES>(a);                                                        \
  }
#define ONE(name, MODE) SHAPE(name, MODE, 1, 8, 1) SHAPE(name, MODE, 1, 4, 2) SHAPE(name, MODE, 1, 2, 2) SHAPE(name, MODE, 1, 1, 2)
#define TWO(name, MODE) SHAPE(name, MODE, 2, 8, 1) SHAPE(name, MODE, 2, 4, 2) SHAPE(name, MODE, 2, 2, 2) SHAPE(name, MODE, 2, 1, 2)
#define THREE(name, MODE) SHAPE(name, MODE, 3, 2, 2) SHAPE(name, MODE, 3, 1, 2)
#define FOUR(name, MODE) SHAPE(name, MODE, 4, 2, 2) SHAPE(name, MODE, 4, 1, 2)
ONE(lrelu, LRELU) TWO(lrelu, LRELU) THREE(lrelu, LRELU) FOUR(lrelu, LRELU)
ONE(res, RES) TWO(res, RES) THREE(res, RES) FOUR(res, RES)
ONE(last, LAST) TWO(last, LAST) FOUR(last, LAST)
ONE(flow, FLOW) TWO(flow, FLOW) FOUR(flow, FLOW)
ONE(cell, CELL)
extern "C" __global__ void rgb_b4_head(const __grid_constant__ CudaHeadArgs a) { conv::head(a); }
extern "C" __global__ void rgb_cells_2(const __grid_constant__ CudaHeadArgs a) { conv::cells<2>(a); }
extern "C" __global__ void rgb_cells_3(const __grid_constant__ CudaHeadArgs a) { conv::cells<3>(a); }
extern "C" __global__ void rgb_cells_4(const __grid_constant__ CudaHeadArgs a) { conv::cells<4>(a); }
// conv_shared_<mode>_<EIGHTS>_<HIGH>_<MT>_<NT>_<WIDE>
#define SHARED(name, MODE, EIGHTS, HIGH, MT, NT, WIDE)                                                                                      \
  extern "C" __global__ void conv_shared_##name##_##EIGHTS##_##HIGH##_##MT##_##NT##_##WIDE(const __grid_constant__ CudaConvArgs a) {        \
    conv::convolve_shared<conv::MODE, EIGHTS, HIGH, MT, NT, WIDE>(a);                                                                       \
  }
SHARED(res, RES, 8, 4, 4, 2, 4)
SHARED(res, RES, 12, 4, 4, 3, 4)
SHARED(res, RES, 16, 4, 4, 2, 4)
SHARED(last, LAST, 8, 4, 4, 2, 8)
SHARED(flow, CLOSE, 3, 2, 2, 3, 4)
