// The network's flow made to fit the two frames better: one step of least squares (Lucas and Kanade) at 1 / 4, 1 / 2 or full resolution. Both frames are sampled
// where the flow points; for every 4 x 4 pixels of this resolution, in a window of 8 x 8, the step looks for the u that makes the first one at + 2 t u
// and the second one at - 2 (1 - t) u equal, up to a constant: a change of brightness is no motion. flow.slang adds u to the flow; the step at full
// resolution adds what the ones before have found.
//
// A group has 15 x 7 windows. Three phases, with group memory in between: the samples of all its pixels, sums over 4 x 4 pixels, and the 2 x 2 systems.
#define CONSTANT_FILTER
#include "common.slang"
ARGS(CorrectArgs, 10);
#define FLOW_AT 4
#include "flow.slang"
[[vk::constant_id(3)]] const int LEVEL = 0;  // of resolution: 1 / 2^LEVEL. The step at 1 / 2 keeps the flow, without the full-resolution block's
BIND(0) Map I0;                               // luma of the frames at this resolution
BIND(1) Map I1;
BIND(2) RWStructuredBuffer<uint> u;           // the memory of the correction: a pair of fp16
BIND(3) RWStructuredBuffer<uint2> stored;     // and of the sum

static const int LANES = 128;
static const int BX = 16, BY = 8, NX = BX - 1, NY = BY - 1;  // sums and windows of a group
static const int TX = 4 * BX + 2, TY = 4 * BY + 2;           // pixels: those of the sums, and one more on every side for the differences

groupshared half2 seen[TX * TY];  // of both frames: their mean at time t, less 0.5, and their difference
groupshared float sums[BX * BY][8];

[shader("compute")]
[numthreads(LANES, 1, 1)]
void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
  const int2 corner = 4 * int2(group.xy) * int2(NX, NY);  // the first pixel that belongs to this group
  const float t = a.flow.t;
  [loop] for (int i = int(index); i < TX / 2 * (TY / 2); i += LANES) {  // 2 x 2 pixels
    const int2 l = 2 * int2(i % (TX / 2), i / (TX / 2)) - 3, p = corner + l, last = int2(a.w, a.h) - 1;
    const int2 near = clamp(p, int2(0), last), far = clamp(p + 1, int2(0), last);
    float2 at[4];
    Flow f[4];
    float first[4], second[4];
    UNROLL for (int k = 0; k < 4; ++k) {
      at[k] = (float2(int2(k % 2 == 0 ? near.x : far.x, k < 2 ? near.y : far.y)) + 0.5) * a.s;
      f[k] = flow_at(at[k]);
    }
    float2 off_centre[4];  // the largest distance of the two places from the middle of the frame, x and y
    UNROLL for (int k = 0; k < 4; ++k) {
      f[k].coarse += shared(f[k].u);
      const float4 to = at[k].xyxy + f[k].coarse + f[k].fine, off = abs(to - 0.5 * a.size.xyxy);
      off_centre[k] = max(off.xy, off.zw);
      first[k] = bilinear(I0, to.xy * a.per_pixel).x;
      second[k] = bilinear(I1, to.zw * a.per_pixel).x;
    }
    UNROLL for (int k = 0; k < 4; ++k) {
      const float x = first[k] * a.gain, y = second[k] * a.gain;
      // where a frame is sampled outside of its edges they need not show the same: there is no difference to remove
      const bool inside = (off_centre[k].x <= 0.5 * a.size.x - 0.5) & (off_centre[k].y <= 0.5 * a.size.y - 0.5);
      const int2 q = l + int2(k & 1, k >> 1), c = corner + q;
      seen[(q.y + 3) * TX + q.x + 3] = half2(float2(t * (x - y) + y - 0.5, select(inside, x - y, 0.0)));
      if (LEVEL == 1 && all(q >= 0) && q.x < 4 * NX && q.y < 4 * NY && all(c <= last)) {
        const half4 sum = half4(f[k].coarse);
        stored[c.y * a.sum_pitch + c.x] = uint2(bit_cast<uint>(sum.xy), bit_cast<uint>(sum.zw));
      }
    }
  }
  GroupMemoryBarrierWithGroupSync();
  {
    const int2 b = int2(int(index) % BX, int(index) / BX);
    half2 v[6][6];
    UNROLL for (int y = 0; y < 6; ++y)
      UNROLL for (int x = 0; x < 6; ++x) v[y][x] = seen[(4 * b.y + y) * TX + 4 * b.x + x];
    float g[8] = {0, 0, 0, 0, 0, 0, 0, 0};
    UNROLL for (int y = 1; y < 5; ++y)
      UNROLL for (int x = 1; x < 5; ++x) {
        const float gx = float(v[y][x + 1].x - v[y][x - 1].x), gy = float(v[y + 1][x].x - v[y - 1][x].x), r = float(v[y][x].y);
        g[0] += gx;
        g[1] += gy;
        g[2] += r;
        g[3] = fma(gx, gx, g[3]);
        g[4] = fma(gx, gy, g[4]);
        g[5] = fma(gy, gy, g[5]);
        g[6] = fma(gx, r, g[6]);
        g[7] = fma(gy, r, g[7]);
      }
    UNROLL for (int k = 0; k < 8; ++k) sums[index][k] = g[k];
  }
  GroupMemoryBarrierWithGroupSync();
  const int2 n = int2(int(index) % NX, int(index) / NX), to = corner / 4 + n;
  if (n.y >= NY || 4 * to.x >= a.w || 4 * to.y >= a.h) return;
  const int b = n.y * BX + n.x;
  float m[8];
  UNROLL for (int k = 0; k < 8; ++k) m[k] = (sums[b][k] + sums[b + 1][k] + sums[b + BX][k] + sums[b + BX + 1][k]) * (1.0 / 64.0);
  const float xx = m[3] - m[0] * m[0] + a.damping, xy = m[4] - m[0] * m[1], yy = m[5] - m[1] * m[1] + a.damping, xr = m[6] - m[0] * m[2], yr = m[7] - m[1] * m[2];
  const float2 v = float2(xy * yr - yy * xr, xy * xr - xx * yr) / (xx * yy - xy * xy);
  float2 found = v * (a.s * min(a.limit / max(length(v), 1e-6), 1.0));
  if (LEVEL == 0) found += bilinear(correction, (float2(4 * to) + 2.0) * a.flow.cells).xy;
  u[to.y * a.pitch + to.x] = bit_cast<uint>(half2(found));
}
