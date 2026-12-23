// Full-resolution block 4, first half: its input (24 channels per frame pixel, as in input.slang) and conv0.0 (3x3 stride 2, 24 -> 12) in one kernel.
// The input map would be 48 bytes per frame pixel, so it is not stored; and a lane per output pixel would compute every input pixel 2.25 times.
// Instead a lane owns the 2 x 2 frame pixels (2 c, 2 c + 1) and computes what they add to the four output pixels that see them: all of c (taps 1-2 in
// both directions), and one tap column, row and corner of the neighbours right, below and diagonal. Those three partial sums go through group memory. A
// group's first row and column only serve their neighbours.
//
// CONV_MAP: for matrix kernels behind it, a conv map split by parity in a buffer instead of a plane map.
// EIGHT: with CONV_MAP, a map of 16 codes of 8 bits per pixel; the filter makes codes of values.
// ROWS: 16 values per pixel in rows of a buffer (../vulkan/hexagon).
#define CONSTANT_FILTER
#include "common.slang"
ARGS(HeadArgs, 14);
#define SIDE 16
struct Filter { Quad f[9][6][3]; BIAS(3); };  // [tap][input group][output group]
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
groupshared half4 part[SIDE * SIDE][9];  // right, below, diagonal: 12 channels each

[shader("compute")]
[numthreads(SIDE, SIDE, 1)]
void main(uint3 local : SV_GroupThreadID, uint3 group : SV_GroupID, uint at : SV_GroupIndex) {
  const int2 l = int2(local.xy), c = int2(group.xy) * (SIDE - 1) + l - 1 + int2(0, a.y0);
  const bool own = c.x >= 0 && c.y >= 0 && c.x < a.w && c.y < a.h;  // else zero padding
  Sum4 s[4][3];
  UNROLL for (int q = 0; q < 4; ++q)
    UNROLL for (int j = 0; j < 3; ++j) s[q][j] = Sum4(0);
  if (own) {
    float4 d[4], p[4], q[4];
    UNROLL for (int e = 0; e < 4; ++e) {
      const float2 u = float2(2 * c + int2(e & 1, e >> 1)) + 0.5;
      d[e] = bilinear(flow0, u / a.sj[0]) * a.sj[0] + bilinear(flow1, u / a.sj[1]) * a.sj[1] + bilinear(flow2, u / a.sj[2]) * a.sj[2] + bilinear(flow3, u / a.sj[3]) * a.sj[3];
    }
    UNROLL for (int e = 0; e < 4; ++e) p[e] = bilinear(F0, float2(2 * c + int2(e & 1, e >> 1)) + 0.5 + d[e].xy);
    UNROLL for (int e = 0; e < 4; ++e) q[e] = bilinear(F1, float2(2 * c + int2(e & 1, e >> 1)) + 0.5 + d[e].zw);
    UNROLL for (int m = 0; m < 4; ++m) {
      const int2 e = int2(m & 1, m >> 1);
      const float2 u = float2(2 * c + e) + 0.5, v = u / a.sj[3];
      half4 x[6];
      x[0] = half4(float4(bilinear(I0, u + d[m].xy).x, bilinear(I1, u + d[m].zw).x, p[m].xy));
      x[1] = half4(float4(p[m].zw, q[m].xy));
      x[2] = half4(float4(q[m].zw, a.tstep, bilinear(mask_map, v).x));
      x[3] = half4(bilinear(g0, v));
      x[4] = half4(bilinear(g1, v));
      x[5] = half4(d[m]);
      // output pixel c + (r, below) sees this pixel as tap (1 + e.y - 2 below, 1 + e.x - 2 r)
      UNROLL for (int n = 0; n < 4; ++n) {
        const int2 t = 1 + e - 2 * int2(n & 1, n >> 1);
        if (t.x >= 0 && t.y >= 0)
          UNROLL for (int i = 0; i < 6; ++i)
            UNROLL for (int j = 0; j < 3; ++j) mad4(s[n][j], x[i], k.f[t.y * 3 + t.x][i][j]);
      }
    }
  }
  UNROLL for (int n = 0; n < 3; ++n)
    UNROLL for (int j = 0; j < 3; ++j) part[at][n * 3 + j] = half4(s[n + 1][j]);
  GroupMemoryBarrierWithGroupSync();
  if (l.x == 0 || l.y == 0 || !own) return;
  half4 v[3];
  UNROLL for (int j = 0; j < 3; ++j) v[j] = half4(lrelu(s[0][j] + Sum4(part[at - 1][j]) + Sum4(part[at - SIDE][3 + j]) + Sum4(part[at - SIDE - 1][6 + j]) + BIAS_AT(j)));
#ifdef CONV_MAP
  const int out = ((c.y & 1) * 2 + (c.x & 1)) * a.plane + a.base + (c.y >> 1) * a.opitch + (c.x >> 1);
#ifdef EIGHT
  o[out] = uint4(codes(v[0]), codes(v[1]), codes(v[2]), 0);
#else
  o[2 * out] = pack8(v[0], v[1]);
  o[2 * out + 1] = pack8(v[2], half4(0));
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
