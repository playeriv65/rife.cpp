// Output frame after block NLEV - 1: flow and mask enlarged per pixel, Catmull-Rom samples of both frames, blend. FULL: after the full-resolution
// block, whose flow and mask (last.slang) are read per pixel. NLEV 5: the same with flow and mask in images of their own (conv.slang, MODE FLOW).
#include "common.slang"
ARGS(OutputArgs, 14);
BIND(0) Map I0;
BIND(1) Map I1;
#ifdef WEB
BIND(2) RWStructuredBuffer<uint> frame;  // no 8-bit storage image is needed
#else
BIND(2) [format("rgba8")] RWTexture2D<float4> frame;
#endif
BIND(3) Map mask_map;  // FULL: a texel holds 2 x 2 pixels
BIND(4) Map flow0;
#if NLEV > 1
BIND(5) Map flow1;
#endif
#if NLEV > 2
BIND(6) Map flow2;
#endif
#if NLEV > 3
BIND(7) Map flow3;
#endif
#if NLEV > 4
BIND(8) Map flow4;
#endif
#ifdef FULL
BIND(8) Packed delta;  // a texel holds two pixels
#endif
#define SAMPLER 1
#define BILINEAR 2
#define TEXELS 3
#if defined(EXACT) || !defined(CUBIC)
#undef CUBIC
#define CUBIC TEXELS
#endif

float3 cubic(Map t, float2 u) {
#if CUBIC == SAMPLER
  return t.SampleLevel(u * a.inv, 0).xyz;
#else
  const int2 n = size_of(t);
  u = clamp(u - 0.5, float2(0), float2(n - 1));
  const int2 i = min(int2(u), n - 2);
  const float2 f = u - float2(i), g = 1.0 - f, w0 = -0.5 * f * g * g, w1 = 1.0 + f * f * (1.5 * f - 2.5), w3 = -0.5 * f * f * g, w2 = 1.0 - w0 - w1 - w3;
  float3 s = 0;
#if CUBIC == BILINEAR
  // the two middle taps of an axis, whose weights are positive, are one filtered sample between them
  const float2 m = w1 + w2, c = float2(i) + 0.5, at[3] = {c - 1.0, c + w2 / m, c + 2.0}, w[3] = {w0, m, w3};
  UNROLL for (int y = 0; y < 3; ++y)
    UNROLL for (int x = 0; x < 3; ++x) s += bilinear(t, float2(at[x].x, at[y].y)).xyz * (w[x].x * w[y].y);
#else
  const float4 wx = float4(w0.x, w1.x, w2.x, w3.x), wy = float4(w0.y, w1.y, w2.y, w3.y);
  UNROLL for (int y = 0; y < 4; ++y)
    UNROLL for (int x = 0; x < 4; ++x) s += t.Load(int3(clamp(i + int2(x, y) - 1, int2(0), n - 1), 0)).xyz * (wx[x] * wy[y]);
#endif
  return s;
#endif
}

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy) + int2(0, a.y0);
  if (c.x >= a.w || c.y >= a.h) return;
  const float2 u = float2(c) + 0.5;
  float4 f = bilinear(flow0, u / a.sj[0]) * a.sj[0];
#if NLEV > 1
  f += bilinear(flow1, u / a.sj[1]) * a.sj[1];
#endif
#if NLEV > 2
  f += bilinear(flow2, u / a.sj[2]) * a.sj[2];
#endif
#if NLEV > 3
  f += bilinear(flow3, u / a.sj[3]) * a.sj[3];
#endif
#if NLEV > 4
  f += flow4.Load(int3(c, 0));
#endif
#ifdef FULL
  const int2 q = c - int2(0, a.y0);  // the on-chip maps start at the first row of this launch
  const uint4 r = delta.Load(int3(q.x >> 1, q.y, 0));
  f += float4(unpack4((q.x & 1) == 0 ? r.xy : r.zw));
  const float m = 1.0 / (1.0 + exp(-mask_map.Load(int3(q >> 1, 0))[(q.y & 1) * 2 + (q.x & 1)]));
#elif NLEV > 4
  const float m = 1.0 / (1.0 + exp(-mask_map.Load(int3(c, 0)).x));
#else
  const float m = 1.0 / (1.0 + exp(-bilinear(mask_map, u / a.sj[NLEV - 1]).x));
#endif
  const float3 v = lerp(clamp(cubic(I1, u + f.zw), 0.0, 1.0), clamp(cubic(I0, u + f.xy), 0.0, 1.0), m);
#ifdef WEB
  const uint3 b = uint3(v * 255.0 + 0.5);
  frame[c.y * a.w + c.x] = b.x | b.y << 8 | b.z << 16;
#else
  frame[uint2(c)] = float4(v, 1);
#endif
}
