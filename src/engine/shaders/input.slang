// Input of block NLEV (0-3): one lane per pixel of the block's grid. It reads the 2 x 2 taps in the centre of its s x s cell (their mean is the
// network's bilinear resize by 1 / s of the warped planes); every read is a filtered sample. No warped or enlarged map is ever stored.
#include "common.slang"
ARGS(InputArgs, 14);
BIND(0) Map I0;
BIND(1) Map I1;
BIND(2) Map F0;
BIND(3) Map F1;
BIND(4) RWStructuredBuffer<uint4> o;
#if NLEV > 0
BIND(5) Map mask_map;
BIND(6) Map g0;
BIND(7) Map g1;
BIND(8) Map flow0;
#endif
#if NLEV > 1
BIND(9) Map flow1;
#endif
#if NLEV > 2
BIND(10) Map flow2;
#endif

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy);
  if (c.x >= a.w || c.y >= a.h) return;
  const float2 corner = float2(a.s * c + a.s / 2);  // where the four tap pixels meet
  float4 at[4], fc = 0;  // the taps' positions in both frames
  UNROLL for (int k = 0; k < 4; ++k) {
    const float2 u = corner + float2(k & 1, k >> 1) - 0.5;
    float4 f = 0;
#if NLEV > 0
    f += bilinear(flow0, u / a.sj[0]) * a.sj[0];
#endif
#if NLEV > 1
    f += bilinear(flow1, u / a.sj[1]) * a.sj[1];
#endif
#if NLEV > 2
    f += bilinear(flow2, u / a.sj[2]) * a.sj[2];
#endif
    fc += f;
    at[k] = u.xyxy + f;
  }
  // The taps of one image follow each other: they share texels, which are gone from the cache when the other images come in between
  float4 f0 = bilinear(F0, at[0].xy), f1 = bilinear(F1, at[0].zw), i0 = bilinear(I0, at[0].xy), i1 = bilinear(I1, at[0].zw);
  UNROLL for (int k = 1; k < 4; ++k) f0 += bilinear(F0, at[k].xy);
  UNROLL for (int k = 1; k < 4; ++k) f1 += bilinear(F1, at[k].zw);
  UNROLL for (int k = 1; k < 4; ++k) i0 += bilinear(I0, at[k].xy);
  UNROLL for (int k = 1; k < 4; ++k) i1 += bilinear(I1, at[k].zw);
  const float2 lum = float2(dot(i0.xyz, LUMA_BGR), dot(i1.xyz, LUMA_BGR));
  // channels: luma of both frames 0-1, their features 2-5 and 6-9, timestep 10, mask 11, features of the previous block 12-19, flow 20-23
  const int out = ((c.y & 1) * 2 + (c.x & 1)) * a.plane + a.base + (c.y >> 1) * a.pitch + (c.x >> 1), out0 = out * (a.ps / 8);
  o[out0] = pack8(half4(float4(lum, f0.xy) * 0.25), half4(float4(f0.zw, f1.xy) * 0.25));
#if NLEV == 0
  o[out0 + 1] = pack8(half4(float4(f1.zw * 0.25, a.tstep, 0)), half4(0));
#else
  const float2 v = corner / a.sj[NLEV - 1];
  const float4 p = bilinear(g0, v), q = bilinear(g1, v);
  const int out1 = out * (a.ps1 / 8) + a.cs / 8;
  o[out0 + 1] = pack8(half4(float4(f1.zw * 0.25, a.tstep, bilinear(mask_map, v).x)), half4(p));
  o[out1] = pack8(half4(q), half4(fc * (0.25 / float(a.s))));
  if (a.ps1 != 8) o[out1 + 1] = uint4(0);
#endif
}
