// Means of what a block reads of a new frame, the luma picture or the Encoder's features, over the pixels of its grid, for all blocks above full resolution at once.
// Computed once per frame and kept with it. A lane has a pixel of the finest of these grids; each of the others is half as fine as the one before, and a group makes
// one pixel of the coarsest from group memory.
#include "common.slang"
ARGS(AverageArgs, 5);
[[vk::constant_id(0)]] const int GRIDS = 4;
BIND(0) Map x;
#if CHANNELS == 1
#define Value float
#define OF(v) (v).x
PICTURE(1, half, float, "r32f", o0);  // the finest
PICTURE(2, half, float, "r32f", o1);
PICTURE(3, half, float, "r32f", o2);
PICTURE(4, half, float, "r32f", o3);
#define STORED(v) half(v)
#else
#define Value float4
#define OF(v) (v)
PICTURE(1, half4, float4, "rgba16f", o0);
PICTURE(2, half4, float4, "rgba16f", o1);
PICTURE(3, half4, float4, "rgba16f", o2);
PICTURE(4, half4, float4, "rgba16f", o3);
#define STORED(v) half4(v)
#endif
groupshared Value mean[64];

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID, uint3 local : SV_GroupThreadID, uint at : SV_GroupIndex) {
  const int2 c = int2(id.xy), l = int2(local.xy);
  // A bilinear sample where four pixels meet is their mean
  const int across = max(a.side / 2, 1);
  const float step = float(a.side) / float(across);
  Value sum = Value(0);
  [loop] for (int y = 0; y < across; ++y)
    [loop] for (int i = 0; i < across; ++i) sum += OF(bilinear(x, float2(c * a.side) + (float2(i, y) + 0.5) * step));
  sum /= float(across * across);
  const bool inside = c.x < a.w && c.y < a.h;
  if (inside) PUT(o0, c, a.pitch.x, STORED(sum));
  mean[at] = sum;
  UNROLL for (int g = 1; g < 4; ++g) {
    GroupMemoryBarrierWithGroupSync();
    const int size = 1 << g, near = size / 2;
    if (g < GRIDS && all((l & (size - 1)) == 0)) {
      const int k = int(at);
      sum = (mean[k] + mean[k + near] + mean[k + 8 * near] + mean[k + 9 * near]) * 0.25;
      mean[k] = sum;
      const int2 q = c >> g;
      if (inside) {
        if (g == 1) PUT(o1, q, a.pitch.y, STORED(sum));
        if (g == 2) PUT(o2, q, a.pitch.z, STORED(sum));
        if (g == 3) PUT(o3, q, a.pitch.w, STORED(sum));
      }
    }
  }
}
