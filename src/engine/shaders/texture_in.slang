// The planes of a frame from a texture that another program has made (../vulkan/shared.h): RGB, or luma and colour as decoders give them. A lane has a pixel.
#include "common.slang"
ARGS(TextureArgs, 5);
BIND(0) Map picture;  // R, G, B or the luma
BIND(1) Map colour;   // U and V, if `planes` is 2
BIND(2) TEXEL RWTexture2D<float> first;
BIND(3) TEXEL RWTexture2D<float> second;
BIND(4) TEXEL RWTexture2D<float> third;

float stored(float v) { return floor(saturate(v * a.scale) * a.codes + 0.5) / a.one; }  // images of some GPUs do not take the nearest code

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy);
  if (c.x >= a.w || c.y >= a.h) return;
  const float3 v = picture.Load(int3(c, 0)).xyz;
  first[c] = stored(v.x);
  if (a.planes == 2) {
    if (c.x >= (a.w + 1) / 2 || c.y >= (a.h + 1) / 2) return;
    const float2 uv = colour.Load(int3(c, 0)).xy;
    second[c] = stored(uv.x);
    third[c] = stored(uv.y);
    return;
  }
  second[c] = stored(v.y);
  third[c] = stored(v.z);
}
