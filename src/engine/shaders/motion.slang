// How far everything moves between the two frames: the length of the difference of both flows at MOTIONS_W x MOTIONS_H places of the frame, in its pixels. The host takes the mean
// (src/core/intervals.h).
#include "common.slang"
ARGS(MotionArgs, 7);
#define FLOW_AT 1
#include "flow.slang"
BIND(0) RWStructuredBuffer<float> o;

[shader("compute")]
[numthreads(16, 4, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const Flow f = flow_at((float2(id.xy) + 0.5) / float2(int2(MOTIONS_W, MOTIONS_H)) * a.size);
  const float4 g = f.coarse + f.fine;
  o[int(id.y) * MOTIONS_W + int(id.x)] = length(g.zw - g.xy);
}
