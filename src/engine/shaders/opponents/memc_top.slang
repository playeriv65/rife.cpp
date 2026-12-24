// MEMC, the first vectors: at 1 / 8 of the size every vector up to 128 pixels of the frame is tried for every block of 8 x 8 pixels, in windows of 12 x 12
// (US8724022; the range is that of Chen et al. 2012). A group has one block. Followed in the buffer by the three vectors that occur most (memc_common.slang).
#define CONSTANT_FILTER
#include "common.slang"
#include "arguments.h"
ARGS(MemcArgs, 3);
BIND(0) Map I0;  // at 1 / 4: a sample between four pixels is the mean of 8 x 8 pixels of the frame
BIND(1) Map I1;
BIND(2) RWStructuredBuffer<uint> field;
#include "vectors.slang"
#include "blocks.slang"

static const int LANES = 128, W = 12, R = 16, S = 2 * R + 1, T = W + 2 * R;
groupshared float here[W * W];
groupshared float there[T * T];
groupshared SHARED least;  // cost and number of the vector

[shader("compute")]
[numthreads(LANES, 1, 1)]
void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
  const int2 block = int2(group.xy) + a.begin, corner = block * 8 + 4 - W / 2;
  [loop] for (int i = int(index); i < W * W; i += LANES) here[i] = bilinear(I0, float2(2 * (corner + int2(i % W, i / W)) + 1)).x * a.range.x;
  [loop] for (int i = int(index); i < T * T; i += LANES) there[i] = bilinear(I1, float2(2 * (corner - R + int2(i % T, i / T)) + 1)).x * a.range.x;
  if (index == 0) WRITE(least, 0xffffffffu);
  GroupMemoryBarrierWithGroupSync();
  uint mine = 0xffffffffu;
  [loop] for (int i = int(index); i < S * S; i += LANES) {
    const int2 v = int2(i % S, i / S) - R, to = block * 8 + 4 + v;
    if (any(v != 0) && (any(to < 0) || 8 * to.x > a.w || 8 * to.y > a.h)) continue;
    float sum = 0;
    [loop] for (int y = 0; y < W; ++y) UNROLL for (int x = 0; x < W; ++x) sum += abs(here[y * W + x] - there[(y + R + v.y) * T + x + R + v.x]);
    const float cost = sum / float(W * W) + 0.02 * float(abs(v.x) + abs(v.y));  // short ones first
    mine = min(mine, uint(cost * 4096.0) << 11 | uint(i));
  }
  MIN(least, mine);
  GroupMemoryBarrierWithGroupSync();
  if (index > 0) return;
  const int i = int(READ(least) & 2047);
  field[number(block)] = packed(float2(int2(i % S, i / S) - R) * 8.0);
}
