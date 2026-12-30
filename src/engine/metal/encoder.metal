// Luma or RGB picture -> features, all four layers of the Encoder in one launch, as in ../shaders/encoder.slang: a group owns ENCODER_ROWS x ENCODER_COLUMNS
// pixels of the half-resolution grid and computes them with their halo; the maps in between stay in the memory of the group.
#include "kernel_args.h"
#include "matrix.h"

constant int COLOURS [[function_constant(5)]];  // of the picture: 1, or 4 whose last one is zero. 1 to 4 are of conv.metal, which may be in the same text
constant int C = 16;
constant int H0 = ENCODER_ROWS + 6, W0 = ENCODER_COLUMNS + 6, H1 = ENCODER_ROWS + 4, W1 = ENCODER_COLUMNS + 4, H2 = ENCODER_ROWS + 2, W2 = ENCODER_COLUMNS + 2;
// Tiles of 16 pixels per layer, and the pixels of the maps including what the last tile reads behind them
constant int T1 = ((H1 - 1) * W0 + W1 + 15) / 16, T2 = ((H2 - 1) * W1 + W2 + 15) / 16, T3 = ((ENCODER_ROWS - 1) * W2 + ENCODER_COLUMNS + 15) / 16;
constant int P0 = T1 * 16 + 2 * W0 + 2, P1 = T2 * 16 + 2 * W1 + 2, P2 = T3 * 16 + 2 * W2 + 2, PA = P0 > P2 ? P0 : P2;
constant int STEPS = 18;  // 9 taps x 16 inputs in 8s

// 3x3 convolution from the map at `from` (rows of WIDE pixels) to `to`: H x W = WIDE - 2 pixels, whose first one is pixel (y0, x0) of the half-resolution grid
template <int LAYER, int H, int WIDE, int COUNT>
static void layer(constant MetalEncoderArgs& a, const device half* filters, device half* out, const threadgroup half* from, threadgroup half* to, bool edge,
                  int y0, int x0, int simd, int simds, Place at) {
  constexpr int W = WIDE - 2;
  const device half* const filter = filters + (LAYER - 1) * 2 * STEPS * 64 + at.row * 8 + at.column;
  Matrix B[2][STEPS];
  EACH for (int j = 0; j < 2; ++j) EACH for (int s = 0; s < STEPS; ++s)
    B[j][s] = matrix_of<SUM>(Sum2(*reinterpret_cast<const device half2*>(filter + (j * STEPS + s) * 64)));
  for (int tile = simd; tile < COUNT; tile += simds) {
    const int first = tile * 16;
    Matrix c[2][2];
    EACH for (int i = 0; i < 2; ++i) EACH for (int j = 0; j < 2; ++j) c[i][j] = matrix_of<SUM>(Sum2(0));
    EACH for (int s = 0; s < STEPS; ++s) {
      const int tap = s / 2;
      const threadgroup half* const x = from + (first + at.row + tap / 3 * WIDE + tap % 3) * C + s % 2 * 8 + at.column;
      EACH for (int i = 0; i < 2; ++i) {
        const Matrix A = matrix_of<SUM>(Sum2(*reinterpret_cast<const threadgroup half2*>(x + 8 * i * C)));
        EACH for (int j = 0; j < 2; ++j) simdgroup_multiply_accumulate(c[i][j], A, B[j][s], c[i][j]);
      }
    }
    const int ty = first / WIDE, tx = first - ty * WIDE;
    EACH for (int i = 0; i < 2; ++i) {
      const int here = tx + at.row + 8 * i;
      const bool next = here >= WIDE;  // a tile is shorter than a row
      const int y = ty + next, x = next ? here - WIDE : here;
      if (x >= W || y >= H) continue;
      const bool inside = !edge || (y0 + y >= 0 && x0 + x >= 0 && y0 + y < a.h && x0 + x < a.w);
      EACH for (int j = 0; j < 2; ++j) {
        const int channel = 8 * j + at.column;
        const float2 v = float2(held_of<SUM>(c[i][j])) + float2(a.bias[LAYER][channel], a.bias[LAYER][channel + 1]);
        if (LAYER < 3) {
          *reinterpret_cast<threadgroup half2*>(to + (y * W + x) * C + channel) = inside ? half2(lrelu(v)) : half2(0);
        } else if (inside) {
          if (a.stride == 1)
            *reinterpret_cast<device half2*>(out + (2 * (y0 + y) + j) * a.pitch + (2 * (x0 + x) + (channel >> 2 & 1)) * 4 + (channel & 3)) = half2(v);
          else if (channel < 4)
            *reinterpret_cast<device half2*>(out + (y0 + y) * a.pitch + (x0 + x) * 4 + channel) = half2(v);
        }
      }
    }
  }
}

