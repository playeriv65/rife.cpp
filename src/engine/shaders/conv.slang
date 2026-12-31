// Convolution of a conv map with matrix steps. A wave computes M consecutive pixels times NT tiles of N output channels from the same input; every tap
// and every K input channels are one step; with ROWS (matrix.slang) the last 8 may be a smaller one. MODE:
//   LRELU  3x3, bias, leaky ReLU. Stride 2 and dilation are only offsets of the taps.
//   RES    the same plus the input pixel (ResConv; its beta is folded into the filter)
//   LAST   lastconv: transposed 4x4 stride 2 + PixelShuffle 2 = 4 x 4 level pixels per cell, 16 values each: flow 0-3, mask 4, features 8-15. The 2 x 2
//          pixels of one parity share their 2 x 2 taps.
//   FLOW   lastconv of the last block (not M = 64): only flow and mask. 8 output channels are a level pixel: flow 0-3, mask 4.
//   CELL   the same from a plain 3x3 convolution: one level pixel per pixel, flow 0-3 and mask 4
// A small map has fewer waves than the GPU has compute units, and one wave has up to 108 steps. Then the steps are split over `parts` waves (STAGE
// PARTIAL), which store their sums, and a second launch (STAGE SUM) adds them up. STAGE WHOLE does everything in one launch. Not with M = 64: SPLIT waves
// of a group share the steps of a tile, each takes every SPLIT-th, and the first one adds up the sums from group memory.
#if MODE >= 2 && M != 64
#define MATRIX_LEVEL
#endif
#include "common.slang"
ARGS(MatrixArgs, 6);
#define WHOLE 0
#define PARTIAL 1
#define SUM 2
#ifndef AHEAD
#define AHEAD 1
#endif
GROUP_CONSTANT(0, GROUP, 64);   // lanes of a group
[[vk::constant_id(1)]] const int NT = 1;
[[vk::constant_id(2)]] const int PARTS = 1;    // of the input channels, K each
#ifdef ROWS
[[vk::constant_id(3)]] const int FILTER_ROWS = 0;
#else
[[vk::constant_id(3)]] const int PLACES = 0;
#endif
[[vk::constant_id(5)]] const int OUT24 = 0;    // 1: the output has 24 channels (and in MODE RES the input too), its second chunk 8 values per pixel; ROWS: number of that chunk
GROUP_CONSTANT(7, SUMS, 1);                    // SPLIT > 1: the sums of a group
#ifdef ROWS
[[vk::constant_id(8)]] const int REST = 0;     // 1: behind PARTS steps of 16 input channels one of 8
static const int NARROW = OUT24;               // the chunk of the output that has 8 values per pixel
#else
static const int NARROW = 1;
#endif
#include "matrix.slang"
#include "conv_map.slang"
#if defined(ROWS) && (MODE == LRELU || MODE == RES)  // the values of two channels in one piece
typedef half2 Values;
typedef float2 Floats;
static const int TOGETHER = 2;
#define VALUES_AT(i) ((i) >> 1)
#define FLOATS(v, i) float2((v)[i], (v)[(i) + 1])
#else
typedef half Values;
typedef float Floats;
static const int TOGETHER = 1;
#define VALUES_AT(i) (i)
#define FLOATS(v, i) (v)[i]
#endif
BIND(0) StructuredBuffer<half> x;
#if STAGE != SUM
BIND(1) StructuredBuffer<half> f;  // [N output channels][tap][K input channels] and IN_B
#endif
#if STAGE == PARTIAL
BIND(2) RWStructuredBuffer<Sum> sums;  // [part][M pixels][N channels][pixel][channel]
#else
#if M == 64
BIND(2) StructuredBuffer<half4> b;
#else
BIND(2) StructuredBuffer<float> b;
#endif
#if STAGE == SUM
BIND(1) StructuredBuffer<vector<Sum, 4>> sums;
#endif
#if MODE == LAST && M == 64
BIND(3) [format("rgba16f")] WTexture2D<float4> flow;
BIND(4) [format("r16f")] WTexture2D<float> mask_map;
BIND(5) [format("rgba16f")] WTexture2D<float4> g0;
BIND(6) [format("rgba16f")] WTexture2D<float4> g1;
#elif M == 64
BIND(3) RWStructuredBuffer<uint4> o;
#else
BIND(3) RWStructuredBuffer<Values> o;  // LAST: the memory of the four images
#endif
#if MODE == RES
#if M == 64
BIND(0) StructuredBuffer<half4> r;  // the same buffer as x
#else
BIND(0) StructuredBuffer<Values> r;
#endif
#endif
#endif

