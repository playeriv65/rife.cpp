// The convolutions of conv.slang (16 x 16 x 16 matrix step, one launch per layer) for networks in 8 bit: maps and filters hold codes, a sum becomes a code by
//   code = sum * scale + bias (+ residual * code of the same channel in the input), leaky ReLU, for maps of 8 bits rounded and clamped to +-127, else to +-32767
// Same tiles, taps and maps as there; MODE as there. What has 8 bits is told by
//   X   the input map: 8; 16: fp16; 24: what a block reads, 16 channels with 8 bits and 8 with fp16 in a buffer of their own (input8.slang)
//   F   the filter: 8, or 16: fp16 (`entry.0`, `last`)
//   O   the output map: 8 or 16. LAST: flow and mask as values in fp16, the features for the next block with 8 bits
//   INTEGERS  map and filter both have 8 bits, and so has the matrix step (Device::integers); else it takes them as fp16. Its sums are exact in both cases
#include "common.slang"
ARGS(ConvArgs, 7);
#define LRELU 0
#define RES 1
#define LAST 2
#define FLOW 3
GROUP_CONSTANT(0, GROUP, 64);   // lanes of a group
[[vk::constant_id(1)]] const int NT = 1;
[[vk::constant_id(2)]] const int CHUNKS = 1;   // 16 input channels each
[[vk::constant_id(3)]] const int PLACES = 0;
[[vk::constant_id(4)]] const int TARGET = 0;   // the output map: 0 one map, 1 split by parity, 2 three copies, 3 one map with the rows of the input map
[[vk::constant_id(5)]] const int OUT24 = 0;    // 1: the output has 24 channels (and in MODE RES the input too), its second chunk 8 values per pixel
[[vk::constant_id(6)]] const int SPLIT = 1;    // waves that share the steps of a tile
GROUP_CONSTANT(7, SUMS, 1);
#include "matrix.slang"
#if X == 16
typedef half In;
#else
typedef int8_t In;
#endif
#if F == 16
typedef half Weight;
#else
typedef int8_t Weight;
#endif
#if O == 16
typedef half Out;
#else
typedef int8_t Out;
#endif
BIND(0) StructuredBuffer<In> x;
BIND(1) StructuredBuffer<Weight> f;    // [N output channels][tap][16 input channels][output channel][input channel]
BIND(2) StructuredBuffer<float4> b;    // [output channel] scale, bias, residual, 0
BIND(3) StructuredBuffer<half> x16;    // X == 24: its second chunk, 8 values per pixel
#if MODE == LAST || MODE == FLOW
BIND(4) RWStructuredBuffer<half> o;    // the memory of the level: flow and mask
BIND(5) RWStructuredBuffer<int8_t> o8;  // the same: features
#else
BIND(4) RWStructuredBuffer<Out> o;
#if MODE == RES
BIND(5) StructuredBuffer<In> r;        // the same buffer as x
#endif
#endif

#ifdef INTEGERS
#ifdef EMULATE
#undef INTEGERS
#endif
#endif
#ifdef INTEGERS
typedef int Total;
#else
typedef Sum Total;
#endif
groupshared Total shared_sums[SUMS];

#define PER_PIXEL(c) ((c) == 1 && CHUNKS == 2 ? a.ps1 : 16)  // in the second chunk of 24 channels a load takes values of the next pixel too: times zero
#define IN_CHUNK(c) (pixel * PER_PIXEL(c) + (c) * a.cs)

int off(int t) { return a.off[t >> 2][t & 3]; }
int row_of(int p) { return int((float(p) + 0.5) * a.inv_pitch); }  // p / pitch, exact for p < 2^20
int output_pixel(int px, int py) {
  if (TARGET == 1) return a.obase + ((py & 1) * 2 + (px & 1)) * a.oplane + (py >> 1) * a.opitch + (px >> 1);
  return a.obase + py * a.opitch + px;
}
int8_t code8(float v) { return int8_t(clamp(floor(v + 0.5), -127.0, 127.0)); }
#if O == 16
half stored(float v) { return half(clamp(v, -32767.0, 32767.0)); }  // else a value that the calibration has not seen becomes infinite
#else
int8_t stored(float v) { return code8(v); }
#endif

