// Frame -> luma picture of the network, resized by any factors: a triangle filter as wide as two pixels of the picture (bilinear where the picture has more pixels
// than the frame). Along an axis two neighbouring texels and their weights are one filtered sample between them.
#include "common.slang"
ARGS(ReduceArgs, 4);
BIND(0) Map plane0;                  // luma; RGB: red, with green and blue in the other two
BIND(1) Map plane1;
BIND(2) Map plane2;
#ifdef EIGHT
BIND(3) RWStructuredBuffer<uint8_t> o;
#else
BIND(3) RWStructuredBuffer<half> o;  // the memory of the luma picture
#endif

// Weights of the texels with these centres; none outside of the frame
float2 weight(float2 texel, float2 centre, float2 reach) {
  return max(1.0 - abs(texel - centre) / reach, 0.0) * step(0.0, texel) * step(texel, a.size);
}
// Pair j of the texels under a triangle around `centre`: x, y where to sample, z, w weights
float4 pair(float2 centre, float2 reach, int j) {
  const float2 first = floor(centre - reach - 0.5) + 1.5 + 2.0 * float(j), w0 = weight(first, centre, reach), w1 = weight(first + 1.0, centre, reach);
  return float4(first + w1 / max(w0 + w1, 1e-6), w0 + w1);
}

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy);
  if (c.x >= a.w || c.y >= a.h) return;
  const float2 centre = (float2(c) + 0.5) * a.step, reach = max(a.step, 1.0);
  float s = 0, all = 0;
  [loop] for (int y = 0; y < a.pairs; ++y) {
    const float4 v = pair(centre, reach, y);
    [loop] for (int x = 0; x < a.pairs; ++x) {
      const float4 u = pair(centre, reach, x);
      const float2 at = float2(u.x, v.y);
      const float w = u.z * v.w;
#ifdef RGB
      const float value = 0.2126 * bilinear(plane0, at).x + 0.7152 * bilinear(plane1, at).x + 0.0722 * bilinear(plane2, at).x;  // BT.709
#else
      const float value = bilinear(plane0, at).x;
#endif
      s += value * w;
      all += w;
    }
  }
  const float v = clamp(s / all * a.range.x + a.range.y, 0.0, 1.0);
#ifdef EIGHT
  o[c.y * a.pitch + c.x] = uint8_t(v * 255.0 + 0.5);
#else
  o[c.y * a.pitch + c.x] = half(v);
#endif
}
