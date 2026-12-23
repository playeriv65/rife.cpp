// The planes of a frame from a buffer of the system (../vulkan/android.h). Its sampler knows the layout that the decoder wrote and returns V, Y, U from 0 to 1,
// colour at the centres of its own pixels. The frame lies in the top left
// corner of the buffer. A lane has the 2 x 2 pixels that share one pixel of colour.
#include "common.slang"
ARGS(SystemFrameArgs, 4);
BIND(0) Map buffer;
#ifdef BITS16
#define TEXEL [format("r16")]
#else
#define TEXEL [format("r8")]
#endif
BIND(1) TEXEL RWTexture2D<float> luma;
BIND(2) TEXEL RWTexture2D<float> u;
BIND(3) TEXEL RWTexture2D<float> v;

float4 at(float2 p) { return buffer.SampleLevel(p * a.inv, 0) * a.gain; }  // pixels of the frame

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy);
  if (2 * c.x >= a.w || 2 * c.y >= a.h) return;
  UNROLL for (int i = 0; i < 4; ++i) {
    const int2 p = 2 * c + int2(i & 1, i >> 1);
    if (p.x < a.w && p.y < a.h) luma[p] = at(float2(p) + 0.5).y;
  }
  const float4 colour = at(float2(2 * c + 1));
  u[c] = colour.z;
  v[c] = colour.x;
}
