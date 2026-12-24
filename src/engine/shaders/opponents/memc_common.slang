// MEMC: the three vectors that occur most among the first ones (US10523961), as candidates everywhere
#include "common.slang"
#include "arguments.h"
ARGS(MemcArgs, 1);
BIND(0) RWStructuredBuffer<uint> field;
#include "vectors.slang"
#include "blocks.slang"

static const int LANES = 128, R = 16, S = 2 * R + 1;
groupshared SHARED count[S * S];
groupshared SHARED most[3];  // how often, and which

[shader("compute")]
[numthreads(LANES, 1, 1)]
void main(uint index : SV_GroupIndex) {
  const int across = a.end.x - a.begin.x, blocks = across * (a.end.y - a.begin.y);
  [loop] for (int i = int(index); i < S * S; i += LANES) WRITE(count[i], 0);
  if (index < 3) WRITE(most[index], 0);
  GroupMemoryBarrierWithGroupSync();
  [loop] for (int i = int(index); i < blocks; i += LANES) {
    const int2 v = int2(vector(field[number(a.begin + int2(i % across, i / across))])) / 8 + R;
    ADD(count[v.y * S + v.x], 1);
  }
  GroupMemoryBarrierWithGroupSync();
  [loop] for (int k = 0; k < 3; ++k) {
    [loop] for (int i = int(index); i < S * S; i += LANES)
      if (k == 0 || ((READ(most[0]) & 2047) != uint(i) && (k == 1 || (READ(most[1]) & 2047) != uint(i)))) MAX(most[k], READ(count[i]) << 11 | uint(i));
    GroupMemoryBarrierWithGroupSync();
  }
  if (index >= 3) return;
  const int i = int(READ(most[index]) & 2047);
  field[a.rows * a.columns + int(index)] = packed(float2(int2(i % S, i / S) - R) * 8.0);
}