kernel void encoder(constant MetalEncoderArgs& a [[buffer(0)]], const device half* filters [[buffer(1)]], device half* out [[buffer(2)]],
                    texture2d<float> luma [[texture(0)]], uint3 group [[threadgroup_position_in_grid]], uint index [[thread_index_in_threadgroup]],
                    uint3 lanes [[threads_per_threadgroup]], ushort simd [[simdgroup_index_in_threadgroup]], ushort simds [[simdgroups_per_threadgroup]],
                    ushort lane [[thread_index_in_simdgroup]]) {
  threadgroup half map[(PA + P1) * C];  // [pixel][channel]: the outputs of cnn0 and cnn2 in turn, that of cnn1 behind them
  const int y0 = int(group.y) * ENCODER_ROWS, x0 = int(group.x) * ENCODER_COLUMNS;
  const bool edge = y0 < 3 || x0 < 3 || y0 + ENCODER_ROWS + 3 > a.h || x0 + ENCODER_COLUMNS + 3 > a.w;
  for (int i = index; i < H0 * W0; i += lanes.x) {
    const int y = i / W0, gy = y0 - 3 + y, gx = x0 - 3 + i - y * W0;
    const bool inside = !edge || (gy >= 0 && gx >= 0 && gy < a.h && gx < a.w);
    float4 s[4];
    EACH for (int c = 0; c < 4; ++c) s[c] = float4(a.bias[0][4 * c], a.bias[0][4 * c + 1], a.bias[0][4 * c + 2], a.bias[0][4 * c + 3]);
    EACH for (int t = 0; t < 9; ++t) {
      const int2 p = int2(2 * gx + t % 3 - 1, 2 * gy + t / 3 - 1);
      const float3 v = p.x >= 0 && p.y >= 0 && p.x < 2 * a.w && p.y < 2 * a.h ? luma.read(uint2(p)).xyz : float3(0);
      EACH for (int c = 0; c < 4; ++c) {
        const constant float* const f = a.cnn0 + (t * 4 + c) * COLOURS * 4;
        s[c] += v.x * float4(f[0], f[1], f[2], f[3]);
        if (COLOURS > 1) s[c] += v.y * float4(f[4], f[5], f[6], f[7]) + v.z * float4(f[8], f[9], f[10], f[11]);
      }
    }
    EACH for (int c = 0; c < 4; ++c) *reinterpret_cast<threadgroup half4*>(map + i * C + 4 * c) = inside ? half4(max(s[c], 0.2f * s[c])) : half4(0);
  }
  const Place at = place_of(lane);
  threadgroup_barrier(mem_flags::mem_threadgroup);
  layer<1, H1, W0, T1>(a, filters, out, map, map + PA * C, edge, y0 - 2, x0 - 2, simd, simds, at);
  threadgroup_barrier(mem_flags::mem_threadgroup);
  layer<2, H2, W1, T2>(a, filters, out, map + PA * C, map, edge, y0 - 1, x0 - 1, simd, simds, at);
  threadgroup_barrier(mem_flags::mem_threadgroup);
  layer<3, ENCODER_ROWS, W2, T3>(a, filters, out, map, nullptr, edge, y0, x0, simd, simds, at);
}
