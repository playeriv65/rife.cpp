// The convolution of plain.slang (LRELU and RES) in many shapes, for `bench --search`: the same maps, filters, arguments and results, so each may stand in for
// it.
//   P    rows of pixels that a lane computes            CO     output channels: 4, 8 or 16
//   SUM  0 fma, 1 multiply and add, 2 sums in fp32, 3 everything in fp32 (with NO_FP16)
//   TEXELS  map and filter are images over their buffers, as in plain.slang
//   HALVES  the buffers hold vectors of four fp16 values, not of four words
#define CONSTANT_FILTER  // Slang unrolls: Arm's compiler for the Mali-G68 would leave the inner loops
#include "common.slang"
ARGS(ConvArgs, 7);
#define G (CO / 4)
[[vk::constant_id(0)]] const int CHUNKS = 1;  // 8 input channels each
GROUP_CONSTANT(1, GROUP, 128);                // TILES * PARTS * OUTS
[[vk::constant_id(2)]] const int TILES = 32;  // pixels in a row per group; P rows
[[vk::constant_id(3)]] const int PARTS = 1;   // lanes that share a sum
[[vk::constant_id(4)]] const int OUTS = 1;    // tiles of CO output channels per group
[[vk::constant_id(5)]] const int ROWS = 0;    // 1: the three taps of a column share what they load. The taps are neighbours, PARTS is 1
GROUP_CONSTANT(6, SUMS, 1024);
[[vk::constant_id(7)]] const int RESIDUAL = 0;
[[vk::constant_id(8)]] const int CHUNKS_LAST = 0;  // 1: all taps of a chunk one after the other, else all chunks of a tap

#if SUM == 3
typedef float4 V;
#else
typedef half4 V;
#endif
#if SUM == 2
typealias Acc = float4;
#else
typealias Acc = V;
#endif
#ifdef TEXELS
BIND(0) Packed x;
BIND(1) Packed f;
#define TEXEL_x(i) x.Load(int3((i) & 0xffff, (i) >> 16, 0))
#define TEXEL_f(i) f.Load(int3((i) % FILTER_TEXELS, (i) / FILTER_TEXELS, 0))
#define PAIR(from, i, a, b)           \
  {                                   \
    const uint4 r_ = TEXEL_##from(i); \
    a = V(unpack4(r_.xy));            \
    b = V(unpack4(r_.zw));            \
  }
#elif defined(HALVES)
BIND(0) StructuredBuffer<half4> x;
BIND(1) StructuredBuffer<half4> f;
#define PAIR(from, i, a, b) \
  {                         \
    a = from[2 * (i)];      \
    b = from[2 * (i) + 1];  \
  }
#else
BIND(0) StructuredBuffer<uint4> x;
BIND(1) StructuredBuffer<uint4> f;
#define PAIR(from, i, a, b)   \
  {                           \
    const uint4 r_ = from[i]; \
    a = V(unpack4(r_.xy));    \
    b = V(unpack4(r_.zw));    \
  }
#endif
BIND(2) StructuredBuffer<float4> b;
#if CO == 4
BIND(3) RWStructuredBuffer<uint2> o;
#else
BIND(3) RWStructuredBuffer<uint4> o;
#endif
groupshared Acc shared_sums[SUMS];

#if SUM == 1
#define STEP(s, v, w) s += Acc(v) * Acc(w)
#else
#define STEP(s, v, w) s = fma(Acc(v), Acc(w), s)
#endif
#define ADD_UP(row)                                                                                                                           \
  UNROLL for (int i = 0; i < 2; ++i) UNROLL for (int k = 0; k < 4; ++k) UNROLL for (int p = 0; p < P; ++p) UNROLL for (int g = 0; g < G; ++g) \
      STEP(s[p][g], v[p + (row)][i][k], w[i][g][k]);

int tap_at(int t) {
  const int c = t % 3, r = t / 3;
  return (c == 0 ? a.off[0].x : c == 2 ? a.off[0].y : 0) + (r == 0 ? a.off[0].z : r == 2 ? a.off[0].w : 0);
}

[shader("compute")][numthreads(GROUP, 1, 1)] void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
  const int lane = int(index) % TILES, part = PARTS == 1 ? 0 : int(index) / TILES % PARTS, out = OUTS == 1 ? 0 : int(index) / (TILES * PARTS);
  const int tile = int(group.z) * OUTS + out, px = int(group.x) * TILES + lane, py = int(group.y) * P, steps = a.taps * CHUNKS;
  const bool inside = px < a.w && tile * CO < a.cout;
  // plain.slang's filter: [8 output channels][tap][chunk][4 input channels][4 output channels][input channel][output channel]
  int filter_at[G];
  UNROLL for (int g = 0; g < G; ++g) {
    const int four = min(tile * G + g, a.cout / 4 - 1);
    filter_at[g] = (four >> 1) * steps * 8 + (four & 1) * 2;
  }
