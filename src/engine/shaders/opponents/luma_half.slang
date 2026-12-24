// The next level of a pyramid: means of 2 x 2 pixels
#include "common.slang"
#include "arguments.h"
ARGS(HalfArgs, 2);
BIND(0) Map from;
PICTURE(1, half, float, "r32f", to);

[shader("compute")]
[numthreads(16, 4, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  if (int(id.x) < a.w && int(id.y) < a.h) PUT(to, int2(id.xy), a.pitch, half(bilinear(from, float2(2 * id.xy + 1)).x));
}
