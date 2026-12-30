// Full-resolution block 4, first half: its input (24 channels per frame pixel, as in input.slang) and conv0.0 (3x3 stride 2, 24 -> 12) in one kernel.
// The input map would be 48 bytes per frame pixel, so it is not stored; and a lane per output pixel would compute every input pixel 2.25 times.
// Instead a lane owns the 2 x 2 frame pixels (2 c, 2 c + 1) and computes what they add to the four output pixels that see them: all of c (taps 1-2 in
// both directions), and one tap column, row and corner of the neighbours right, below and diagonal. Those three partial sums go through group memory. A
// group's first row and column only serve their neighbours.
//
// IMAGE_STEM: a first convolution whose 3x3 filter reads only the luma of both frames; the other 22 channels, which are smooth, come from every second pixel of both
// directions through a 1x1 filter. Then a lane puts the luma of its four pixels into group memory, and adds up the nine taps of its own output pixel.
//
// CONV_MAP: for matrix kernels behind it, a conv map split by parity in a buffer instead of a plane map.
// EIGHT: with CONV_MAP, a map of 16 codes of 8 bits per pixel; the filter makes codes of values.
// ROWS: 16 values per pixel in rows of a buffer (../vulkan/hexagon).
// INPUT_RGB: 28 channels, in the order of input.slang.
#define CONSTANT_FILTER
#include "common.slang"
ARGS(HeadArgs, 14);
[[vk::constant_id(0)]] const int FEATURE_STRIDE = 1;  // 2: features have half the width and height
[[vk::constant_id(1)]] const int FLOWS = 4;           // maps whose sum is the flow
OF_IMAGE float4 feature(Map t, float2 u) { return bilinear(t, FEATURE_STRIDE == 2 ? u * 0.5 : u); }  // at a place of the picture
#define SIDE 16
#ifdef INPUT_RGB
#define INPUTS 7  // groups of four
#else
#define INPUTS 6
#endif
#ifdef IMAGE_STEM
#ifdef PAIRS
typealias Pair = uint4;  // 2 x 4 channels, [input channel][output channel]
[ForceInline] half4 column(Pair m, int i) { return unpack4(i == 0 ? m.xy : m.zw); }
#else
typealias Pair = float4[2];
[ForceInline] Sum4 column(Pair m, int i) { return Sum4(m[i]); }
#endif
struct Filter { Pair images[9][3]; Quad maps[6][3]; BIAS(3); };  // [tap][output group], [input group][output group]
#else
struct Filter { Quad f[9][INPUTS][3]; BIAS(3); };  // [tap][input group][output group]
#endif
BIND(0) Map I0;  // luma
BIND(1) Map I1;
BIND(2) Map F0;
BIND(3) Map F1;
#if defined(CONV_MAP) || defined(ROWS)
BIND(4) RWStructuredBuffer<uint4> o;
#else
BIND(4) [format("rgba32ui")] WTexture2D<uint4> o;
#endif
BIND(5) UNIFORM(Filter) k;
BIND(6) Map mask_map;
BIND(7) Map g0;
BIND(8) Map g1;
BIND(9) Map flow0;
BIND(10) Map flow1;
BIND(11) Map flow2;
BIND(12) Map flow3;

#ifdef EIGHT
uint codes(half4 v) {
  const uint4 c = uint4(int4(clamp(floor(float4(v) + 0.5), -127.0, 127.0))) & 255u;
  return c.x | c.y << 8 | c.z << 16 | c.w << 24;
}
#endif
#ifdef IMAGE_STEM
groupshared half4 seen[SIDE * SIDE][2];  // rows of two pixels: luma of both frames for the left one, for the right one
#else
#ifdef NO_FP16  // group memory has no room for fp32
groupshared uint2 part[SIDE * SIDE][9];
#define PART(at, j) unpack4(part[at][j])
#else
groupshared half4 part[SIDE * SIDE][9];  // right, below, diagonal: 12 channels each
#define PART(at, j) part[at][j]
#endif
#endif

