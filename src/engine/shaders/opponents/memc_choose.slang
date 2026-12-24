// MEMC, a block of the new frame: of the vectors that land on it the one along which both frames are most alike (US9148622, Choi et al. 2007). If none fits, the vector of
// a covered block, which one frame shows. `round` 0: the blocks around have the vectors of the earlier frame, then those that were chosen. How well a
// listed vector fits is the same in both rounds: whoever needs it first writes it behind the list.
#define CONSTANT_FILTER
#include "common.slang"
#include "arguments.h"
ARGS(MemcArgs, 6);
BIND(0) Map I0;
BIND(1) Map I1;
BIND(2) RWStructuredBuffer<uint> lists;
BIND(3) StructuredBuffer<uint> forward;
BIND(4) StructuredBuffer<uint> before;
BIND(5) RWStructuredBuffer<uint> field;
#include "vectors.slang"
#include "blocks.slang"
#include "between.slang"
#include "lists.slang"

static const float FITS = 20;  // grey levels
static const int W = 12;

struct Choice {
  int2 corner;
  float2 near[4];
  float2 best;
  float least, match;
  uint tried[LONGEST + 5];
  int n;
};
float roughness(Choice c, float2 v) {
  float s = 0;
  UNROLL for (int i = 0; i < 4; ++i) s += 0.25 * apart(v, c.near[i]);
  return s;
}
void consider(inout Choice c, float2 v, int known = -1) {
  const uint p = packed(v);
  [loop] for (int i = 0; i < c.n; ++i)
    if (l1(vector(c.tried[i]) - vector(p)) <= 0.5) return;  // both fields have it, a little apart
  c.tried[c.n++] = p;
  uint fit = known >= 0 ? lists[known] : NONE;
  if (fit == NONE) {
    fit = asuint(difference<W>(c.corner, v, a.t));
    if (known >= 0) lists[known] = fit;
  }
  const float m = asfloat(fit);
  const float cost = m + roughness(c, v);
  if (cost < c.least) c.least = cost, c.match = m, c.best = v;
}

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 me = int2(id.xy) + a.begin;
  if (beyond(me)) return;
  const int at = number(me), list = at * LIST;
  static const int2 AROUND[4] = {int2(-1, 0), int2(1, 0), int2(0, -1), int2(0, 1)};
  Choice c;
  c.corner = me * B + (B - W) / 2;
  c.best = float2(0), c.least = c.match = 1e30, c.n = 0;
  UNROLL for (int i = 0; i < 4; ++i) c.near[i] = vector(before[nearest(me + AROUND[i])]);
  int n = 0;
  [loop] while (n < LONGEST && lists[list + n] != NONE) ++n;
  [loop] for (int i = 0; i < n; ++i)
    if (kind(lists[list + i]) == 0) consider(c, vector(lists[list + i]), list + LONGEST + i);
  int shown = 0;
  if (c.match > FITS) {
    float least = 1e30;
    float2 one = 0;
    [loop] for (int i = 0; i < n; ++i) {
      const uint p = lists[list + i];
      if (kind(p) == 0) continue;
      const float2 v = vector(p);
      consider(c, v, list + LONGEST + i);
      if (roughness(c, v) < least) least = roughness(c, v), one = v, shown = kind(p);
    }
    [loop] for (int i = 0; i < 4; ++i) consider(c, c.near[i]);
    consider(c, vector(forward[at]));
    if (shown > 0 && c.match > FITS) c.best = one;
    else shown = 0;
  }
  field[at] = packed(c.best, shown);
}
