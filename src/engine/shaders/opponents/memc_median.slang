// MEMC: the median of the 3 x 3 vectors around, x and y each, taken where it fits as well (Pohl et al. 2018). BETWEEN: of the field at time t, else of that of a frame
#define CONSTANT_FILTER
#include "common.slang"
#include "arguments.h"
ARGS(MemcArgs, 4);
BIND(0) Map I0;
BIND(1) Map I1;
BIND(2) StructuredBuffer<uint> from;
BIND(3) RWStructuredBuffer<uint> to;
#include "vectors.slang"
#include "between.slang"

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  static const int W = BETWEEN ? 12 : B;
  const int2 me = int2(id.xy), grid = int2(a.columns, a.rows);
  if (any(me >= grid)) return;
  float2 v[9];
  UNROLL for (int i = 0; i < 9; ++i) {
    const int2 c = clamp(me + int2(i % 3, i / 3) - 1, int2(0), grid - 1);
    v[i] = vector(from[c.y * grid.x + c.x]);
  }
  const uint mine = from[me.y * grid.x + me.x];
  // As many comparisons as leave the median in the middle
#define SORT(i, j) { const float2 l = min(v[i], v[j]), h = max(v[i], v[j]); v[i] = l; v[j] = h; }
  SORT(1, 2) SORT(4, 5) SORT(7, 8) SORT(0, 1) SORT(3, 4) SORT(6, 7) SORT(1, 2) SORT(4, 5) SORT(7, 8) SORT(0, 3)
  SORT(5, 8) SORT(4, 7) SORT(3, 6) SORT(1, 4) SORT(2, 5) SORT(4, 7) SORT(4, 2) SORT(6, 4) SORT(4, 2)
  uint best = packed(v[4], kind(mine));
  const int2 corner = me * B + (B - W) / 2;
  if (best != mine && (kind(mine) > 0 || difference<W>(corner, v[4], a.t) > difference<W>(corner, vector(mine), a.t) + (BETWEEN ? 0.3 : 0.5))) best = mine;
  to[me.y * grid.x + me.x] = best;
}
