// The 3x3 convolutions (without dilation) and the `last` of conv.slang with the steps 16 x 8, for lanes that hold them as NVIDIA's do (ROWS in matrix.slang).
// There every wave loads its part of the map for every tap, and a tile of the filter serves 16 pixels only: most of the time is waiting for the cache behind it.
// Here a group copies what its HIGH rows of 16 pixels read into its own memory, once, which is four times as fast, and every tile of the filter that a wave loads
// serves MT rows (the way of NeonRIFE's convolutions, see NOTICE). MODE: RES and LAST as in conv.slang; FLOW as well, but with flow and mask of the four pixels
// that share their taps in 24 output channels: four values each, then the masks.
// HEAD: the first convolution of a block (3x3, stride 2), for pictures in RGB: what the group has in its memory it computes itself, the input of the block at
// the pixels that its outputs see: of the full-resolution block, or with CELLS of a block above it (taps.slang).
//
// The lanes fill the matrices themselves: the driver takes them from group memory value by value. A round is two steps, 32 inputs: each of four neighbouring lanes
// brings 8 channels of one tap for two pixels, in one load of 16 bytes each. As which of the inputs does not matter: the filter lies in the same order
// (shared_filter in weights.cpp), the one that the lanes hold it in (places.slang).
#include "common.slang"
#define HEAD 0
#define RES 1
#define LAST 2
#define FLOW 3
#if MODE == HEAD
ARGS(HeadArgs, 14);
#else
ARGS(ConvArgs, 5);
#endif
GROUP_CONSTANT(0, GROUP, 256);
[[vk::constant_id(1)]] const int NT = 2;      // tiles of 8 output channels per wave
[[vk::constant_id(2)]] const int MT = 2;      // rows of 16 pixels per wave
[[vk::constant_id(3)]] const int HIGH = 4;    // rows per group
[[vk::constant_id(4)]] const int EIGHTS = 8;  // of input channels
GROUP_CONSTANT(7, SHARED_SIZE, 972);
[[vk::constant_id(8)]] const int SECOND = 2;  // where a lane holds the first values of its second pixel in A: 2 on Turing, 4 on later cards
static const int FILTER_ROWS = 1;  // the filter has the order of the lanes
#include "matrix.slang"
#if MODE == HEAD
#define FEATURE_STRIDE_ID 5
#define FLOWS_ID 6
#include "warped.slang"
#ifdef CELLS
#define cell_flow flow_at
#include "taps.slang"
#endif
BIND(4) RWStructuredBuffer<half2> o;
BIND(5) StructuredBuffer<uint4> f;
BIND(13) StructuredBuffer<float2> b;
#define F_AT(i) f[i]
#else
[[vk::constant_id(5)]] const int NARROW_IN = 0;  // chunk of the input, of the output that has 8 values per pixel; 0: none
[[vk::constant_id(6)]] const int NARROW_OUT = 0;
#ifdef POINTERS
#define X_AT(i) loadAligned<16>(a.x_at + (i))
#define F_AT(i) loadAligned<16>(a.f_at + (i))
#else
BIND(0) StructuredBuffer<uint4> x;
BIND(1) StructuredBuffer<uint4> f;
#define X_AT(i) x[i]
#define F_AT(i) f[i]
#endif
BIND(2) StructuredBuffer<float2> b;
BIND(3) RWStructuredBuffer<half2> o;
BIND(4) RWStructuredBuffer<half> one;  // the same memory
#endif

