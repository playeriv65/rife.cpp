// Luma picture -> features, all four layers of the Encoder in one launch, for GPUs with the 16 x 16 x 16 matrix step. A group owns ENCODER_H x ENCODER_W pixels of the
// half-resolution grid and computes them with their halo (3, 2, 1 pixels after cnn0, cnn1, cnn2); the maps in between stay in group memory, so that only
// the picture is read and only the features are written.
//   cnn0  nine pixels of the picture -> 16 channels, stride 2, plain arithmetic: every lane a pixel
//   cnn1, cnn2, cnn3  3x3 with 16 channels on matrix steps; cnn3 (transposed 4x4, stride 2) as 4 parities x 4 features. With FEATURE_STRIDE 2 it is a plain 3x3
//         convolution, whose 4 features stay on the half-resolution grid
// A map in group memory has rows of its own width; a wave takes 16 consecutive pixels of the map that it reads, so that every tap is one load with a
// constant stride. The two pixels per row that have no output are computed for nothing.
// ROWS (matrix.slang): two taps are two steps that share their 32 inputs in the order of `lane_order` (args.h), so that a lane fills its part of the matrices itself,
// with 8 inputs of one tap for each of its two pixels.
#include "common.slang"
ARGS(EncoderArgs, 5);
#define M 16
#ifdef SMALL
#define ENCODER_H SMALL_H
#define ENCODER_W SMALL_W
#endif
#ifndef WAVES
#define WAVES 4  // with more, the filters of a layer do not fit in the registers that a wave may have (780M). kernels.txt: 8 for RGB on NVIDIA's Turing
#endif
[[vk::constant_id(0)]] const int PLACES = 0;
[[vk::constant_id(1)]] const int FEATURE_STRIDE = 1;
static const int FILTER_ROWS = 1;
#include "matrix.slang"
// cnn0: filter [tap][16 channels], bias; biases of the other three
#ifdef INPUT_RGB  // cnn0: [tap][16 channels][colour, the fourth one zero]
#ifdef FP32
struct Constants { float4 f[9][4][4]; float4 b0[4]; float4 b[3][4]; };
#define FOUR(v, j) v[j]
#else
struct Constants { uint4 f[9][4][2]; uint4 b0[2]; float4 b[3][4]; };
#define FOUR(v, j) unpack4((j) % 2 == 0 ? v[(j) / 2].xy : v[(j) / 2].zw)
#endif
#elif defined(FP32)
struct Constants { float4 f[9][4]; float4 b0[4]; float4 b[3][4]; };
#define FOUR(v, j) v[j]
#else
struct Constants { uint4 f[9][2]; uint4 b0[2]; float4 b[3][4]; };
#define FOUR(v, j) unpack4((j) % 2 == 0 ? v[(j) / 2].xy : v[(j) / 2].zw)
#endif
BIND(0) Map I;
#ifdef EIGHT
typedef int8_t Stored;  // the last layer returns codes
#else
typedef half Stored;
#endif
BIND(1) RWStructuredBuffer<Stored> o;    // the memory of the feature image
#if defined(ROWS) && !defined(EMULATE)
BIND(2) StructuredBuffer<uint4> f;     // cnn1, cnn2, cnn3: [step][lane], 10 steps each
#else
BIND(2) StructuredBuffer<half> f;      // cnn1, cnn2, cnn3: [tap][output channel][input channel], or lane_order
#endif
BIND(3) UNIFORM(Constants) k;

#ifdef EIGHT
#define EIGHT_BITS(v) int8_t(clamp(floor((v) + 0.5), -127.0, 127.0))
#else
#define EIGHT_BITS(v) half(v)
#endif
static const int GROUP = WAVES * LANES;
static const int H0 = ENCODER_H + 6, W0 = ENCODER_W + 6, H1 = ENCODER_H + 4, W1 = ENCODER_W + 4, H2 = ENCODER_H + 2, W2 = ENCODER_W + 2;
// Tiles of 16 pixels per layer, and the pixels of the maps including what the last tile reads behind them
static const int T1 = ((H1 - 1) * W0 + W1 + 15) / 16, T2 = ((H2 - 1) * W1 + W2 + 15) / 16, T3 = ((ENCODER_H - 1) * W2 + ENCODER_W + 15) / 16;
static const int SPARE = 1;  // pixel behind the maps for what the tiles compute between two rows
static const int P0 = T1 * 16 + 2 * W0 + 2, P1 = T2 * 16 + 2 * W1 + 2, P2 = T3 * 16 + 2 * W2 + 2, PA = P0 > P2 ? P0 : P2;
// [pixel][channel]: the outputs of cnn0 and cnn2 in turn, that of cnn1 behind them
#ifdef ROWS
groupshared uint map[(PA + P1 + SPARE) * 8];  // pairs
[ForceInline] uint4 eight(int at) { return uint4(map[at * 4], map[at * 4 + 1], map[at * 4 + 2], map[at * 4 + 3]); }  // channels

