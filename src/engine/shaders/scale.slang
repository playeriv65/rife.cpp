// A plane of a new frame, scaled down to the size of the video: the mean of the pixels around, with the weights of a Hermite filter that reaches as far as two pixels
// of the result are apart, so that nothing flickers. It is what mpv takes for smaller pictures. A lane computes a pixel.
#include "common.slang"
ARGS(ScaleArgs, 2);
#ifdef BITS16
#define TEXEL [format("r16")]
#else
#define TEXEL [format("r8")]
#endif
BIND(0) Map whole;
BIND(1) TEXEL RWTexture2D<float> scaled;

float weight(float distance) {
  const float d = min(abs(distance), 1.0);
  return (2.0 * d - 3.0) * d * d + 1.0;
}

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy);
  if (c.x >= a.w || c.y >= a.h) return;
  const float2 at = (float2(c) + 0.5) * a.step + a.shift;  // in the whole plane
  const int2 first = int2(ceil(at - a.step - 0.5));
  float sum = 0, weights = 0;
  [loop] for (int y = 0; y < a.taps; ++y) {
    const float down = weight((float(first.y + y) + 0.5 - at.y) / a.step.y);
    [loop] for (int x = 0; x < a.taps; ++x) {
      const float w = down * weight((float(first.x + x) + 0.5 - at.x) / a.step.x);
      sum += w * whole.Load(int3(clamp(first + int2(x, y), int2(0), int2(a.last_x, a.last_y)), 0)).x;
      weights += w;
    }
  }
  scaled[c] = sum / weights;
}
