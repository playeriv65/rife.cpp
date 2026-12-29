// The planes of an output frame as one, with the samples of a pixel side by side. A lane has the pixels of one 32-bit word of every plane, which become as many words
// as a pixel has samples.
#include "common.slang"
ARGS(PackArgs, 2);
BIND(0) StructuredBuffer<uint> planes;
BIND(1) RWStructuredBuffer<uint> packed;
#ifdef BITS16
#define PIXELS 2
#else
#define PIXELS 4
#endif

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy);
  if (c.x * PIXELS >= a.w || c.y >= a.h) return;
  const int bits = 32 / PIXELS, from = c.y * a.plane_pitch + c.x;
  const uint most = 0xffffffff >> (32 - bits);
  const uint words[4] = {planes[a.at[a.red] + from], planes[a.at[1] + from], planes[a.at[2 - a.red] + from], a.full};
#ifdef FLOAT32
  [loop] for (int n = 0; n < PIXELS * a.samples; ++n) {
    const uint code = words[n % a.samples] >> bits * (n / a.samples) & most;
    packed[c.y * a.pitch + c.x * PIXELS * a.samples + n] = bit_cast<uint>(float(code) * (1.0 / 65535.0));  // from_codes of copies.h, the same bits
  }
#else
  [loop] for (int k = 0; k < a.samples; ++k) {
    uint word = 0;
    [loop] for (int i = 0; i < PIXELS; ++i) {
      const int n = k * PIXELS + i;
      const uint code = words[n % a.samples] >> bits * (n / a.samples) & most;
      word |= code << bits * i;
    }
    packed[c.y * a.pitch + c.x * a.samples + k] = word;
  }
#endif
}
