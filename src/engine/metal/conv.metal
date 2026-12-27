// Convolution of a map. A SIMD-group computes PIXELS times 8 pixels and TILES times 8 output channels; a step is one tap and 8 input channels, and every matrix of
// the map serves TILES products, every one of the filter PIXELS. MODE:
//   LRELU  3x3 with stride 2, bias, leaky ReLU
//   RES    3x3, the same plus the input pixel (ResConv; its beta is folded into the filter)
//   LAST   transposed 4x4 with stride 2 and PixelShuffle: 4 x 4 level pixels per cell, 16 values each: flow 0-3, mask 4, features 8-15
//   FLOW   the same with only flow and mask, 8 values per level pixel
//   CELL   3x3 to one level pixel: flow 0-3, mask 4
// A small map has fewer tiles than the GPU has room for SIMD-groups: SHARING of them share the steps of a tile, and the first one adds up.
#include "kernel_args.h"
#include "matrix.h"

enum Mode { LRELU, RES, LAST, FLOW, CELL };
constant int MODE [[function_constant(1)]];
constant int TILES [[function_constant(2)]];
constant int SHARING [[function_constant(3)]];
constant int PIXELS [[function_constant(4)]];
constant bool SHARES = SHARING > 1;
constant int MOST = 4;  // TILES and PIXELS

static void store(constant MetalConvArgs& a, const device half* map, const device float* bias, device half* out, int y, int x, int channel, float2 v) {
  v += float2(bias[channel], bias[channel + 1]);
  if (MODE == LRELU || MODE == RES) {
    if (MODE == RES) v += float2(*reinterpret_cast<const device half2*>(map + (a.base + y * a.pitch + x) * a.channels + channel));
    const int pixel = a.oplane ? ((y & 1) * 2 + (x & 1)) * a.oplane + (y >> 1) * a.opitch + (x >> 1) : y * a.opitch + x;
    *reinterpret_cast<device half2*>(out + (a.obase + pixel) * a.ochannels + channel) = half2(lrelu(v));
    return;
  }
  const int values = MODE == LAST ? 16 : 8, value = channel % values, g = channel / values;  // [parity][pixel of the 2 x 2]
  if (value == 6) return;
  if (MODE != CELL) y = 4 * y + 2 * (g >> 3) + (g >> 1 & 1), x = 4 * x + 2 * (g >> 2 & 1) + (g & 1);
  if (value == 4)
    out[a.mask + y * a.mask_pitch + x] = half(v.x);
  else
    *reinterpret_cast<device half2*>(out + (value < 4 ? a.flow : a.features[value >= 12]) + y * a.level_pitch + x * 4 + (value & 3)) = half2(v);
}

kernel void conv(constant MetalConvArgs& a [[buffer(0)]], const device half* map [[buffer(1)]], const device half* filter [[buffer(2)]],
                 const device float* bias [[buffer(3)]], device half* out [[buffer(4)]], threadgroup Sum2* shared [[threadgroup(0), function_constant(SHARES)]],
                 uint3 group [[threadgroup_position_in_grid]], ushort simd [[simdgroup_index_in_threadgroup]], ushort lane [[thread_index_in_simdgroup]],
                 ushort simds [[simdgroups_per_threadgroup]]) {
  const Place at = place_of(lane);
  const int part = simd % SHARING, own = simd / SHARING, pixels = a.h * a.w, first = int(group.y) * TILES;
  const int p0 = (int(group.x) * (simds / SHARING) + own) * 8 * PIXELS + at.row;
  int y[MOST], x[MOST];
  const device half* from[MOST];
  EACH for (int i = 0; i < PIXELS; ++i) {
    const int p = min(p0 + 8 * i, pixels - 1);
    y[i] = int((float(p) + 0.5f) * a.per_row), x[i] = p - y[i] * a.w;
    from[i] = map + (a.base + y[i] * a.pitch + x[i]) * a.channels + at.column;
  }
  const int parity = MODE == LAST ? first / 8 : MODE == FLOW ? first / 4 : 0;
  const device half* const weights = filter + first * a.steps * 64 + at.row * 8 + at.column;
  Matrix c[MOST][MOST];
  EACH for (int i = 0; i < PIXELS; ++i) EACH for (int j = 0; j < TILES; ++j) c[i][j] = matrix_of<SUM>(Sum2(0));
  for (int step = part; step < a.steps; step += SHARING) {
    const int tap = step / a.groups, by = a.off[parity * 4 + tap] * a.channels + (step - tap * a.groups) * 8;
    Matrix A[MOST], B[MOST];
    EACH for (int i = 0; i < PIXELS; ++i) A[i] = matrix_of<SUM>(Sum2(*reinterpret_cast<const device half2*>(from[i] + by)));
    EACH for (int j = 0; j < TILES; ++j) B[j] = matrix_of<SUM>(Sum2(*reinterpret_cast<const device half2*>(weights + (j * a.steps + step) * 64)));
    EACH for (int i = 0; i < PIXELS; ++i) EACH for (int j = 0; j < TILES; ++j) simdgroup_multiply_accumulate(c[i][j], A[i], B[j], c[i][j]);
  }
  float2 v[MOST][MOST];
  EACH for (int i = 0; i < PIXELS; ++i) EACH for (int j = 0; j < TILES; ++j) v[i][j] = float2(held_of<SUM>(c[i][j]));
  if (SHARES) {
    const int each = PIXELS * TILES * 32;
    EACH for (int i = 0; i < PIXELS; ++i) EACH for (int j = 0; j < TILES; ++j) shared[int(simd) * each + (i * TILES + j) * 32 + lane] = Sum2(v[i][j]);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (part) return;
    for (int q = 1; q < SHARING; ++q)
      EACH for (int i = 0; i < PIXELS; ++i) EACH for (int j = 0; j < TILES; ++j) v[i][j] += float2(shared[(int(simd) + q) * each + (i * TILES + j) * 32 + lane]);
  }
  EACH for (int i = 0; i < PIXELS; ++i)
    if (p0 + 8 * i < pixels)
      EACH for (int j = 0; j < TILES; ++j) store(a, map, bias, out, y[i], x[i], (first + j) * 8 + at.column, v[i][j]);
}
