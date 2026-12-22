// The luma of a new frame at 1 / 2 and 1 / 4 of its size, means of 2 x 2 and 4 x 4 pixels, for the correction of the flow (correct.slang). RGB: also at full size,
// where YUV frames have it as their first plane. A lane has 4 x 4 frame pixels.
#include "common.slang"
ARGS(PyramidArgs, 6);
BIND(0) Map plane0;
BIND(1) Map plane1;
BIND(2) Map plane2;
BIND(3) RWStructuredBuffer<half> full;  // RGB
BIND(4) RWStructuredBuffer<half> half_;
BIND(5) RWStructuredBuffer<half> quarter;

float luma(float2 at) {
#ifdef RGB
  return 0.2126 * bilinear(plane0, at).x + 0.7152 * bilinear(plane1, at).x + 0.0722 * bilinear(plane2, at).x;
#else
  return bilinear(plane0, at).x;
#endif
}

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy);
  if (4 * c.x >= a.w || 4 * c.y >= a.h) return;
  float sum = 0;
  UNROLL for (int i = 0; i < 4; ++i) {
    const int2 p = 2 * c + int2(i & 1, i >> 1);
    const float v = luma(float2(2 * p + 1)) * a.gain;  // where four pixels meet; beyond the edge the last ones count twice
    sum += v;
    if (2 * p.x < a.w && 2 * p.y < a.h) half_[p.y * a.pitch[1] + p.x] = half(v);
  }
  quarter[c.y * a.pitch[2] + c.x] = half(sum * 0.25);
#ifdef RGB
  UNROLL for (int i = 0; i < 16; ++i) {
    const int2 p = 4 * c + int2(i & 3, i >> 2);
    if (p.x < a.w && p.y < a.h) full[p.y * a.pitch[0] + p.x] = half(luma(float2(p) + 0.5) * a.gain);
  }
#endif
}