#define LOAD_FILTER(q)                                                                                        \
  UNROLL for (int i = 0; i < 2; ++i) UNROLL for (int g = 0; g < G; ++g) UNROLL for (int k = 0; k < 4; k += 2) \
      PAIR(f, filter_at[g] + (q) * 8 + i * 4 + k / 2, w[i][g][k], w[i][g][k + 1])
  Acc s[P][G];
  UNROLL for (int p = 0; p < P; ++p) UNROLL for (int g = 0; g < G; ++g) s[p][g] = Acc(0);
  if (inside && ROWS != 0) {
    [loop] for (int q = 0; q < CHUNKS * 3; ++q) {
      const int column = q % 3, chunk = q / 3, at = a.base + (py - 1) * a.pitch + px + column - 1 + chunk * a.cs;
      V v[P + 2][2], w[2][G][4];
      UNROLL for (int r = 0; r < P + 2; ++r) PAIR(x, at + min(r, a.h + 1 - py) * a.pitch, v[r][0], v[r][1]) UNROLL for (int row = 0; row < 3; ++row) {
        LOAD_FILTER((row * 3 + column) * CHUNKS + chunk)
        ADD_UP(row)
      }
    }
  } else if (inside) {
    const int end = (part + 1) * steps / PARTS;
    [loop] for (int q = part * steps / PARTS; q < end; ++q) {
      const int tap = CHUNKS_LAST != 0 ? q % a.taps : q / CHUNKS, chunk = CHUNKS_LAST != 0 ? q / a.taps : q % CHUNKS;
      const int at = a.base + px + tap_at(tap) + chunk * a.cs;
      V v[P][2], w[2][G][4];
      UNROLL for (int p = 0; p < P; ++p) PAIR(x, at + min(py + p, a.h - 1) * a.pitch, v[p][0], v[p][1]) LOAD_FILTER(tap * CHUNKS + chunk) ADD_UP(0)
    }
  }
  if (PARTS > 1) {
    UNROLL for (int p = 0; p < P; ++p) UNROLL for (int g = 0; g < G; ++g) shared_sums[(((out * PARTS + part) * P + p) * G + g) * TILES + lane] = s[p][g];
    wait_for_group();
  }
  if (!inside) return;
  // Each lane that shared the sums stores some of the rows; with more lanes than rows the others have nothing left to do
  [loop] for (int p = part; p < P; p += PARTS) {
    if (py + p >= a.h) break;
    const int row = py + p,
              to = a.oplane > 0 ? a.obase + ((row & 1) * 2 + (px & 1)) * a.oplane + (row >> 1) * a.opitch + (px >> 1) : a.obase + row * a.opitch + px;
    float4 all[G];
    UNROLL for (int g = 0; g < G; ++g) {
      all[g] = b[min(tile * G + g, a.cout / 4 - 1)];
      if (PARTS == 1) {
        UNROLL for (int n = 0; n < P; ++n) if (n == p) all[g] += float4(s[n][g]);
      } else {
        [loop] for (int q = 0; q < PARTS; ++q) all[g] += float4(shared_sums[(((out * PARTS + q) * P + p) * G + g) * TILES + lane]);
      }
    }
#if CO == 4
    const int at = to + (tile >> 1) * a.ocs;
    if (RESIDUAL != 0) {
      V r[2];
      PAIR(x, a.base + row * a.pitch + px + (tile >> 1) * a.cs, r[0], r[1])
      all[0] += float4((tile & 1) == 0 ? r[0] : r[1]);
    }
    o[2 * at + (tile & 1)] = pack8(half4(lrelu(all[0])), half4(0)).xy;
#else
    UNROLL for (int c = 0; c < CO / 8; ++c) {
      const int chunk = tile * (CO / 8) + c;
      if (chunk * 8 < a.cout) {
        if (RESIDUAL != 0) {
          V r[2];
          PAIR(x, a.base + row * a.pitch + px + chunk * a.cs, r[0], r[1])
          all[2 * c] += float4(r[0]);
          all[2 * c + 1] += float4(r[1]);
        }
        o[to + chunk * a.ocs] = pack8(half4(lrelu(all[2 * c])), half4(lrelu(all[2 * c + 1])));
      }
    }
#endif
  }
}
