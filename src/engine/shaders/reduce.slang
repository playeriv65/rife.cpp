// Frame -> luma picture of the network, resized by any factors: a triangle filter as wide as two pixels of the picture or a little wider, as the model file says
// (bilinear where the picture has not fewer pixels than the frame). Along an axis two neighbouring texels and their weights are one filtered sample between them.
//
// INPUT_RGB: the picture has the three colours of the frame, whose planes are R, G, B or Y, U, V, and what the frame does not cover of it is black.
#include "common.slang"
#ifdef INPUT_RGB
ARGS(ReduceRgbArgs, 4);
#else
ARGS(ReduceArgs, 4);
#endif
BIND(0) Map plane0;                  // luma; RGB: red, with green and blue in the other two
BIND(1) Map plane1;
BIND(2) Map plane2;
#ifdef INPUT_RGB
PICTURE(3, half4, float4, "rgba16f", o);
#elif defined(EIGHT)
BIND(3) RWStructuredBuffer<uint8_t> o;
#else
PICTURE(3, half, float, "r32f", o);  // the luma picture
#endif

// Weights of the texels with these centres; none outside of the frame
float2 weight(float2 texel, float2 centre) {
  return max(1.0 - abs(texel - centre) / a.reach, 0.0) * step(0.0, texel) * step(texel, a.size);
}
// Pair j of the texels under a triangle around `centre`: x, y where to sample, z, w weights
float4 pair(float2 centre, int j) {
  const float2 first = floor(centre - a.reach - 0.5) + 1.5 + 2.0 * float(j), w0 = weight(first, centre), w1 = weight(first + 1.0, centre);
  return float4(first + w1 / max(w0 + w1, 1e-6), w0 + w1);
}

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy);
  if (c.x >= a.w || c.y >= a.h) return;
  const float2 centre = (float2(c) + 0.5) * a.step;
#ifdef INPUT_RGB
  if (centre.x >= a.size.x || centre.y >= a.size.y) {
    PUT(o, c, a.pitch, half4(0));
    return;
  }
  float3 s = 0;
  float all = 0;
#else
  float s = 0, all = 0;
#endif
  [loop] for (int y = 0; y < a.pairs; ++y) {
    const float4 v = pair(centre, y);
    [loop] for (int x = 0; x < a.pairs; ++x) {
      const float4 u = pair(centre, x);
      const float2 at = float2(u.x, v.y);
      const float w = u.z * v.w;
#ifdef INPUT_RGB
      const float2 beside = (at - a.shift) * a.per_colour;
      const float3 value = float3(bilinear(plane0, at).x, bilinear(plane1, beside).x, bilinear(plane2, beside).x);
#else
      const float value = LUMA(plane, at);
#endif
      s += value * w;
      all += w;
    }
  }
#ifdef INPUT_RGB
  const float4 v = float4(s / all, 1);
  PUT(o, c, a.pitch, half4(float4(clamp(float3(dot(v, a.red), dot(v, a.green), dot(v, a.blue)), 0.0, 1.0), 0)));
#else
  const float v = clamp(s / all * a.range.x + a.range.y, 0.0, 1.0);
#ifdef EIGHT
  o[c.y * a.pitch + c.x] = uint8_t(v * 255.0 + 0.5);
#else
  PUT(o, c, a.pitch, half(v));
#endif
#endif
}
