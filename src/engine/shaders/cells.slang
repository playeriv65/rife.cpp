// The small copy of a frame's first plane by which frames are compared (../../core/compare.h): the means of its cells in 8-bit steps. As on the CPU every second row
// is enough of a large cell. A lane has one cell; a sample between two pixels is their mean.
#include "common.slang"
ARGS(CellsArgs, 2);
BIND(0) Map plane;
BIND(1) RWStructuredBuffer<float> o;

[shader("compute")]
[numthreads(16, 4, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy);
  if (c.x >= a.w || c.y >= a.h) return;
  const int step = a.size < 8 ? 1 : 2;
  float sum = 0, count = 0;
  for (int y = 0; y < a.size; y += step)
    for (int x = 0; x < a.size; x += 2) {
      const float pixels = x + 1 < a.size ? 2 : 1;
      sum += pixels * bilinear(plane, float2(c * a.size + int2(x, y)) + float2(pixels * 0.5, 0.5)).x, count += pixels;
    }
  o[a.at + c.y * a.w + c.x] = sum / count * a.unit;
}
