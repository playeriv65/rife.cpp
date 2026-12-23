// MEMC: a covered block moves with the background: of the vectors around the covered area, the one nearest to pan and zoom of the picture (US8406305, eq. 1 and 2: there
// must be two motions around it; and at least three of its neighbours are covered too, else its vector is only wrong)
#include "common.slang"
#include "arguments.h"
ARGS(MemcArgs, 4);
BIND(0) StructuredBuffer<uint> field;
BIND(1) StructuredBuffer<uint> covered;
BIND(2) StructuredBuffer<float4> model;
BIND(3) RWStructuredBuffer<uint> to;
#include "vectors.slang"
#include "blocks.slang"

bool is_covered(int2 b) { return !beyond(b) && covered[number(b)] > 0; }

// Whether it stays covered: single ones are mistakes
bool counts(int2 b) {
  const uint c = covered[number(b)];
  if (c != 1) return c == 2;
  int n = 0;
  UNROLL for (int i = 0; i < 9; ++i)
    if (i != 4 && is_covered(b + int2(i % 3, i / 3) - 1)) n++;
  return n >= 3;
}

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 me = int2(id.xy) + a.begin;
  if (beyond(me)) return;
  const int at = number(me);
  float2 v = vector(field[at]);
  bool hidden = counts(me);
  if (hidden && covered[at] == 1) {
    static const int REACH = 16;
    float2 c[8];
    int n = 0;
    [loop] for (int i = 0; i < 9; ++i) {
      if (i == 4) continue;
      [loop] for (int s = 1; s <= REACH; ++s) {
        const int2 b = me + s * (int2(i % 3, i / 3) - 1);
        if (beyond(b)) break;
        if (counts(b)) continue;
        c[n++] = vector(field[number(b)]);
        break;
      }
    }
    float turn = 0, least = 1e30;
    const float4 m = model[a.back];
    const float2 whole = m.xy + m.zw * (float2(me) - 0.5 * float2(a.columns, a.rows));
    [loop] for (int i = 0; i < n; ++i) {
      [loop] for (int j = 0; j < i; ++j) turn = max(turn, l1(c[i] - c[j]));
    }
    hidden = turn >= 4.0;
    if (hidden) [loop] for (int i = 0; i < n; ++i)
        if (l1(c[i] - whole) < least) least = l1(c[i] - whole), v = c[i];
  }
  to[at] = packed(v, hidden ? 1 : 0);
}
