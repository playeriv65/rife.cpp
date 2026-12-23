// MEMC: how much a block's vector counts in the eight blocks around it, over which its window reaches: less where their own vector fits better (Choi et al. 2007).
// Eight bits each
#define CONSTANT_FILTER
#include "common.slang"
#include "arguments.h"
ARGS(MemcArgs, 4);
BIND(0) Map I0;
BIND(1) Map I1;
BIND(2) StructuredBuffer<uint> field;
BIND(3) RWStructuredBuffer<uint2> weights;
#include "vectors.slang"
#include "between.slang"

static const int W = 12, N = 8, T = N + 2;
groupshared float own[T * T];
int2 inside(int2 b) { return clamp(b, int2(0), int2(a.columns, a.rows) - 1); }
float fits(int2 b, float2 v) { return difference<W>(b * B + (B - W) / 2, v, a.t); }

[shader("compute")]
[numthreads(N * N, 1, 1)]
void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
  const int2 corner = int2(group.xy) * N;
  [loop] for (int i = int(index); i < T * T; i += N * N) {
    const int2 b = inside(corner + int2(i % T, i / T) - 1);
    const uint p = field[b.y * a.columns + b.x];
    own[i] = kind(p) > 0 ? 0.0 : fits(b, vector(p));
  }
  GroupMemoryBarrierWithGroupSync();
  const int2 n = int2(int(index) % N, int(index) / N), me = corner + n;
  if (me.x >= a.columns || me.y >= a.rows) return;
  const uint mine = field[me.y * a.columns + me.x];
  uint2 all = 0;
  [loop] for (int i = 0; i < 8; ++i) {
    const int j = i < 4 ? i : i + 1;
    const int2 o = int2(j % 3, j / 3) - 1, b = inside(me + o);
    const uint p = field[b.y * a.columns + b.x];
    float w = 1;
    if (kind(mine) == 0 && kind(p) == 0 && l1(vector(mine) - vector(p)) >= 1.0)
      w = min(1.0, (own[(n.y + o.y + 1) * T + n.x + o.x + 1] + 1.0) / (fits(b, vector(mine)) + 1.0));
    all[i / 4] |= uint(round(w * 255.0)) << 8 * (i % 4);
  }
  weights[me.y * a.columns + me.x] = all;
}