#ifndef EMULATE
void put(inout FactorA m, int e, half2 v) { m[e] = v.x; m[e + 1] = v.y; }
void put(inout FactorB m, int e, half2 v) { m[e] = v.x; m[e + 1] = v.y; }
#endif
#else
groupshared half map[(PA + P1 + SPARE) * 16];
#endif

// 3x3 convolution from the map at `from` (rows of `WIDE` pixels) to `to`: H x W = WIDE - 2 pixels, whose first one is pixel (y0, x0) of the half-resolution
// grid. EDGE: some of them may lie outside the image and are zero.
[ForceInline] void layer<let LAYER : int, let EDGE : bool, let H : int, let WIDE : int, let TILES : int>(int wave, int lane, int from, int to, int y0, int x0) {
  static const int W = WIDE - 2;
  const int q0 = place(lane, 0), row0 = q0 / 16, ch0 = q0 % 16;  // as in conv.slang
#define ROW(e) (place(0, e) / 16)
#define CH(e) (place(0, e) % 16)
  float bias[HELD];
  UNROLL for (int e = 0; e < HELD; ++e) bias[e] = k.b[LAYER - 1][ch0 + CH(e) >> 2][ch0 + CH(e) & 3];
#ifndef EMULATE
#ifdef ROWS
  static const int STEPS = 10;
  FactorB B[STEPS];
  UNROLL for (int s = 0; s < STEPS; ++s) {
    const uint4 v = f[((LAYER - 1) * STEPS + s) * LANES + lane];
    B[s] = ZEROS(FactorB);
    UNROLL for (int i = 0; i < 4; ++i) put(B[s], 2 * i, halves(v[i]));
  }
#else
  FactorB B[9];
  UNROLL for (int t = 0; t < 9; ++t) B[t] = LOAD_B(f, ((LAYER - 1) * 9 + t) * 256);
#endif
#endif
  [loop] for (int tile = wave; tile < TILES; tile += WAVES) {
    Sums c = no_sums();
    const int first = from + tile * 16;
#if defined(EMULATE) && defined(ROWS)
    [loop] for (int e = 0; e < HELD; ++e) {
      const int at = place(lane, e);
      float sum = 0;
      [loop] for (int t = 0; t < 9; ++t)
        [loop] for (int i = 0; i < 16; ++i)
          sum += float(halves(map[(first + at / 16 + t / 3 * WIDE + t % 3) * 8 + (i >> 1)])[i & 1]) * float(f[(LAYER - 1) * 2560 + lane_order(t, i, at % 16)]);
      c.v[e] = sum;
    }
#elif defined(EMULATE)
    [loop] for (int t = 0; t < 9; ++t) STEP(c, map, (first + t / 3 * WIDE + t % 3) * 16, 16, f, ((LAYER - 1) * 9 + t) * 256)
#elif defined(ROWS)
    uint4 upper[STEPS / 2], lower[STEPS / 2];  // of the lane's two pixels
    UNROLL for (int s = 0; s < STEPS / 2; ++s) {  // the filter of the tenth tap is zero
      const int t = min(2 * s + (lane >> 1 & 1), 8), at = (first + (lane >> 2) + t / 3 * WIDE + t % 3) * 2 + (lane & 1);
      upper[s] = eight(at);
      lower[s] = eight(at + 8 * 2);
    }
    UNROLL for (int s = 0; s < STEPS; ++s) {
      FactorA A = ZEROS(FactorA);
      UNROLL for (int i = 0; i < 2; ++i) {
        put(A, 4 * i, halves(upper[s / 2][s % 2 * 2 + i]));
        put(A, 4 * i + 2, halves(lower[s / 2][s % 2 * 2 + i]));
      }
      c = MULTIPLY_ADD(A, B[s], c);
    }
#else
    FactorA A[9];
    UNROLL for (int t = 0; t < 9; ++t) A[t] = LOAD_A(map, (first + t / 3 * WIDE + t % 3) * 16, 16);
    UNROLL for (int t = 0; t < 9; ++t) c = MULTIPLY_ADD(A[t], B[t], c);
#endif
    // Row and column of the tile's first pixel; a tile is shorter than a row, so its other pixels are in this row or the next one
    const int ty = tile * 16 / WIDE, tx = tile * 16 - ty * WIDE;
    UNROLL for (int e = 0; e < HELD; ++e) {
      const int i = tx + row0 + ROW(e), ch = ch0 + CH(e);
      const bool next = i >= WIDE;
      const int y = next ? ty + 1 : ty, x = next ? i - WIDE : i;
      const bool wanted = x < W && y < H;
      bool inside = true;  // the image
      if (EDGE) inside = y0 + y >= 0 && x0 + x >= 0 && y0 + y < a.h && x0 + x < a.w;
      const float v = c[e] + bias[e];
      if (LAYER == 3) {
        if (FEATURE_STRIDE == 2) {
          if (wanted && inside && ch < 4) o[(y0 + y) * a.pitch + (x0 + x) * 4 + ch] = EIGHT_BITS(v);
        } else if (wanted && inside) o[(2 * (y0 + y) + (ch >> 3)) * a.pitch + (2 * (x0 + x) + (ch >> 2 & 1)) * 4 + (ch & 3)] = EIGHT_BITS(v);
      } else {
        const int cell = to + ty * W + i - (next ? WIDE - W : 0);
#ifdef ROWS
        if (e % 2 == 0) {
          const float2 two = float2(v, c[e + 1] + bias[e + 1]);
          map[(wanted ? cell : PA + P1) * 8 + (ch >> 1)] = inside ? bits(half2(max(two, 0.2 * two))) : 0u;
        }
#else
        map[(wanted ? cell : PA + P1) * 16 + ch] = inside ? half(max(v, 0.2 * v)) : half(0);
#endif
      }
    }
  }
}

