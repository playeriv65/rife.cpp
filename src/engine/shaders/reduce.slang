// Frame -> luma picture of the network, reduced by any factor: every pixel is the mean of the area it covers (parts of texels count as parts). Along an axis
// two neighbouring texels and their weights are one filtered sample between them.
#include "common.slang"
ARGS(ReduceArgs, 4);
BIND(0) Map plane0;                  // luma; RGB: red, with green and blue in the other two
BIND(1) Map plane1;
BIND(2) Map plane2;
BIND(3) RWStructuredBuffer<half> o;  // the memory of the luma picture

// Sample j along an axis for the interval [from, from + a.step): position and weight
float2 pair(float from, float to, int j) {
  const float i = floor(from) + 2.0 * float(j);
  const float w0 = max(min(i + 1.0, to) - max(i, from), 0.0), w1 = max(min(i + 2.0, to) - max(i + 1.0, from), 0.0);
  return float2(i + 0.5 + w1 / max(w0 + w1, 1e-6), w0 + w1);
}

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy);
  if (c.x >= a.w || c.y >= a.h) return;
  const float2 from = float2(c) * a.step, to = min(from + a.step, a.size);
  float s = 0;
  [loop] for (int y = 0; y < a.pairs; ++y) {
    const float2 v = pair(from.y, to.y, y);
    [loop] for (int x = 0; x < a.pairs; ++x) {
      const float2 u = pair(from.x, to.x, x);
      if (u.y * v.y <= 0) continue;
      const float2 at = float2(u.x, v.x);
#ifdef RGB
      const float value = 0.2126 * bilinear(plane0, at).x + 0.7152 * bilinear(plane1, at).x + 0.0722 * bilinear(plane2, at).x;  // BT.709
#else
      const float value = bilinear(plane0, at).x;
#endif
      s += value * (u.y * v.y);
    }
  }
  s /= (to.x - from.x) * (to.y - from.y);
  o[c.y * a.pitch + c.x] = half(clamp(s * a.range.x + a.range.y, 0.0, 1.0));
}
