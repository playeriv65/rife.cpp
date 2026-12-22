// One plane of the output frame after block NLEV - 1: flow and mask enlarged per pixel, Catmull-Rom samples of both frames, blend. The plane may have another
// size than the network's picture. NLEV 5: after the full-resolution block, with its flow and mask in images; FULL: with those of last.slang, packed on
// chip, for a plane of the size of the network's picture.
// It goes to a buffer, BITS 8 or 16 per sample. A lane computes the pixels of one 32-bit word.
// CUBIC: how a Catmull-Rom sample is made: 1 the sampler's filter (Adreno), 2 from nine bilinear samples, 3 from 16 texels
#include "common.slang"
ARGS(OutputArgs, 14);
BIND(0) Map I0;
BIND(1) Map I1;
BIND(2) RWStructuredBuffer<uint> o;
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
#if defined(EXACT) || !defined(CUBIC)
#undef CUBIC
#define CUBIC 3
#endif

float cubic(Map t, float2 u) {
#if CUBIC == 1
  return t.SampleLevel(u * a.inv, 0).x;
#else
  const int2 n = size_of(t);
  u = clamp(u - 0.5, float2(0), float2(n - 1));
  const int2 i = min(int2(u), n - 2);
  const float2 f = u - float2(i), g = 1.0 - f, w0 = -0.5 * f * g * g, w1 = 1.0 + f * f * (1.5 * f - 2.5), w3 = -0.5 * f * f * g, w2 = 1.0 - w0 - w1 - w3;
  float s = 0;
#if CUBIC == 2
  // the two middle taps of an axis, whose weights are positive, are one filtered sample between them
  const float2 m = w1 + w2, c = float2(i) + 0.5, at[3] = {c - 1.0, c + w2 / m, c + 2.0}, w[3] = {w0, m, w3};
  UNROLL for (int y = 0; y < 3; ++y)
    UNROLL for (int x = 0; x < 3; ++x) s += bilinear(t, float2(at[x].x, at[y].y)).x * (w[x].x * w[y].y);
#else
  const float4 wx = float4(w0.x, w1.x, w2.x, w3.x), wy = float4(w0.y, w1.y, w2.y, w3.y);
  UNROLL for (int y = 0; y < 4; ++y)
    UNROLL for (int x = 0; x < 4; ++x) s += t.Load(int3(clamp(i + int2(x, y) - 1, int2(0), n - 1), 0)).x * (wx[x] * wy[y]);
#endif
  return s;
#endif
}

float pixel(int2 c) {
  const float2 u = float2(c) + 0.5, n = u * a.to_net + a.shift;  // in this plane, in the network's picture
  float4 f = bilinear(flow0, n / a.sj[0]) * a.sj[0];
#if NLEV > 1
  f += bilinear(flow1, n / a.sj[1]) * a.sj[1];
#endif
#if NLEV > 2
  f += bilinear(flow2, n / a.sj[2]) * a.sj[2];
#endif
#if NLEV > 3
  f += bilinear(flow3, n / a.sj[3]) * a.sj[3];
#endif
#if NLEV > 4
  f += bilinear(flow4, n);
  const float m = 1.0 / (1.0 + exp(-bilinear(mask_map, n).x));
#elif defined(FULL)
  const int2 q = c - int2(0, a.y0);  // the on-chip maps start at the first row of this launch
  const uint4 r = delta.Load(int3(q.x >> 1, q.y, 0));
  f += float4(unpack4((q.x & 1) == 0 ? r.xy : r.zw));
  const float m = 1.0 / (1.0 + exp(-mask_map.Load(int3(q >> 1, 0))[(q.y & 1) * 2 + (q.x & 1)]));
#else
  const float m = 1.0 / (1.0 + exp(-bilinear(mask_map, n / a.sj[NLEV - 1]).x));
#endif
  f *= a.from_net.xyxy;
  return lerp(clamp(cubic(I1, u + f.zw) * a.gain, 0.0, 1.0), clamp(cubic(I0, u + f.xy) * a.gain, 0.0, 1.0), m);
}

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  static const int PIXELS = 32 / BITS;  // of a word
  const int2 c = int2(id.xy) * int2(PIXELS, 1) + int2(0, a.y0);
  if (c.x >= a.w || c.y >= a.h) return;
  uint word = 0;
  UNROLL for (int i = 0; i < PIXELS; ++i) {
    if (c.x + i < a.w) word |= uint(pixel(c + int2(i, 0)) * a.codes + 0.5) << BITS * i;  // the rest of a row's last word is padding
  }
  o[a.at + c.y * a.pitch + int(id.x)] = word;
}