#if M != 64
groupshared float shared_sums[SUMS];  // [tile of pixels][wave][tile of channels][lane][of those that it holds]
#endif

#if STAGE != PARTIAL
#if M == 64
#if MODE == LAST
void level_pixel(int px, int py, int parity, int j, float4 fl, float4 ma, float4 ga, float4 gb) {
  const uint2 q = uint2(4 * px + 2 * (parity & 1) + (j & 1), 4 * py + 2 * (parity >> 1) + (j >> 1));
  flow.Store(q, fl);
  mask_map.Store(q, ma.x);
  g0.Store(q, ga);
  g1.Store(q, gb);
}
#else
void store8(int at, int px, int p, int n, float4 u, float4 v) {  // channels n .. n + 7 of an output pixel; p: the pixel in the input map
#if MODE == RES
  const int q = ((a.base + off(4) + p) * a.ps1 + (n >> 4) * INPUT_CS + (n & 15)) >> 2;  // the centre tap
  u += float4(r[q]);
  v += float4(r[q + 1]);
#endif
  const uint4 w = pack8(lrelu(half4(u)), lrelu(half4(v)));
  const int k = n;
  if (TARGET != 2) {
    o[(at * a.map.stride + k) >> 3] = w;
  } else {
    o[(at * a.map.stride + k) >> 3] = px < a.w - a.map.ocopies ? w : uint4(0);
    o[((at + a.map.oplane) * a.map.stride + k) >> 3] = w;
    o[((at + 2 * a.map.oplane) * a.map.stride + k) >> 3] = px < a.map.ocopies ? uint4(0) : w;
  }
}
#endif
#endif
#endif

[shader("compute")]
[numthreads(GROUP, 1, 1)]
#if M == 64
void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
  const int lane = int(index), mt = int(group.x), nt = int(group.y);  // one wave per group
#elif defined(EMULATE)
void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
  const int lane = int(index) % LANES, wave = int(index) / LANES;
