// Input of block NLEV (0-3): one lane per pixel of the block's grid. It reads the 2 x 2 taps in the centre of its s x s cell (their mean is the
// network's bilinear resize by 1 / s of the warped planes); every read is a filtered sample. No warped or enlarged map is ever stored.
//
// AREA: luma and features come as means over the cells (average.slang), and are warped on the block's grid: one sample of each. The flow is enlarged from grid to grid,
// and what this block has read of it is stored for the next one. NLEV: 0, 1 or, for all later blocks, 2 maps that make up the flow.
//
// INPUT_RGB: red of both pictures takes the place of the luma, green and blue of both come behind everything else.
#include "common.slang"
ARGS(InputArgs, 14);
[[vk::constant_id(0)]] const int FEATURE_STRIDE = 1;  // 2: features have half the width and height
OF_IMAGE float4 feature(Map t, float2 u) { return bilinear(t, FEATURE_STRIDE == 2 ? u * 0.5 : u); }  // at a place of the picture
#ifdef AREA
#define PREVIOUS 0
#else
#define PREVIOUS (NLEV - 1)
#endif
BIND(0) Map I0;  // luma
BIND(1) Map I1;
BIND(2) Map F0;
BIND(3) Map F1;
BIND(4) RWStructuredBuffer<uint4> o;
#ifdef EIGHT
#if NLEV == 0
#define LAST_BINDING 5
#else
#define LAST_BINDING (8 + NLEV)
#endif
BIND(LAST_BINDING) RWStructuredBuffer<uint4> o8;  // [pixel] codes of the features: both frames, 8 of the previous block; o: luma, time, mask, flow in fp16
uint codes(float4 v) {  // of values from an image with signs
  const uint4 c = uint4(int4(clamp(floor(v * 127.0 + 0.5), -127.0, 127.0))) & 255u;
  return c.x | c.y << 8 | c.z << 16 | c.w << 24;
}
#endif
#ifdef AREA
#if NLEV > 0
PICTURE((8 + NLEV), half4, float4, "rgba16f", before);
#endif
#endif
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
#ifdef AREA
  const float2 u = float2(c) + 0.5;
  float4 fc = 0;
#if NLEV > 0
  fc = bilinear(flow0, corner / a.sj[0]);
#if NLEV > 1
  fc += bilinear(flow1, corner / a.sj[0]);
#endif
  fc *= a.sj[0] / float(a.s);
  PUT(before, c, a.before_pitch, half4(fc));
#endif
  const float4 f0 = bilinear(F0, u + fc.xy), f1 = bilinear(F1, u + fc.zw);
  const float2 lum = float2(bilinear(I0, u + fc.xy).x, bilinear(I1, u + fc.zw).x);
#else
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
  float4 f0 = feature(F0, at[0].xy), f1 = feature(F1, at[0].zw);
#ifdef INPUT_RGB
  float3 p0 = bilinear(I0, at[0].xy).xyz, p1 = bilinear(I1, at[0].zw).xyz;
#else
  float2 lum = float2(bilinear(I0, at[0].xy).x, bilinear(I1, at[0].zw).x);
#endif
  UNROLL for (int k = 1; k < 4; ++k) f0 += feature(F0, at[k].xy);
  UNROLL for (int k = 1; k < 4; ++k) f1 += feature(F1, at[k].zw);
#ifdef INPUT_RGB
  UNROLL for (int k = 1; k < 4; ++k) p0 += bilinear(I0, at[k].xy).xyz;
  UNROLL for (int k = 1; k < 4; ++k) p1 += bilinear(I1, at[k].zw).xyz;
  float2 lum = float2(p0.x, p1.x);
  const half4 colours = half4(float4(p0.yz, p1.yz) * 0.25);
#else
  UNROLL for (int k = 1; k < 4; ++k) lum.x += bilinear(I0, at[k].xy).x;
  UNROLL for (int k = 1; k < 4; ++k) lum.y += bilinear(I1, at[k].zw).x;
#endif
  f0 *= 0.25;
  f1 *= 0.25;
  lum *= 0.25;
  fc *= 0.25 / float(a.s);
#endif
  // channels: luma of both frames 0-1, their features 2-5 and 6-9, timestep 10, mask 11, features of the previous block 12-19, flow 20-23
  const int out = ((c.y & 1) * 2 + (c.x & 1)) * a.plane + a.base + (c.y >> 1) * a.pitch + (c.x >> 1), out0 = out * (a.ps / 8);
#ifdef EIGHT
#if NLEV == 0
  o8[out] = uint4(codes(f0), codes(f1), 0, 0);
  o[out] = pack8(half4(float4(lum, a.tstep, 0)), half4(0));
#else
  const float2 v = corner / a.sj[PREVIOUS];
  o8[out] = uint4(codes(f0), codes(f1), codes(bilinear(g0, v)), codes(bilinear(g1, v)));
  o[out] = pack8(half4(float4(lum, a.tstep, bilinear(mask_map, v).x)), half4(fc));
#endif
#else
  o[out0] = pack8(half4(float4(lum, f0.xy)), half4(float4(f0.zw, f1.xy)));
#if NLEV == 0
#ifdef INPUT_RGB
  o[out0 + a.next / 8] = pack8(half4(float4(f1.zw, a.tstep, 0)), colours);
#else
  o[out0 + a.next / 8] = pack8(half4(float4(f1.zw, a.tstep, 0)), half4(0));
#endif
#else
  const float2 v = corner / a.sj[PREVIOUS];
  const float4 p = bilinear(g0, v), q = bilinear(g1, v);
  const int out1 = out * (a.ps1 / 8) + a.cs / 8;
  o[out0 + a.next / 8] = pack8(half4(float4(f1.zw, a.tstep, bilinear(mask_map, v).x)), half4(p));
  o[out1] = pack8(half4(q), half4(fc));
#ifdef INPUT_RGB
  o[out1 + a.next / 8] = pack8(colours, half4(0));
#else
  if (a.ps1 % 16 == 0) o[out1 + 1] = uint4(0);
#endif
#endif
#endif
}
