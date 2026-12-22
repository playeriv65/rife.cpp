// Full-resolution block 4, first half: its input (24 channels per frame pixel, as in input.slang) and conv0.0 (3x3 stride 2, 24 -> 12) in one kernel.
// The input map would be 48 bytes per frame pixel, so it is not stored; and a lane per output pixel would compute every input pixel 2.25 times.
// Instead a lane owns the 2 x 2 frame pixels (2 c, 2 c + 1) and computes what they add to the four output pixels that see them: all of c (taps 1-2 in
// both directions), and one tap column, row and corner of the neighbours right, below and diagonal. Those three partial sums go through group memory. A
// group's first row and column only serve their neighbours.
//
// CONV_MAP: for matrix kernels behind it, a conv map split by parity in a buffer instead of a plane map; its filter as fp16 pairs, which AMD and NVIDIA
// use as they are. ROWS: 16 values per pixel in rows of a buffer (../vulkan/hexagon).
#define CONSTANT_FILTER
#include "common.slang"
ARGS(HeadArgs, 14);
#define SIDE 16
#ifdef CONV_MAP
struct Filter { uint4 f[9][6][3][2]; uint4 b[2]; };  // [tap][input group][output group][input channel, two of them][output channel, a pair of halves]
#else
struct Filter { float4 f[9][6][3][4]; float4 b[3]; };
#endif
BIND(0) Map I0;  // luma
BIND(1) Map I1;
BIND(2) Map F0;
BIND(3) Map F1;
#if defined(CONV_MAP) || defined(ROWS)
BIND(4) RWStructuredBuffer<uint4> o;
#else
BIND(4) [format("rgba32ui")] RWTexture2D<uint4> o;
#endif
BIND(5) ConstantBuffer<Filter, Std140DataLayout> k;
BIND(6) Map mask_map;
BIND(7) Map g0;
BIND(8) Map g1;
BIND(9) Map flow0;
BIND(10) Map flow1;
BIND(11) Map flow2;
BIND(12) Map flow3;

#ifdef CONV_MAP
[ForceInline] void mad4(inout half4 s, half4 v, uint4 m[2]) {
  s = fma(half4(v.x), unpack4(m[0].xy), s);
  s = fma(half4(v.y), unpack4(m[0].zw), s);
  s = fma(half4(v.z), unpack4(m[1].xy), s);
  s = fma(half4(v.w), unpack4(m[1].zw), s);
}
half4 bias(int j) { return unpack4(j % 2 == 0 ? k.b[j / 2].xy : k.b[j / 2].zw); }
#else
half4 bias(int j) { return half4(k.b[j]); }
#endif

groupshared half4 part[SIDE * SIDE][9];  // right, below, diagonal: 12 channels each

[shader("compute")]
[numthreads(SIDE, SIDE, 1)]
void main(uint3 local : SV_GroupThreadID, uint3 group : SV_GroupID, uint at : SV_GroupIndex) {
  const int2 l = int2(local.xy), c = int2(group.xy) * (SIDE - 1) + l - 1 + int2(0, a.y0);
  const bool own = c.x >= 0 && c.y >= 0 && c.x < a.w && c.y < a.h;  // else zero padding
  half4 s[4][3];
  UNROLL for (int q = 0; q < 4; ++q)
    UNROLL for (int j = 0; j < 3; ++j) s[q][j] = half4(0);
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
    UNROLL for (int j = 0; j < 3; ++j) part[at][n * 3 + j] = s[n + 1][j];
  GroupMemoryBarrierWithGroupSync();
  if (l.x == 0 || l.y == 0 || !own) return;
  half4 v[3];
  UNROLL for (int j = 0; j < 3; ++j) v[j] = lrelu(s[0][j] + part[at - 1][j] + part[at - SIDE][3 + j] + part[at - SIDE - 1][6 + j] + bias(j));
#ifdef CONV_MAP
  const int out = (((c.y & 1) * 2 + (c.x & 1)) * a.plane + a.base + (c.y >> 1) * a.opitch + (c.x >> 1)) * 2;
  o[out] = pack8(v[0], v[1]);
  o[out + 1] = pack8(v[2], half4(0));
#elif defined(ROWS)
  const int out = (c.y * a.opitch + c.x) * 2;
  o[out] = pack8(v[0], v[1]);
  o[out + 1] = pack8(v[2], half4(0));
#else
  o[uint2(c + 1)] = pack8(v[0], v[1]);
  o[uint2(c + 1 + int2(a.opitch, 0))] = pack8(v[2], half4(0));
#endif
}
