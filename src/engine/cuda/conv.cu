// Convolution of a map with the tensor cores (matrix.h). A wave computes 16 pixels times NT tiles of 8 output channels, 4 steps at a time, a step being one tap and
// 8 input channels. MODE:
//   LRELU  3x3 with stride 2, bias, leaky ReLU
//   RES    3x3, the same plus the input pixel (ResConv; its beta is folded into the filter)
//   LAST   transposed 4x4 with stride 2 and PixelShuffle: 4 x 4 level pixels per cell, 16 values each: flow 0-3, mask 4, features 8-15
//   FLOW   the same with only flow and mask, 8 values per level pixel
//   CELL   3x3 to one level pixel: flow 0-3, mask 4
// A small map has fewer tiles than the GPU has room for waves, and most of the time a wave waits for memory: WAVES of a group share the steps of a tile, each takes
// every WAVES-th part, and the first one adds up. AHEAD: parts that are loaded together. TILES: of pixels per group.
#include "kernel_args.h"
#include "matrix.h"

namespace conv {

enum Mode { LRELU, RES, LAST, FLOW, CELL };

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
  const int value = channel % VALUES, g = channel / VALUES;  // [parity][pixel of the 2 x 2]
  if (value == 6) return;
  if (MODE != CELL) y = 4 * y + 2 * (g >> 3) + (g >> 1 & 1), x = 4 * x + 2 * (g >> 2 & 1) + (g & 1);
  if (value == 4)
    out[a.mask + y * a.mask_pitch + x] = __float2half_rn(v.x);
  else
    put(out + (value < 4 ? a.flow : a.features[value >= 12]) + y * a.level_pitch + x * 4 + (value & 3), v);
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