#ifdef INPUT_RGB
// What four channels of an input pixel add to four sums. As a call, which every driver puts in place itself: written out 189 times it makes the kernel ten times as
// large, and those for RGB 110 KB of the library
Sum4 with_inputs(Sum4 s, half4 v, int tap, int i, int j) {
  mad4(s, v, k.f[tap][i][j]);
  return s;
}
#define ADD_INPUTS(s, v, tap, i, j) s = with_inputs(s, v, tap, i, j)
#else
#define ADD_INPUTS(s, v, tap, i, j) mad4(s, v, k.f[tap][i][j])
#endif

float4 flow_at(float2 u) {
  float4 f = bilinear(flow0, u / a.sj[0]) * a.sj[0] + bilinear(flow1, u / a.sj[1]) * a.sj[1];
  if (FLOWS > 2) f = f + bilinear(flow2, u / a.sj[2]) * a.sj[2] + bilinear(flow3, u / a.sj[3]) * a.sj[3];
  return f;
}

[shader("compute")]
[numthreads(SIDE, SIDE, 1)]
void main(uint3 local : SV_GroupThreadID, uint3 group : SV_GroupID, uint at : SV_GroupIndex) {
  const int2 l = int2(local.xy), c = int2(group.xy) * (SIDE - 1) + l - 1 + int2(0, a.y0);
  const bool own = c.x >= 0 && c.y >= 0 && c.x < a.w && c.y < a.h;  // else zero padding
#ifdef IMAGE_STEM
  float4 d = 0;  // the flow at the pixel 2 c
  half4 rows[2] = {half4(0), half4(0)};
  if (own) {
    float4 f[4];
    float2 v[4];
    UNROLL for (int e = 0; e < 4; ++e) f[e] = flow_at(float2(2 * c + int2(e & 1, e >> 1)) + 0.5);
    UNROLL for (int e = 0; e < 4; ++e) v[e].x = bilinear(I0, float2(2 * c + int2(e & 1, e >> 1)) + 0.5 + f[e].xy).x;
    UNROLL for (int e = 0; e < 4; ++e) v[e].y = bilinear(I1, float2(2 * c + int2(e & 1, e >> 1)) + 0.5 + f[e].zw).x;
    rows[0] = half4(float4(v[0], v[1])), rows[1] = half4(float4(v[2], v[3]));
    d = f[0];
  }
  seen[at][0] = rows[0];
  seen[at][1] = rows[1];
  GroupMemoryBarrierWithGroupSync();
  if (l.x == 0 || l.y == 0 || !own) return;
  const float2 u = float2(2 * c) + 0.5, w = u / a.sj[3];
  const half4 x0 = half4(feature(F0, u + d.xy)), x1 = half4(feature(F1, u + d.zw)), y0 = half4(bilinear(g0, w)), y1 = half4(bilinear(g1, w)), f = half4(d);
  const half4 x[6] = {x0, x1, half4(half2(float2(a.tstep, bilinear(mask_map, w).x)), y0.xy), half4(y0.zw, y1.xy), half4(y1.zw, f.xy), half4(f.zw, 0, 0)};
  Sum4 s[3] = {BIAS_AT(0), BIAS_AT(1), BIAS_AT(2)};
  UNROLL for (int t = 0; t < 9; ++t) {
    const int2 e = int2(t % 3, t / 3) - 1;  // from the pixel 2 c: those at -1 belong to the cell to the left or above
    const half4 row = seen[int(at) - (e.x < 0 ? 1 : 0) - (e.y < 0 ? SIDE : 0)][e.y & 1];
    UNROLL for (int j = 0; j < 3; ++j) {
      s[j] = fma(Sum4((e.x & 1) == 0 ? row.x : row.z), column(k.images[t][j], 0), s[j]);
      s[j] = fma(Sum4((e.x & 1) == 0 ? row.y : row.w), column(k.images[t][j], 1), s[j]);
    }
  }
  UNROLL for (int i = 0; i < 6; ++i)
    UNROLL for (int j = 0; j < 3; ++j) mad4(s[j], x[i], k.maps[i][j]);
  const half4 v[3] = {half4(lrelu(s[0])), half4(lrelu(s[1])), half4(lrelu(s[2]))};
#else
  Sum4 s[4][3];
  UNROLL for (int q = 0; q < 4; ++q)
    UNROLL for (int j = 0; j < 3; ++j) s[q][j] = Sum4(0);
  if (own) {
    float4 d[4], p[4], q[4];
    UNROLL for (int e = 0; e < 4; ++e) d[e] = flow_at(float2(2 * c + int2(e & 1, e >> 1)) + 0.5);
    UNROLL for (int e = 0; e < 4; ++e) p[e] = feature(F0, float2(2 * c + int2(e & 1, e >> 1)) + 0.5 + d[e].xy);
    UNROLL for (int e = 0; e < 4; ++e) q[e] = feature(F1, float2(2 * c + int2(e & 1, e >> 1)) + 0.5 + d[e].zw);
    UNROLL for (int m = 0; m < 4; ++m) {
      const int2 e = int2(m & 1, m >> 1);
      const float2 u = float2(2 * c + e) + 0.5, v = u / a.sj[3];
      half4 x[INPUTS];
#ifdef INPUT_RGB
      const float3 p0 = bilinear(I0, u + d[m].xy).xyz, p1 = bilinear(I1, u + d[m].zw).xyz;
      x[0] = half4(float4(p0.x, p1.x, p[m].xy));
      x[6] = half4(float4(p0.yz, p1.yz));
#else
      x[0] = half4(float4(bilinear(I0, u + d[m].xy).x, bilinear(I1, u + d[m].zw).x, p[m].xy));
#endif
      x[1] = half4(float4(p[m].zw, q[m].xy));
      x[2] = half4(float4(q[m].zw, a.tstep, bilinear(mask_map, v).x));
      x[3] = half4(bilinear(g0, v));
      x[4] = half4(bilinear(g1, v));
      x[5] = half4(d[m]);
      // output pixel c + (r, below) sees this pixel as tap (1 + e.y - 2 below, 1 + e.x - 2 r)
      UNROLL for (int n = 0; n < 4; ++n) {
        const int2 t = 1 + e - 2 * int2(n & 1, n >> 1);
        if (t.x >= 0 && t.y >= 0)
          UNROLL for (int i = 0; i < INPUTS; ++i)
            UNROLL for (int j = 0; j < 3; ++j) ADD_INPUTS(s[n][j], x[i], t.y * 3 + t.x, i, j);
      }
    }
  }
  UNROLL for (int n = 0; n < 3; ++n)
    UNROLL for (int j = 0; j < 3; ++j) {
#ifdef NO_FP16
      part[at][n * 3 + j] = uint2(bits(s[n + 1][j].xy), bits(s[n + 1][j].zw));
#else
      part[at][n * 3 + j] = half4(s[n + 1][j]);
#endif
    }
  GroupMemoryBarrierWithGroupSync();
  if (l.x == 0 || l.y == 0 || !own) return;
  half4 v[3];
  UNROLL for (int j = 0; j < 3; ++j) v[j] = half4(lrelu(s[0][j] + Sum4(PART(at - 1, j)) + Sum4(PART(at - SIDE, 3 + j)) + Sum4(PART(at - SIDE - 1, 6 + j)) + BIAS_AT(j)));
#endif
#ifdef CONV_MAP
  const int out = ((c.y & 1) * 2 + (c.x & 1)) * a.plane + a.base + (c.y >> 1) * a.opitch + (c.x >> 1);
#ifdef EIGHT
  o[out] = uint4(codes(v[0]), codes(v[1]), codes(v[2]), 0);
#else
  const int at_out = a.next == 8 ? 2 * out : out;  // chunks of 16 channels, or of 8 (plain.slang)
  o[at_out] = pack8(v[0], v[1]);
  o[at_out + a.next / 8] = pack8(v[2], half4(0));
#endif
#elif defined(ROWS)
  const int out = (c.y * a.opitch + c.x) * 2;
  o[out] = pack8(v[0], v[1]);
  o[out + 1] = pack8(v[2], half4(0));
#else
  o.Store(uint2(c + 1), pack8(v[0], v[1]));
  o.Store(uint2(c + 1 + int2(a.opitch, 0)), pack8(v[2], half4(0)));
#endif
}