#ifdef INTEGERS
typealias Totals = CoopMat<int, MemoryScope.Subgroup, M, N, CoopMatMatrixUse.MatrixAccumulator>;
Totals no_totals() { return Totals(int(0)); }
#else
typealias Totals = Sums;
Totals no_totals() { return no_sums(); }
#endif
#ifndef EMULATE
typealias A8 = CoopMat<int8_t, MemoryScope.Subgroup, M, 16, CoopMatMatrixUse.MatrixA>;
typealias B8 = CoopMat<int8_t, MemoryScope.Subgroup, 16, N, CoopMatMatrixUse.MatrixB>;
#ifdef INTEGERS
typealias Left = A8;
typealias Right = B8;
#define TIMES(a_, b_, c_) coopMatMulAdd<int, false>(a_, b_, c_)
#else
typealias Left = FactorA;
typealias Right = FactorB;
#define TIMES(a_, b_, c_) MULTIPLY_ADD(a_, b_, c_)
#endif
[ForceInline] Left map_tile(int pixel, int c) {
#if X == 16
  return LOAD_A(x, IN_CHUNK(c), PER_PIXEL(c));
#else
#if X == 24
  if (c == 1) return LOAD_A(x16, pixel * 8, 8);
#endif
  return Left(A8.Load<CoopMatMatrixLayout.RowMajor>(x, uint(IN_CHUNK(c)), uint(PER_PIXEL(c))));
#endif
}
[ForceInline] Right filter_tile(int at) {
#if F == 16
  return LOAD_B(f, at);
#else
  return Right(B8.Load<CoopMatMatrixLayout.ColumnMajor>(f, uint(at), 16u));
#endif
}
#endif

[shader("compute")]
[numthreads(GROUP, 1, 1)]
#ifdef EMULATE
void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
  const int lane = int(index) % LANES, wave = int(index) / LANES;
