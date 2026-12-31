// The output frame, whose planes output.slang has written, as RGB in a buffer of the system (../vulkan/android.h). Such buffers can hold RGB only. A group writes
// 16 x 16 pixels of that buffer from a multiple of 16 on, also when it is turned: the GPU stores it compressed in blocks, and a block that two groups write is
// read again first. With 1272 lines, no multiple of 16, that took five times as long.
#include "common.slang"
ARGS(SystemOutputArgs, 2);
[[vk::constant_id(0)]] const int KR = 2126;  // luma of red and of blue, times 10000
[[vk::constant_id(1)]] const int KB = 722;
[[vk::constant_id(2)]] const int FULL = 0;   // range
[[vk::constant_id(3)]] const int BITS = 8;
[[vk::constant_id(4)]] const int TURNED = 0;  // by 90 degrees, clockwise
BIND(0) StructuredBuffer<uint> planes;
#ifdef BITS16
BIND(1) [format("rgb10_a2")] RWTexture2D<float4> image;
#else
BIND(1) [format("rgba8")] RWTexture2D<float4> image;
#endif

float code(int plane, int2 p) {
  const int per_word = BITS > 8 ? 2 : 4, bits = 32 / per_word;
  return float((planes[a.at[plane] + p.y * a.pitch[plane] + p.x / per_word] >> (p.x % per_word * bits)) & ((1u << bits) - 1));
}

void pixel(int2 to) {
  const int2 p = TURNED == 1 ? int2(to.y, a.h - 1 - to.x) : to, half_ = int2((a.w + 1) >> 1, (a.h + 1) >> 1);
  if (any(p < 0) || p.x >= a.w || p.y >= a.h) return;
  const float2 at = (float2(p) + 0.5 - a.shift) * 0.5 - 0.5, c = floor(at), f = at - c;
  float2 colour = 0;
  UNROLL for (int i = 0; i < 4; ++i) {
    const int2 q = clamp(int2(c) + int2(i & 1, i >> 1), int2(0), half_ - 1);
    const float w = ((i & 1) == 1 ? f.x : 1 - f.x) * ((i >> 1) == 1 ? f.y : 1 - f.y);
    colour += w * float2(code(1, q), code(2, q));
  }
  const float one = float(1 << (BITS - 8)), most = float((1 << BITS) - 1);
  const float y = FULL == 1 ? code(0, p) / most : (code(0, p) / one - 16) / 219;
  const float2 uv = (colour / one - 128) / (FULL == 1 ? most / one : 224.0);
  const float r = KR * 1e-4, b = KB * 1e-4, red = y + 2 * (1 - r) * uv.y, blue = y + 2 * (1 - b) * uv.x;
  image[to] = float4(red, (y - r * red - b * blue) / (1 - r - b), blue, 1);
}

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 to = int2(id.xy) * int2(1, 2);
  pixel(to);
  pixel(to + int2(0, 1));
}