static const int TAPS = MODE == HEAD || MODE == RES ? 9 : 4, STRIDE = MODE == HEAD ? 2 : 1;
// What a group copies, or computes: the pixels that its own ones see
static const int TALL = (HIGH - 1) * STRIDE + 3, WIDE = 15 * STRIDE + 3, COPIED = TALL * WIDE * EIGHTS;
static const int COPIES = (COPIED + GROUP - 1) / GROUP, MOST_COPIES = 40;
static const int PITCH = EIGHTS | 1;  // an odd number: the 32 lanes of a wave then read from all banks of the memory alike
static const int LEFT = EIGHTS % 4, REST_ROUNDS = (TAPS * LEFT + 3) / 4, ROUNDS = EIGHTS / 4 * TAPS + REST_ROUNDS;
groupshared uint4 window[SHARED_SIZE];  // [row][column][8 channels]
int place_of(int row, int column, int eight) { return (row * WIDE + column) * PITCH + eight; }
// Where the first channels of a tap lie, for a pixel of the group's outputs and a tile of output channels. The four parities of a `last` have 2 x 2 taps each
int tap_at(int row, int column, int tile, int tap) {
#if MODE == HEAD || MODE == RES
  const int down = tap / 3, right = tap - down * 3;
#else
  const int parity = tile / (MODE == LAST ? 8 : 3), down = (parity >> 1) + (tap >> 1), right = (parity & 1) + (tap & 1);
#endif
  return place_of(row * STRIDE + down, column * STRIDE + right, 0);
}

#if MODE == HEAD
void warp(int i, int y0, int x0) {  // pixel `i` of the window: the 28 channels of input.slang with INPUT_RGB, and zeros
  const int row = i / WIDE, column = i - row * WIDE, y = y0 * 2 + row - 1, z = x0 * 2 + column - 1;
#ifdef CELLS
  const float2 corner = float2(a.s * int2(z, y) + a.s / 2), v = corner / a.sj[3];
  float4 p, q, d;
  float2 lum;
  half4 colours;
  cell_taps(corner, a.s, p, q, lum, colours, d);
  const float4 g = bilinear(g0, v), h = bilinear(g1, v);
#else
  const float2 u = float2(z, y) + 0.5, v = u / a.sj[3];
  const float4 d = flow_at(u), p = feature(F0, u + d.xy), q = feature(F1, u + d.zw), g = bilinear(g0, v), h = bilinear(g1, v);
  const float4 c0 = bilinear(I0, u + d.xy), c1 = bilinear(I1, u + d.zw);
  const float2 lum = float2(c0.x, c1.x);
  const half4 colours = half4(float4(c0.yz, c1.yz));
#endif
  const half4 first = half4(float4(lum, p.xy));
  const half4 third = half4(float4(q.zw, a.tstep, bilinear(mask_map, v).x));
  const bool inside = y >= 0 && z >= 0;
  const int to = place_of(row, column, 0);
  window[to] = inside ? pack8(first, half4(float4(p.zw, q.xy))) : uint4(0);
  window[to + 1] = inside ? pack8(third, half4(g)) : uint4(0);
  window[to + 2] = inside ? pack8(half4(h), half4(d)) : uint4(0);
  window[to + 3] = inside ? pack8(colours, half4(0)) : uint4(0);
}
#else
// The piece `i` of the window: where it lies in the map and where it goes
struct Piece { int from, to; };
Piece piece(int i, int y0, int x0) {
  const int p = i / EIGHTS, c = i - p * EIGHTS, row = p / WIDE, column = p - row * WIDE, chunk = c >> 1;
  const int y = y0 + row - 1, z = x0 + column - 1;
  Piece r;
  r.to = place_of(row, column, c);
  // What lies behind the zeros around the map only adds to outputs that nobody stores. (A load behind a condition would wait for the one before)
  const int at = a.base + min(y, a.h) * a.pitch + min(z, a.w);
  r.from = at * (NARROW_IN != 0 && chunk == NARROW_IN ? 1 : 2) + chunk * (a.cs / 8) + (c & 1);
  return r;
}
#endif

