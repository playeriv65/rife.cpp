// MEMC, the recursive search (de Haan et al. 1993; candidates of Pohl et al. 2018): for every block the best of a few vectors: those of blocks around, of the field in the
// other direction, of the coarse field, the most common ones, zero, and random steps from the best. A TV chip walks through the blocks and has the vectors of those
// before; here all blocks take one step at once, a few times (`round`). A block has 4 x 4 pixels of the map and is compared in a window of 8 x 6.
//
// FINE 0: at 1 / 4 of the size, blocks of 16 pixels of the frame, even vectors. FINE 1: at half size, blocks of 8 pixels; around the vectors of FINE 0, then steps of 1,
// 1 / 2 and 1 / 4 pixel.
#define CONSTANT_FILTER
#include "common.slang"
#include "arguments.h"
ARGS(MemcArgs, 6);
BIND(0) Map I0;
BIND(1) Map I1;
BIND(2) StructuredBuffer<uint> coarse;  // the field of larger blocks, for FINE 0 with the most common vectors behind it
BIND(3) StructuredBuffer<uint> before;  // the last step; FINE 0, step 0: the field between the two frames before, backward and at full size
BIND(4) StructuredBuffer<uint> other;   // FINE 0: the last step of the other direction
BIND(5) RWStructuredBuffer<uint> field;
#include "vectors.slang"
#include "blocks.slang"
#include "window.slang"

static const int W = 8, H = 6, SIDE = 4, N = 8, SCALE = FINE ? 2 : 4, FOURS = (N * SIDE + W - SIDE) / 4, ROWS = N * SIDE + H - SIDE;
groupshared uint pixels[ROWS * FOURS];  // four in a row, 8 bits each

struct Search {
  int at;          // of the window, in `pixels`
  float2 place;    // and in the frame
  float2 near[4];  // the vectors around
  float2 best;
  float least;
  uint tried[32];
  int n;
};

void consider(inout Search s, float2 v) {
  if (!FINE) v = round(v * 0.5) * 2.0;
  v = clamp(v, float2(-128), float2(128));
  const uint p = packed(v);
  [loop] for (int i = 0; i < s.n; ++i)
    if (s.tried[i] == p) return;
  if (s.n < 32) s.tried[s.n++] = p;
  const float2 to = s.place + v / float(SCALE), c = floor(to);
  half above[W];
  UNROLL for (int i = 0; i < W; ++i) above[i] = 0;
  float sum = 0;
  UNROLL for (int k = 0; k <= H / 2; ++k) {
    half r[2][W];
    rows<W>(I1, int2(c), half2(to - c), k, above, r[0], r[1]);
    UNROLL for (int o = 0; o < 2; ++o) {
      const int y = 2 * k - 1 + o;
      if (y >= 0 && y < H) UNROLL for (int x = 0; x < W; x += 4) {
        const uint four = pixels[s.at + y * FOURS + x / 4];
        const half4 q = half4(half(four & 255), half(four >> 8 & 255), half(four >> 16 & 255), half(four >> 24));
        const half4 d = abs(q - half4(r[o][x], r[o][x + 1], r[o][x + 2], r[o][x + 3]));
        sum += float(d.x + d.y + d.z + d.w);
      }
    }
  }
  float cost = sum / float(W * H);
  UNROLL for (int i = 0; i < 4; ++i) cost += 0.25 * apart(v, s.near[i]);
  if (cost < s.least) s.least = cost, s.best = v;
}

// The nearest block that was computed in a field whose blocks have another size
int elsewhere(int2 block, int2 begin, int2 end, int2 grid) {
  const int2 c = clamp(block, begin, min(end, grid) - 1);
  return c.y * grid.x + c.x;
}
int in_coarse(int2 block) {
  static const int PER = FINE ? 2 : 4;  // blocks of this field per block of the coarse one, which has 16 or 64 pixels of the frame
  return elsewhere(block, a.begin / PER, (a.end + PER - 1) / PER, int2(a.coarse_columns, a.coarse_rows));
}
#if !FINE
int in_fine(int2 block) { return elsewhere(block, 2 * a.begin, 2 * a.end, (int2(a.w, a.h) + B - 1) / B); }
#endif