#else
void main(uint3 group : SV_GroupID) {
  const int lane = int(WaveGetLaneIndex()), wave = int(WaveGetWaveIndex());
#endif
#if M != 64
  const int part = wave % SPLIT, mt = int(group.x) * (GROUP / LANES / SPLIT) + wave / SPLIT, nt = int(group.y) * NT;
#endif
  const int first = mt * M;
#if STAGE != SUM
#if M == 64
  if (mt >= a.mtiles) return;
#else
  if (SPLIT == 1 && mt >= a.mtiles) return;
#endif
  const int tap0 = FIRST_TAP(nt);
#if M == 64
  Sums acc = no_sums();
  const int part = int(group.z), steps = a.taps * ((a.ps1 + 15) >> 4), to = (part + 1) * steps / a.map.parts;
#define IN_AT(i) ((a.base + first + off(tap0 + (i) / ((a.ps1 + 15) >> 4))) * a.ps1 + (i) % ((a.ps1 + 15) >> 4) * INPUT_CS)
#define FILTER_AT(i) ((nt * steps + (i)) * N * 16)
  int s = part * steps / a.map.parts;
  // There is at least one step (Network::matrix gives no part less). Asking behind it spares one driver's compiler a loop that it refuses.
  // AHEAD == 2: the loads of two steps are issued together, against waiting for memory at every step; it needs more registers, so fewer waves run at a
  // time. Kernels with few waves gain from it. (Loads that cross an iteration make Adreno's compiler fail.) Of an odd number of steps the last pair has one:
  // a loop of its own for that would be a third step in the code, and Adreno's compiler takes 0.3 s for each. A LAST has four taps, so an even number
#if AHEAD == 2 && !defined(EMULATE)
  [loop] do {
    const int next = MODE == LAST ? s + 1 : min(s + 1, to - 1);
    const FactorA A0 = LOAD_A(x, IN_AT(s), a.ps1);
    const FactorB B0 = LOAD_B(f, FILTER_AT(s));
    const FactorA A1 = LOAD_A(x, IN_AT(next), a.ps1);
    const FactorB B1 = LOAD_B(f, FILTER_AT(next));
    acc = MULTIPLY_ADD(A0, B0, acc);
    if (MODE == LAST || next > s) acc = MULTIPLY_ADD(A1, B1, acc);
    s += 2;
  } while (s < to);
#else
  [loop] do STEP(acc, x, IN_AT(s), a.ps1, f, FILTER_AT(s)) while (++s < to);
#endif
#if STAGE == PARTIAL
  const int at = ((part * a.mtiles + mt) * ((a.map.cout + 63) >> 6) + nt) * M * N;
#ifdef EMULATE
  [loop] for (int e = 0; e < HELD; ++e) sums[at + place(lane, e)] = acc[e];
#else
  acc.Store<CoopMatMatrixLayout.RowMajor>(sums, uint(at), uint(N));
#endif
#endif

#else
#ifdef ROWS
  static const int TILES = MOST_TILES;  // of NT
#else
  static const int TILES = 4;
#endif
  Sums acc[TILES];
  UNROLL for (int j = 0; j < NT; ++j) acc[j] = no_sums();
#ifdef ROWS  // the step of 8 reads the chunk that has 8 values per pixel. Filter of a tile: [tap][16 channels], then [tap][8 channels]
#define PER_PIXEL(c) 16
  const int TILE_VALUES = a.taps * (PARTS * 16 + 8) * N;  // with a step of 8
#define WITH_REST(there, otherwise) (REST != 0 ? there : otherwise)  // two forms of one address: each is the faster one on A40 or L40S
#define REST_FILTER(tile, t) ((tile) * TILE_VALUES + (a.taps * PARTS * 16 + (t) * 8) * N)
#define REST_AT(t) ((a.base + first + off(tap0 + (t))) * a.ps1 + PARTS * INPUT_CS)
#define REST_A(t) InputsA<8>.Load<CoopMatMatrixLayout.RowMajor>(x, uint(REST_AT(t)), uint(a.ps1))
#define REST_B(j, t) load_b<8>(f, REST_FILTER(nt + (j), t))
#else
#define PER_PIXEL(c) ((c) == 1 && PARTS == 2 ? a.ps1 : 16)
#define WITH_REST(there, otherwise) (otherwise)
#endif
#define FILTER_AT(tile, s) WITH_REST((tile) * TILE_VALUES + (s) * N * K, ((tile) * steps + (s)) * N * K)
#define FILTER_HERE(t) WITH_REST(nt * TILE_VALUES + t * PARTS * N * K, (nt * a.taps + t) * PARTS * N * K)
#define FILTER_THERE(j, s) WITH_REST((j) * TILE_VALUES + (s) * N * K, (j * a.taps * PARTS + s) * N * K)
#define IN_CHUNK(c) (pixel * PER_PIXEL(c) + (c) * INPUT_CS)
#ifdef ROWS
  static const int steps = (MODE == RES || MODE == LRELU || MODE == CELL ? 9 : 4) * PARTS;
#else
  const int steps = a.taps * PARTS;
#endif
#ifdef EMULATE
  [loop] for (int s = part; s < steps; s += SPLIT)
    [loop] for (int j = 0; j < NT; ++j) {
      const int c = s % PARTS, pixel = a.base + first + off(tap0 + s / PARTS);
      STEP(acc[j], x, IN_CHUNK(c), PER_PIXEL(c), f, FILTER_AT(nt + j, s))
    }
#ifdef ROWS
  [loop] for (int t = SPLIT - 1 - part; t < a.taps * REST; t += SPLIT)
    [loop] for (int j = 0; j < NT; ++j) STEP_OF(8, acc[j], x, REST_AT(t), a.ps1, f, REST_FILTER(nt + j, t))
#endif
#else
  // The loads of up to four steps, and of that of 8 input channels, are issued together, of two where waves share a tile: a wave waits for memory once, not at
  // every step
  if (SPLIT == 1) {
    static const int BATCH = 4;
    [loop] for (int t = 0; t < a.taps; ++t) {
      const int pixel = a.base + first + off(tap0 + t), filter_at = FILTER_HERE(t);
#ifdef ROWS
      InputsA<8> rest_a;
      InputsB<8> rest_b[TILES];
      if (REST != 0) {
        rest_a = REST_A(t);
        UNROLL for (int j = 0; j < NT; ++j) rest_b[j] = REST_B(j, t);
      }
#endif
      UNROLL for (int c0 = 0; c0 < PARTS; c0 += BATCH) {
        FactorA A[BATCH];
        FactorB B[BATCH * TILES];
        UNROLL for (int c = 0; c < BATCH; ++c)
          if (c0 + c < PARTS) {
            A[c] = LOAD_A(x, IN_CHUNK(c0 + c), PER_PIXEL(c0 + c));
            UNROLL for (int j = 0; j < NT; ++j) B[c * TILES + j] = LOAD_B(f, filter_at + FILTER_THERE(j, c0 + c));
          }
        UNROLL for (int c = 0; c < BATCH; ++c)
          if (c0 + c < PARTS)
            UNROLL for (int j = 0; j < NT; ++j) acc[j] = MULTIPLY_ADD(A[c], B[c * TILES + j], acc[j]);
      }
#ifdef ROWS
      if (REST != 0)
        UNROLL for (int j = 0; j < NT; ++j) acc[j] = MULTIPLY_ADD(rest_a, rest_b[j], acc[j]);
#endif
    }
  } else {
#ifdef ROWS
    // A trip count independent of the wave lets the driver issue loads across iterations. The last pair is clamped below.
    UNROLL for (int offset = 0; offset < steps; offset += SPLIT * 2) {
      const int s = part + offset;
#else
    [loop] for (int s = part; s < steps; s += SPLIT * 2) {
#endif
      FactorA A[2];
      FactorB B[2 * TILES];
      UNROLL for (int b = 0; b < 2; ++b) {
        const int i = min(s + b * SPLIT, steps - 1), c = i % PARTS, pixel = a.base + first + off(tap0 + i / PARTS);
        A[b] = LOAD_A(x, IN_CHUNK(c), PER_PIXEL(c));
        UNROLL for (int j = 0; j < NT; ++j) B[b * TILES + j] = LOAD_B(f, FILTER_AT(nt + j, i));
      }
#ifdef ROWS  // the same; NVIDIA's compiler makes 10% faster code of this for block 0
      UNROLL for (int b = 0; b < 2; ++b)
        if (s + b * SPLIT < steps)
          UNROLL for (int j = 0; j < NT; ++j) acc[j] = MULTIPLY_ADD(A[b], B[b * TILES + j], acc[j]);
#else
      UNROLL for (int j = 0; j < NT; ++j) acc[j] = MULTIPLY_ADD(A[0], B[j], acc[j]);
      if (s + SPLIT < steps)
        UNROLL for (int j = 0; j < NT; ++j) acc[j] = MULTIPLY_ADD(A[1], B[TILES + j], acc[j]);
#endif
    }
#ifdef ROWS
    if (REST != 0)  // the last wave, which has the fewest of the others, begins
      [loop] for (int t = SPLIT - 1 - part; t < a.taps; t += SPLIT) {
        const InputsA<8> rest_a = REST_A(t);
        UNROLL for (int j = 0; j < NT; ++j) acc[j] = MULTIPLY_ADD(rest_a, REST_B(j, t), acc[j]);
      }
#endif
  }
#endif
#endif
#endif

#if STAGE == WHOLE && M == 64
  const int p = first + lane, py = row_of(p), px = p - py * a.pitch;
  if (px >= a.w || py >= a.h) return;  // margin
#define VALUE(e) float4(half4(acc[e], acc[(e) + 1], acc[(e) + 2], acc[(e) + 3]) + b[nt * 16 + (e) / 4])
#if MODE == LAST
  UNROLL for (int j = 0; j < 4; ++j) level_pixel(px, py, nt, j, VALUE(16 * j), VALUE(16 * j + 4), VALUE(16 * j + 8), VALUE(16 * j + 12));
#else
  const int at = output_pixel(px, py);
  UNROLL for (int e = 0; e < 64; e += 8)
    if (nt * 64 + e < a.map.cout) store8(at, px, p, nt * 64 + e, VALUE(e), VALUE(e + 4));
#endif

#elif STAGE == WHOLE
  float sum[TILES][HELD];
  const int own = wave / SPLIT * SPLIT;
  if (SPLIT > 1) {
    UNROLL for (int j = 0; j < NT; ++j)
      UNROLL for (int e = 0; e < HELD; ++e) shared_sums[((wave * NT + j) * LANES + lane) * HELD + e] = acc[j][e];
    GroupMemoryBarrierWithGroupSync();
    if (part > 0 || mt >= a.mtiles) return;
  }
  UNROLL for (int j = 0; j < NT; ++j)
    UNROLL for (int e = 0; e < HELD; ++e) {
      sum[j][e] = acc[j][e];
      UNROLL for (int q = 1; q < SPLIT; ++q) sum[j][e] += shared_sums[(((own + q) * NT + j) * LANES + lane) * HELD + e];
    }
  // The lane's sum e belongs to channel ch0 + CH(e) of pixel first + row0 + ROW(e): bits of `place` that come from the lane and from e do not overlap, and
  // what comes from e is known to the compiler. Maps have 16 values per pixel and chunk.
  const int q0 = place(lane, 0), row0 = q0 / N, ch0 = q0 % N;
#define ROW(e) (place(0, e) / N)
#define CH(e) (place(0, e) % N)
#if N == 16  // chunk of 16 channels that a tile belongs to, and where in it
#define CHUNK(tile) (tile)
#define IN_IT(tile) 0
#else
#define CHUNK(tile) ((tile) >> 1)
#define IN_IT(tile) (((tile) & 1) * 8)
#endif
#define OUT_VALUES(tile) (OUT24 != 0 && CHUNK(tile) == NARROW ? 8 : 16)
#if MODE == RES
  Values res[TILES][HELD];  // all loads before the arithmetic: one wait for memory
  UNROLL for (int j = 0; j < NT; ++j)
      UNROLL for (int e = 0; e < HELD; e += TOGETHER) res[j][e] = r[VALUES_AT((a.base + off(4) + first + row0) * OUT_VALUES(nt + j) + ch0 + IN_IT(nt + j) + CHUNK(nt + j) * INPUT_CS + ROW(e) * OUT_VALUES(nt + j) + CH(e))];
#endif
  int px[HELD], py[HELD];
  UNROLL for (int e = 0; e < HELD; ++e) {
    const int p = first + row0 + ROW(e);
    py[e] = row_of(p);
    px[e] = p - py[e] * a.pitch;
  }
  UNROLL for (int j = 0; j < NT; ++j) {
    const int tile = nt + j;
    UNROLL for (int e = 0; e < HELD; e += TOGETHER) {
      const int ch = ch0 + CH(e), k = IN_IT(tile) + ch;
      const bool inside = px[e] < a.w && py[e] < a.h;
      Floats v = FLOATS(sum[j], e) + FLOATS(b, tile * N + ch);
#if MODE == CELL
      if (inside && k < 5) o[k == 4 ? a.level.level_at.w + py[e] * a.level.level_pitch.y + px[e] : a.level.level_at.x + py[e] * a.level.level_pitch.x + px[e] * 4 + k] = half(v);
#elif MODE == LAST || MODE == FLOW
#if MODE == LAST
      const int value = k, g = CHUNK(tile);  // [parity][pixel of the 2 x 2]; flow 0-3, mask 4, features 8-15
#else
      const int value = ch & 7, g = (tile * N + ch) >> 3;
#endif
      const int y4 = 4 * py[e] + 2 * (g >> 3) + (g >> 1 & 1), x4 = 4 * px[e] + 2 * (g >> 2 & 1) + (g & 1);
      if (inside && (value < 5 || value > 7))
        o[value == 4 ? a.level.level_at.w + y4 * a.level.level_pitch.y + x4 : (value < 4 ? a.level.level_at.x : value < 12 ? a.level.level_at.y : a.level.level_at.z) + (value & 3) + y4 * a.level.level_pitch.x + x4 * 4] = half(v);
#else
#if MODE == RES
      v += Floats(res[j][e]);
#endif
      v = max(v, 0.2 * v);
      if (TARGET == 2) {
        if (!inside) continue;
        const int q = (a.map.obase + py[e] * a.map.opitch + px[e]) * 16 + CHUNK(tile) * a.map.stride + k;
        o[VALUES_AT(q)] = Values(px[e] < a.w - a.map.ocopies ? v : 0.0);
        o[VALUES_AT(q + a.map.oplane * 16)] = Values(v);
        o[VALUES_AT(q + 2 * a.map.oplane * 16)] = Values(px[e] < a.map.ocopies ? 0.0 : v);
      } else {  // pixels behind the end of a row are its margin, in the output too: zero
        const int per = OUT_VALUES(tile);
        const int q = TARGET == 3 ? (a.map.obase + first + row0) * per + ch0 + IN_IT(tile) + CHUNK(tile) * a.map.stride + ROW(e) * per + CH(e) : output_pixel(px[e], py[e]) * per + CHUNK(tile) * a.map.stride + k;
        if (OUT24 == 0 || k < per) o[VALUES_AT(q)] = inside ? Values(v) : Values(0);
      }
#endif
    }
  }

#elif STAGE == SUM
  // group.z: the 8 channels, or the level pixel, of a lane
  const int p = first + lane, py = row_of(p), px = p - py * a.pitch, z = int(group.z);
  if (px >= a.w || py >= a.h) return;
  static const int n = MODE == LAST ? 4 : 2;  // groups of four channels
  const int e = z * n;
  float4 v[4];
  UNROLL for (int i = 0; i < n; ++i) v[i] = float4(b[nt * 16 + e + i]);
  [loop] for (int q = 0; q < a.map.parts; ++q)
    UNROLL for (int i = 0; i < n; ++i) v[i] += float4(sums[(((q * a.mtiles + mt) * ((a.map.cout + 63) >> 6) + nt) * 64 + lane) * 16 + e + i]);
#if MODE == LAST
  level_pixel(px, py, nt, z, v[0], v[1], v[2], v[3]);
#else
  if (nt * 64 + z * 8 < a.map.cout) store8(output_pixel(px, py), px, p, nt * 64 + z * 8, v[0], v[1]);
#endif
#endif
}