#ifdef EMULATE
half value(uint4 v, int i) { return halves(v[i >> 1])[i & 1]; }
// What a round adds to the sum of a pixel and an output channel
float round_of(int row, int column, int tile, int r, int n, int first_unit, int left, int tap) {
  float s = 0;
  [loop] for (int part = 0; part < 4; ++part) {
    const int unit = first_unit + part, t = left != 0 ? min(unit, TAPS * left - 1) / left : tap;
    const int e = left != 0 ? EIGHTS / 4 * 4 + min(unit, TAPS * left - 1) - t * left : unit;
    [loop] for (int c = 0; c < 8; ++c) {  // channel 4 s + 2 h + l: input 2 part + l + 8 h of step s
      const int k = 2 * part + (c & 1), lane = k * 4 + (n >> 1), i = (c >> 2) * 4 + (c >> 1 & 1) * 2 + (n & 1);
      s += float(value(window[tap_at(row, column, tile, t) + e], c)) * float(value(F_AT((tile * ROUNDS + r) * LANES + lane), i));
    }
  }
  return s;
}
#else
void put(inout FactorA m, int e, half2 v) { m[e] = v.x; m[e + 1] = v.y; }
void put(inout FactorB m, int e, half2 v) { m[e] = v.x; m[e + 1] = v.y; }
FactorA inputs(uint2 upper, uint2 lower) {  // of the lane's two pixels
  FactorA A = FactorA(half(0));
  put(A, 0, halves(upper.x)), put(A, SECOND, halves(lower.x)), put(A, 6 - SECOND, halves(upper.y)), put(A, 6, halves(lower.y));
  return A;
}
FactorB filter(uint2 v) {
  FactorB B = FactorB(half(0));
  put(B, 0, halves(v.x)), put(B, 2, halves(v.y));
  return B;
}
#endif

[shader("compute")]
[numthreads(GROUP, 1, 1)]
void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
#ifdef EMULATE
  const int lane = int(index) % LANES, wave = int(index) / LANES;
#else
  const int lane = int(WaveGetLaneIndex()), wave = int(WaveGetWaveIndex());
#endif
  const int y0 = int(group.y) * HIGH, x0 = int(group.x) * 16;
#if MODE == HEAD
  [loop] for (int i = int(index); i < TALL * WIDE; i += GROUP) warp(i, y0, x0);
#elif defined(EMULATE)
  [loop] for (int i = 0; i < COPIES; ++i) {
    const Piece p = piece(min(i * GROUP + int(index), COPIED - 1), y0, x0);
    window[p.to] = X_AT(p.from);
  }
#else
  uint4 copied[MOST_COPIES];  // all loads before the first of them is used: they do not wait for each other
  UNROLL for (int i = 0; i < COPIES; ++i) copied[i] = X_AT(piece(min(i * GROUP + int(index), COPIED - 1), y0, x0).from);
  UNROLL for (int i = 0; i < COPIES; ++i) window[piece(min(i * GROUP + int(index), COPIED - 1), y0, x0).to] = copied[i];
#endif
  GroupMemoryBarrierWithGroupSync();

  const int across = HIGH / MT, first = wave % across * MT, tile = (int(group.z) * (GROUP / LANES / across) + wave / across) * NT;
  if (y0 + first >= a.h) return;
  const int column = lane >> 2, part = lane & 3;
  static const int MOST = MOST_TILES * MOST_ROWS;
  Sums acc[MOST];  // [row][tile of output channels]
  UNROLL for (int i = 0; i < NT * MT; ++i) acc[i] = no_sums();
#ifdef EMULATE
  [loop] for (int i = 0; i < NT * MT; ++i)
    [loop] for (int e = 0; e < HELD; ++e) {
      const int q = place(lane, e), row = first + i / NT, t = tile + i % NT;
      [loop] for (int r = 0; r < EIGHTS / 4 * TAPS; ++r) acc[i].v[e] += round_of(row, q / N, t, r, q % N, r / TAPS * 4, 0, r % TAPS);
      [loop] for (int r = 0; r < REST_ROUNDS; ++r) acc[i].v[e] += round_of(row, q / N, t, EIGHTS / 4 * TAPS + r, q % N, 4 * r, LEFT, 0);
    }
