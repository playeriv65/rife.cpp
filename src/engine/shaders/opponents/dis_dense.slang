// DIS: the flow of every pixel, the mean over the patches that it lies in. The better one of them fits the pixel, the more it counts.
#define CONSTANT_FILTER
#include "common.slang"
#include "arguments.h"
ARGS(DisArgs, 4);
BIND(0) Map I0;
BIND(1) Map I1;
BIND(2) StructuredBuffer<float2> patches;
BIND(3) RWStructuredBuffer<uint> flow;  // the memory of the image: pairs of fp16

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  static const int P = 8, STRIDE = 3;
  const int2 c = int2(id.xy) + a.begin, size = int2(a.w, a.h);
  if (any(c >= size)) return;
  const int2 last = min(c / STRIDE, int2(a.columns, a.rows) - 1), first = min(max(c - P + STRIDE, int2(0)) / STRIDE, last);
  const float shade = I0.Load(int3(c, 0)).x;
  float3 sum = 0;
  UNROLL for (int i = 0; i < 9; ++i) {
    const int2 p = first + int2(i % 3, i / 3);
    if (all(p <= last)) {
      const float2 u = patches[p.y * a.columns + p.x];
      const float d = (bilinear(I1, float2(c) + 0.5 + u).x - shade) * a.range.x;
      sum += float3(u, 1.0) / max(1.0, abs(d));
    }
  }
  flow[c.y * a.pitch + c.x] = bit_cast<uint>(half2(sum.xy / sum.z));
}
