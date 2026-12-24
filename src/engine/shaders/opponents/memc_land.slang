// MEMC: the blocks of both fields at time t. Every block of the new frame gets the list of the vectors that land on it, forward, with what shows them.
// They land in any order, so the list is sorted, without repetitions: what is chosen from it must not depend on the order. `round` 0 empties the lists.
#include "common.slang"
#include "arguments.h"
ARGS(MemcArgs, 3);
BIND(0) StructuredBuffer<uint> forward;
BIND(1) StructuredBuffer<uint> backward;
BIND(2) RWStructuredBuffer<SHARED> lists;
#include "vectors.slang"
#include "blocks.slang"
#include "lists.slang"

void land(int2 me, uint p, bool back) {
  const float2 v = back ? -vector(p) : vector(p), at = float2(me) + v * (back ? a.t - 1.0 : a.t) / float(B);
  const uint mine = packed(v, kind(p) == 0 ? 0 : back ? 2 : 1);
  UNROLL for (int i = 0; i < 4; ++i) {
    const int2 c = int2(floor(at)) + int2(i & 1, i >> 1);
    if (!beyond(c)) {
      const int list = number(c) * LIST;
      uint entry = mine;
      [loop] for (int k = 0; k < LONGEST && entry != NONE; ++k) {  // the smaller one stays, the other one goes on
        uint old;
#ifdef WEB
        old = lists[list + k].min(entry);
#else
        InterlockedMin(lists[list + k], entry, old);
#endif
        entry = old == entry ? NONE : max(old, entry);
      }
    }
  }
}

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 me = int2(id.xy) + a.begin;
  if (beyond(me)) return;
  const int at = number(me);
  if (a.round == 0) {
    UNROLL for (int i = 0; i < LIST; ++i) WRITE(lists[at * LIST + i], NONE);
    return;
  }
  land(me, forward[at], false);
  land(me, backward[at], true);
}