[shader("compute")]
[numthreads(N * N, 1, 1)]
void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
  const int2 corner = (int2(group.xy) * N + a.begin) * SIDE - int2(W - SIDE, H - SIDE) / 2;
  [loop] for (int i = int(index); i < ROWS / 2 * FOURS; i += N * N) {
    const int2 q = int2(i % FOURS, i / FOURS);
    const half4 l = four(I0, corner + int2(4 * q.x, 2 * q.y)), r = four(I0, corner + int2(4 * q.x + 2, 2 * q.y));
    const uint4 u = uint4(round(half4(l.xy, r.xy))), v = uint4(round(half4(l.zw, r.zw)));
    pixels[2 * q.y * FOURS + q.x] = u.x | u.y << 8 | u.z << 16 | u.w << 24;
    pixels[(2 * q.y + 1) * FOURS + q.x] = v.x | v.y << 8 | v.z << 16 | v.w << 24;
  }
  GroupMemoryBarrierWithGroupSync();
  const int2 n = int2(int(index) % N, int(index) / N), me = int2(group.xy) * N + n + a.begin;
  if (beyond(me)) return;
  Search s;
  s.at = n.y * SIDE * FOURS + n.x * SIDE / 4;
  s.place = float2(corner + n * SIDE);
  s.least = 1e30, s.best = float2(0), s.n = 0;
  static const int2 AROUND[4] = {int2(-1, 0), int2(1, 0), int2(0, -1), int2(0, 1)};
  // Blocks of this field per block of the coarse one, which has 64 or 16 pixels of the frame
  static const int PER = FINE ? 2 : 4;
  UNROLL for (int i = 0; i < 4; ++i)
    s.near[i] = vector(a.round > 0 ? before[nearest(me + AROUND[i])] : coarse[in_coarse((me + AROUND[i]) / PER)]);
  if (a.round > 0) {
    consider(s, vector(before[number(me)]));
    [loop] for (int i = 0; i < 4; ++i) consider(s, s.near[i]);
  }
#if FINE
  if (a.round == 0) [loop] for (int i = 0; i < 9; ++i) consider(s, vector(coarse[in_coarse(me / PER + int2(i % 3, i / 3) - 1)]));
  static const float STEPS[4] = {1, 1, 0.5, 0.25};
  [loop] for (int k = a.round > 0 ? 2 : 0; k < 4; ++k) {
    const float2 from = s.best;
    [loop] for (int i = 0; i < 4; ++i) consider(s, from + STEPS[k] * float2(AROUND[i]));
  }
#else
  if (a.round > 0) {
    static const int2 FAR[4] = {int2(-4, -1), int2(4, 1), int2(-1, -4), int2(1, 4)};
    static const int2 CROSS[4] = {int2(0, 0), int2(0, 1), int2(1, 0), int2(4, 2)};
    [loop] for (int i = 0; i < 4; ++i) consider(s, vector(before[nearest(me + FAR[i])]));
    [loop] for (int i = 0; i < 4; ++i) consider(s, -vector(other[nearest(me + CROSS[i])]));
  } else {
    // What the block did between the two frames before
    if (a.before) [loop] for (int i = 0; i < 4; ++i) consider(s, -vector(before[in_fine(2 * me + 1 + 2 * AROUND[i])]));
    [loop] for (int i = 0; i < 4; ++i) consider(s, vector(coarse[in_coarse(int2(floor((float2(me) + 0.5 + 3.0 * float2(AROUND[i])) / float(PER))))]));
    consider(s, vector(coarse[in_coarse(me / PER)]));
    [loop] for (int i = 0; i < 3; ++i) consider(s, vector(coarse[a.coarse_columns * a.coarse_rows + i]));
    consider(s, float2(0));
  }
  const float2 from = s.best;
  uint random = uint(number(me)) * 2654435761u + uint(a.round) * 40503u + 12345u;
  [loop] for (int i = 0; i < 3; ++i) {
    random = random * 1664525u + 1013904223u;
    const uint r = random >> 12;
    const int most = i == 2 ? 9 : 2, wide = 2 * most + 1;
    consider(s, from + 2.0 * float2(int(r % uint(wide)) - most, int(r / 64 % uint(wide)) - most));
  }
#endif
  field[number(me)] = packed(s.best);
}