[ForceInline] void encode<let EDGE : bool>(int wave, int lane, int index, int y0, int x0) {
  [loop] for (int i = index; i < H0 * W0; i += GROUP) {
    const int y = int(uint(i) / uint(W0)), gy = y0 - 3 + y, gx = x0 - 3 + i - y * W0;
    Sum4 s[4] = {Sum4(0), Sum4(0), Sum4(0), Sum4(0)};
    if (!EDGE || (gy >= 0 && gx >= 0 && gy < a.h && gx < a.w)) {
      UNROLL for (int j = 0; j < 4; ++j) s[j] = FOUR(k.b0, j);
      UNROLL for (int t = 0; t < 9; ++t) {
#ifdef INPUT_RGB
        const Sum4 v = Sum4(texels_or_zero(I, 2 * int2(gx, gy) + int2(t % 3, t / 3) - 1));
        UNROLL for (int j = 0; j < 4; ++j) {
          s[j] = fma(v.xxxx, FOUR(k.f[t][j], 0), s[j]);
          s[j] = fma(v.yyyy, FOUR(k.f[t][j], 1), s[j]);
          s[j] = fma(v.zzzz, FOUR(k.f[t][j], 2), s[j]);
        }
#else
        const Sum4 v = Sum4(texel_or_zero(I, 2 * int2(gx, gy) + int2(t % 3, t / 3) - 1));
        UNROLL for (int j = 0; j < 4; ++j) s[j] = fma(v, FOUR(k.f[t], j), s[j]);
#endif
      }
      UNROLL for (int j = 0; j < 4; ++j) s[j] = lrelu(s[j]);
    }
#ifdef ROWS
    UNROLL for (int c = 0; c < 8; ++c) map[i * 8 + c] = bits(half2(s[c >> 1][c % 2 * 2], s[c >> 1][c % 2 * 2 + 1]));
#else
    UNROLL for (int c = 0; c < 16; ++c) map[i * 16 + c] = half(s[c >> 2][c & 3]);
#endif
  }
  GroupMemoryBarrierWithGroupSync();
  layer<1, EDGE, H1, W0, T1>(wave, lane, 0, PA, y0 - 2, x0 - 2);
  GroupMemoryBarrierWithGroupSync();
  layer<2, EDGE, H2, W1, T2>(wave, lane, PA, 0, y0 - 1, x0 - 1);
  GroupMemoryBarrierWithGroupSync();
  layer<3, EDGE, ENCODER_H, W2, T3>(wave, lane, 0, 0, y0, x0);
}

[shader("compute")]
[numthreads(GROUP, 1, 1)]
void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
#ifdef EMULATE
  const int wave = int(index) / LANES, lane = int(index) % LANES;
#else
  const int wave = int(WaveGetWaveIndex()), lane = int(WaveGetLaneIndex());
#endif
  const int y0 = int(group.y) * ENCODER_H, x0 = int(group.x) * ENCODER_W;
  if (y0 < 3 || x0 < 3 || y0 + ENCODER_H + 3 > a.h || x0 + ENCODER_W + 3 > a.w) encode<true>(wave, lane, int(index), y0, x0);
  else encode<false>(wave, lane, int(index), y0, x0);
}
