// How far everything moves between the two frames: the length of the difference of both flows at 64 x 36 places of the frame, in its pixels. The host takes the mean
// (Network::kFast).
#include "common.slang"
ARGS(MotionArgs, 7);
#define FLOW_AT 1
#include "flow.slang"
BIND(0) RWStructuredBuffer<float> o;

[shader("compute")]
[numthreads(16, 4, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  static const int2 GRID = int2(64, 36);
  const Flow f = flow_at((float2(id.xy) + 0.5) / float2(GRID) * a.size);
  const float4 g = f.coarse + f.fine;
  o[int(id.y) * GRID.x + int(id.x)] = length(g.zw - g.xy);
}
