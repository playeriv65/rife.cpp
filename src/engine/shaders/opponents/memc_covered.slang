// MEMC: which blocks the other frame does not show, as its field does not lead back (US9148622). 1: covered; 2: outside of the picture
#include "common.slang"
#include "arguments.h"
ARGS(MemcArgs, 3);
BIND(0) StructuredBuffer<uint> field;
BIND(1) StructuredBuffer<uint> other;
BIND(2) RWStructuredBuffer<uint> covered;
#include "vectors.slang"

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 me = int2(id.xy), grid = int2(a.columns, a.rows);
  if (any(me >= grid)) return;
  const int at = me.y * grid.x + me.x;
  const float2 v = vector(field[at]), to = (float2(me) + 0.5) * float(B) + v;
  if (any(to < 0.0) || to.x >= float(a.w) || to.y >= float(a.h)) {
    covered[at] = 2;
    return;
  }
  float least = 1e30;
  UNROLL for (int i = 0; i < 4; ++i) {
    const int2 c = clamp(int2(floor(to / float(B) + float2(float(i & 1), float(i >> 1)) - 0.5)), int2(0), grid - 1);
    least = min(least, l1(v + vector(other[c.y * grid.x + c.x])));
  }
  covered[at] = least > 4.0 + 0.05 * l1(v) ? 1 : 0;
}