#else
void main(uint3 group : SV_GroupID) {
  const int lane = int(WaveGetLaneIndex()), wave = int(WaveGetWaveIndex());
#endif
  const int part = wave % SPLIT, mt = int(group.x) * (GROUP / LANES / SPLIT) + wave / SPLIT, nt = int(group.y) * NT;
  if (SPLIT == 1 && mt >= a.mtiles) return;
  const int first = mt * M;
#if MODE == FLOW
  const int tap0 = nt * N / 32 * 4;
#else
  const int tap0 = a.taps == 4 ? nt * N / 64 * 4 : 0;
#endif
  Totals acc[4];  // NT of them
  UNROLL for (int j = 0; j < NT; ++j) acc[j] = no_totals();
  const int steps = a.taps * CHUNKS;
#ifdef EMULATE
  [loop] for (int s = part; s < steps; s += SPLIT)
    [loop] for (int j = 0; j < NT; ++j) {
      const int c = s % CHUNKS, pixel = a.base + first + off(tap0 + s / CHUNKS), filter_at = ((nt + j) * steps + s) * N * 16;
#if X == 24
      if (c == 1) {
        STEP(acc[j], x16, pixel * 8, 8, f, filter_at)
        continue;
      }
#endif
      STEP(acc[j], x, IN_CHUNK(c), PER_PIXEL(c), f, filter_at)
    }
#else
  // As in conv.slang: the loads of several steps are issued together
  if (SPLIT == 1) {
    static const int BATCH = 4;
    [loop] for (int t = 0; t < a.taps; ++t) {
      const int pixel = a.base + first + off(tap0 + t), filter_at = (nt * a.taps + t) * CHUNKS * N * 16;
      UNROLL for (int c0 = 0; c0 < CHUNKS; c0 += BATCH) {
        Left A[BATCH];
        Right B[BATCH * 4];
        UNROLL for (int c = 0; c < BATCH; ++c)
          if (c0 + c < CHUNKS) {
            A[c] = map_tile(pixel, c0 + c);
            UNROLL for (int j = 0; j < NT; ++j) B[c * 4 + j] = filter_tile(filter_at + (j * steps + c0 + c) * N * 16);
          }
        UNROLL for (int c = 0; c < BATCH; ++c)
          if (c0 + c < CHUNKS)
            UNROLL for (int j = 0; j < NT; ++j) acc[j] = TIMES(A[c], B[c * 4 + j], acc[j]);
      }
    }
  } else {
    [loop] for (int s = part; s < steps; s += SPLIT * 2) {
      Left A[2];
      Right B[8];
      UNROLL for (int b = 0; b < 2; ++b) {
        const int i = min(s + b * SPLIT, steps - 1);
        A[b] = map_tile(a.base + first + off(tap0 + i / CHUNKS), i % CHUNKS);
        UNROLL for (int j = 0; j < NT; ++j) B[b * 4 + j] = filter_tile(((nt + j) * steps + i) * N * 16);
      }
      UNROLL for (int j = 0; j < NT; ++j) acc[j] = TIMES(A[0], B[j], acc[j]);
      if (s + SPLIT < steps)
        UNROLL for (int j = 0; j < NT; ++j) acc[j] = TIMES(A[1], B[4 + j], acc[j]);
    }
  }
#endif

  Total sum[4][HELD];
  if (SPLIT > 1) {
    UNROLL for (int j = 0; j < NT; ++j)
      UNROLL for (int e = 0; e < HELD; ++e) shared_sums[((wave * NT + j) * LANES + lane) * HELD + e] = acc[j][e];
    GroupMemoryBarrierWithGroupSync();
    if (part > 0 || mt >= a.mtiles) return;
  }
  UNROLL for (int j = 0; j < NT; ++j)
    UNROLL for (int e = 0; e < HELD; ++e) {
      sum[j][e] = acc[j][e];
      UNROLL for (int q = 1; q < SPLIT; ++q) sum[j][e] += shared_sums[(((wave / SPLIT * SPLIT + q) * NT + j) * LANES + lane) * HELD + e];
    }
  // As in conv.slang: which sums the lane holds
  const int q0 = place(lane, 0), row0 = q0 / N, ch0 = q0 % N;
#define ROW(e) (place(0, e) / N)
#define CH(e) (place(0, e) % N)
#define OUT_VALUES(tile) (OUT24 != 0 && (tile) == 1 ? 8 : 16)
#if MODE == RES
  float res[4][HELD];  // all loads before the arithmetic: one wait for memory
  UNROLL for (int j = 0; j < NT; ++j)
    UNROLL for (int e = 0; e < HELD; ++e) {
      const int channel = (nt + j) * N + ch0 + CH(e);
      res[j][e] = float(r[(a.base + off(4) + first + row0 + ROW(e)) * OUT_VALUES(nt + j) + (channel >> 4) * a.cs + (channel & 15)]);
    }
#endif
  int px[HELD], py[HELD];
  UNROLL for (int e = 0; e < HELD; ++e) {
    const int p = first + row0 + ROW(e);
    py[e] = row_of(p);
    px[e] = p - py[e] * a.pitch;
  }
  UNROLL for (int j = 0; j < NT; ++j) {
    UNROLL for (int e = 0; e < HELD; ++e) {
      const int channel = (nt + j) * N + ch0 + CH(e);  // of the layer
      const bool inside = px[e] < a.w && py[e] < a.h;
      const float4 s = b[channel];
      float v = float(sum[j][e]) * s.x + s.y;
#if MODE == LAST || MODE == FLOW
#if MODE == LAST  // [parity][pixel of the 2 x 2] 16 values: flow 0-3, mask 4, features 8-15
      const int value = channel & 15, dy = 2 * (channel >> 7) + (channel >> 5 & 1), dx = 2 * (channel >> 6 & 1) + (channel >> 4 & 1);
#else             // [parity][row of the 2 x 2][two pixels] 8 values: flow 0-3, mask 4
      const int value = channel & 7, dy = 2 * (channel >> 6) + (channel >> 4 & 1), dx = 2 * (channel >> 5 & 1) + (channel >> 3 & 1);
#endif
      const int y4 = 4 * py[e] + dy, x4 = 4 * px[e] + dx;
      if (inside && value < 5) o[value == 4 ? a.level_at.w + y4 * a.level_pitch.y + x4 : a.level_at.x + (value & 3) + y4 * a.level_pitch.x + x4 * 4] = half(v);
      if (inside && value > 7) o8[(value < 12 ? a.level_at.y : a.level_at.z) + (value & 3) + y4 * a.feature_pitch + x4 * 4] = code8(v);
#else
#if MODE == RES
      v += res[j][e] * s.z;
#endif
      const Out w = stored(max(v, 0.2 * v));
      const int in_chunk = (channel >> 4) * a.ocs + (channel & 15);
      if (TARGET == 2) {
        if (!inside) continue;
        const int q = (a.obase + py[e] * a.opitch + px[e]) * 16 + in_chunk;
        o[q] = px[e] < a.w - a.ocopies ? w : Out(0);
        o[q + a.oplane * 16] = w;
        o[q + 2 * a.oplane * 16] = px[e] < a.ocopies ? Out(0) : w;
      } else {  // pixels behind the end of a row are its margin, in the output too: zero
        const int pixel = TARGET == 3 ? a.obase + first + row0 + ROW(e) : output_pixel(px[e], py[e]);
        const int per = OUT_VALUES(nt + j);
        if (OUT24 == 0 || (channel & 15) < per) o[pixel * per + in_chunk] = inside ? w : Out(0);
      }
#endif
    }
  }
}