#else
#define ROUND(r, at)                                                                                              \
  {                                                                                                               \
    FactorB B[2 * MOST_TILES];                                                                                    \
    UNROLL for (int j = 0; j < NT; ++j) {                                                                         \
      const uint4 v = F_AT(((tile + j) * ROUNDS + (r)) * LANES + lane);                                           \
      B[2 * j] = filter(v.xy), B[2 * j + 1] = filter(v.zw);                                                       \
    }                                                                                                             \
    const int from = at;                                                                                          \
    UNROLL for (int m = 0; m < MT; ++m) {                                                                         \
      const uint4 upper = window[from + m * STRIDE * WIDE * PITCH], lower = window[from + (m * WIDE + 8) * STRIDE * PITCH]; \
      UNROLL for (int s = 0; s < 2; ++s) {                                                                        \
        const FactorA A = inputs(uint2(upper[2 * s], upper[2 * s + 1]), uint2(lower[2 * s], lower[2 * s + 1]));   \
        UNROLL for (int j = 0; j < NT; ++j) acc[m * NT + j] = MULTIPLY_ADD(A, B[2 * j + s], acc[m * NT + j]);     \
      }                                                                                                           \
    }                                                                                                             \
  }
  [loop] for (int g = 0; g < EIGHTS / 4; ++g)
    UNROLL for (int t = 0; t < TAPS; ++t) ROUND(g * TAPS + t, tap_at(first, column, tile, t) + g * 4 + part)
  // What is left of the channels: its rounds are made of 8 channels of four taps
  UNROLL for (int r = 0; r < REST_ROUNDS; ++r) {
    const int unit = min(4 * r + part, TAPS * LEFT - 1), t = unit / max(LEFT, 1);
    ROUND(EIGHTS / 4 * TAPS + r, tap_at(first, column, tile, t) + EIGHTS / 4 * 4 + unit - t * LEFT)
  }
#endif

  UNROLL for (int i = 0; i < NT * MT; ++i) {
    const int k = (tile + i % NT) * N + part * 2, y = y0 + first + i / NT;  // the first of two channels
    const float2 bias = b[k >> 1];
    UNROLL for (int e = 0; e < 4; e += 2) {
      const int z = x0 + column + e * 4;
      if (y < a.h && z < a.w) {
        float2 v = float2(acc[i][e], acc[i][e + 1]) + bias;
#if MODE == HEAD
        const int at = a.base + ((y & 1) * 2 + (z & 1)) * a.plane + (y >> 1) * a.opitch + (z >> 1);
        o[(at * 16 + (k >> 4) * a.ocs + (k & 15)) >> 1] = half2(max(v, 0.2 * v));
#elif MODE == RES
        v += float2(halves(window[place_of(first + i / NT + 1, column + e * 4 + 1, tile + i % NT)][part]));
        const int chunk = k >> 4;
        o[((a.obase + y * a.opitch + z) * (NARROW_OUT != 0 && chunk == NARROW_OUT ? 8 : 16) + chunk * a.ocs + (k & 15)) >> 1] = half2(max(v, 0.2 * v));
#else
#if MODE == LAST
        const int parity = k >> 6, pixel = k >> 4 & 3, value = k & 15;  // flow 0-3, mask 4, features 8-15
#else
        const int parity = k / 24, c = k - parity * 24, pixel = c < 16 ? c >> 2 : c & 3, value = c < 16 ? c & 3 : c < 20 ? 4 : 6;
#endif
        const int py = 4 * y + 2 * (parity >> 1) + (pixel >> 1), px = 4 * z + 2 * (parity & 1) + (pixel & 1);
        if (value == 4) {
          one[a.level_at.w + py * a.level_pitch.y + px] = half(v.x);
          if (MODE == FLOW) one[a.level_at.w + py * a.level_pitch.y + px + 1] = half(v.y);
        } else if (value != 6) {
          o[((value < 4 ? a.level_at.x : value < 12 ? a.level_at.y : a.level_at.z) + (value & 3) + py * a.level_pitch.x + px * 4) >> 1] = half2(v);
        }
#endif
      }
    }
  }
}
