// MEMC: the blocks of both fields at time t. Every block of the new frame gets the list of the vectors that land on it: their number, then the vectors, forward, with
// what shows them. `round` 0 empties the lists.
#include "common.slang"
#include "arguments.h"
ARGS(MemcArgs, 3);
BIND(0) StructuredBuffer<uint> forward;
BIND(1) StructuredBuffer<uint> backward;
BIND(2) RWStructuredBuffer<uint> lists;
#include "vectors.slang"
#include "lists.slang"

void land(int2 me, uint p, bool back) {
  const float2 v = back ? -vector(p) : vector(p), at = float2(me) + v * (back ? a.t - 1.0 : a.t) / float(B);
  const uint entry = packed(v, kind(p) == 0 ? 0 : back ? 2 : 1);
  UNROLL for (int i = 0; i < 4; ++i) {
    const int2 c = int2(floor(at)) + int2(i & 1, i >> 1);
    if (all(c >= 0) && c.x < a.columns && c.y < a.rows) {
      const int list = (c.y * a.columns + c.x) * (LONGEST + 1);
      uint n;
      InterlockedAdd(lists[list], 1, n);
      if (n < uint(LONGEST)) lists[list + 1 + int(n)] = entry;
    }
  }
}

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 me = int2(id.xy);
  if (me.x >= a.columns || me.y >= a.rows) return;
  const int at = me.y * a.columns + me.x;
  if (a.round == 0) {
    lists[at * (LONGEST + 1)] = 0;
    return;
  }
  land(me, forward[at], false);
  land(me, backward[at], true);
}
