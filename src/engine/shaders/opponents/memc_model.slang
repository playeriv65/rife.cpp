// MEMC: pan and zoom that fit a field best, v = m.xy + m.zw * (block - middle), fitted four times, each time without the blocks that are farther from it
// (US2006/0072790). It begins with the median. Every second block along both axes counts.
#include "common.slang"
#include "arguments.h"
ARGS(MemcArgs, 2);
BIND(0) StructuredBuffer<uint> field;
BIND(1) RWStructuredBuffer<float4> model;
#include "vectors.slang"
#include "blocks.slang"

static const int LANES = 128, BINS = 1056;
groupshared SHARED count[2][BINS];
groupshared float2 sums[LANES][5];
groupshared float4 fit;

[shader("compute")]
[numthreads(LANES, 1, 1)]
void main(uint index : SV_GroupIndex) {
  const int across = (a.end.x - a.begin.x + 1) / 2, blocks = across * ((a.end.y - a.begin.y + 1) / 2);
  [loop] for (int i = int(index); i < BINS; i += LANES) { WRITE(count[0][i], 0); WRITE(count[1][i], 0); }
  GroupMemoryBarrierWithGroupSync();
  [loop] for (int i = int(index); i < blocks; i += LANES) {
    const int2 v = int2(vector(field[number(a.begin + 2 * int2(i % across, i / across))]) * 4.0) + BINS / 2;
    ADD(count[0][v.x], 1);
    ADD(count[1][v.y], 1);
  }
  GroupMemoryBarrierWithGroupSync();
  if (index == 0) {
    fit = 0;
    [loop] for (int d = 0; d < 2; ++d) {
      uint below = 0;
      [loop] for (int i = 0; i < BINS; ++i) {
        below += READ(count[d][i]);
        if (below > uint(blocks / 2)) {
          fit[d] = float(i - BINS / 2) * 0.25;
          break;
        }
      }
    }
  }
  GroupMemoryBarrierWithGroupSync();
  [loop] for (int k = 0; k < 4; ++k) {
    float2 s[5] = {float2(0), float2(0), float2(0), float2(0), float2(0)};
    [loop] for (int i = int(index); i < blocks; i += LANES) {
      const int2 b = a.begin + 2 * int2(i % across, i / across);
      const float2 v = vector(field[number(b)]), c = float2(b) - 0.5 * float2(a.columns, a.rows);
      const float2 counts = select(abs(v - fit.xy - fit.zw * c) <= 8.0 / float(k + 1) + 2.0, float2(1), float2(0));
      s[0] += counts;
      s[1] += counts * c;
      s[2] += counts * v;
      s[3] += counts * c * c;
      s[4] += counts * c * v;
    }
    [loop] for (int i = 0; i < 5; ++i) sums[index][i] = s[i];
    GroupMemoryBarrierWithGroupSync();
    if (index == 0) {
      [loop] for (int l = 1; l < LANES; ++l) [loop] for (int i = 0; i < 5; ++i) s[i] += sums[l][i];
      const float2 det = s[0] * s[3] - s[1] * s[1], slope = (s[0] * s[4] - s[1] * s[2]) / max(det, float2(1));
      const bool2 enough = (s[0] > 12.0) & (det > 1.0);
      fit = float4(select(enough, (s[2] - slope * s[1]) / max(s[0], float2(1)), fit.xy), select(enough, slope, fit.zw));
    }
    GroupMemoryBarrierWithGroupSync();
  }
  if (index == 0) model[a.back] = fit;
}
