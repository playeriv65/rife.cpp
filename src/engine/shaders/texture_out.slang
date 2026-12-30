// The output frame, whose planes output.slang has written, into a texture that another program has made: the reverse of texture_in.slang
#include "common.slang"
ARGS(TextureArgs, 3);
BIND(0) StructuredBuffer<uint> planes;
BIND(1) WTexture2D<float4> picture;
BIND(2) WTexture2D<float4> colour;
#ifdef BITS16
#define PIXELS 2
#else
#define PIXELS 4
#endif

float sample(int plane, int2 c) {
  const uint word = planes[a.at[plane] + c.y * a.pitch[plane] + c.x / PIXELS];
  return float(word >> 32 / PIXELS * (c.x % PIXELS) & 0xffffffff >> (32 - 32 / PIXELS)) / a.codes / a.scale;
}

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy);
  if (c.x >= a.w || c.y >= a.h) return;
  if (a.planes == 2) {
    picture.Store(c, float4(sample(0, c), 0, 0, 1));
    if (c.x < (a.w + 1) / 2 && c.y < (a.h + 1) / 2) colour.Store(c, float4(sample(1, c), sample(2, c), 0, 1));
    return;
  }
  picture.Store(c, float4(sample(0, c), sample(1, c), sample(2, c), 1));
}
