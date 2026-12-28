// A copy of an image of one value: the outputs of an interval read it while the network already computes the next one (Network::finish)
#include "common.slang"
ARGS(KeepArgs, 2);
BIND(0) Map x;
PICTURE(1, half, float, "r32f", o);

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy);
  if (c.x < a.w && c.y < a.h) PUT(o, c, a.pitch, half(TEXEL_OF(x, c)));
}
