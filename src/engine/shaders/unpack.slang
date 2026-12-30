// The planes of a new frame whose samples of a pixel lie side by side. A lane computes a pixel.
#include "common.slang"
ARGS(PackArgs, 4);
BIND(0) StructuredBuffer<uint> packed;
BIND(1) TEXEL RWTexture2D<float> red;
BIND(2) TEXEL RWTexture2D<float> green;
BIND(3) TEXEL RWTexture2D<float> blue;

float sample(int row, int n) {
#if defined(FLOAT32)
  // As to_codes of copies.h does it, also halfway between two codes, where round() may go down. Images of some GPUs do not take the nearest code
  return floor(saturate(bit_cast<float>(packed[row + n])) * 65535.0 + 0.5) / 65535.0;
#elif defined(BITS16)
  return float(packed[row + (n >> 1)] >> 16 * (n & 1) & 0xffff) / 65535.0;
#else
  return float(packed[row + (n >> 2)] >> 8 * (n & 3) & 0xff) / 255.0;
#endif
}

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy);
  if (c.x >= a.w || c.y >= a.h) return;
  const int row = c.y * a.pitch, n = c.x * a.samples;
  red[c] = sample(row, n + a.red);
  green[c] = sample(row, n + 1);
  blue[c] = sample(row, n + 2 - a.red);
}
