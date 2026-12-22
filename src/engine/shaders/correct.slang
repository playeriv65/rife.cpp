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
[[vk::constant_id(4)]] const int LANES = 128;  // of a group: more waves of 32 or 64 share its memory, but only 128 have a sum to make
BIND(0) Map I0;                               // luma of the frames at this resolution
BIND(1) Map I1;
BIND(2) RWStructuredBuffer<uint> u;           // the memory of the correction: a pair of fp16
BIND(3) [format("rgba16f")] RWTexture2D<float4> stored;

static const int BX = 16, BY = 8, NX = BX - 1, NY = BY - 1;  // sums and windows of a group
static const int TX = 4 * BX + 2, TY = 4 * BY + 2;           // pixels: those of the sums, and one more on every side for the differences

// In vectors: Adreno loads four values as fast as one
groupshared uint2 seen[TX / 2 * TY];  // two pixels each, a pair of halves: the mean of both frames at time t, less 0.5, and their difference
groupshared float4 sums[BX * BY][2];

[shader("compute")]
[numthreads(LANES, 1, 1)]
void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
  const int2 corner = 4 * int2(group.xy) * int2(NX, NY);  // the first pixel that belongs to this group
  const float t = a.flow.t;
  [loop] for (int i = int(index); i < TX / 2 * (TY / 2); i += LANES) {  // 2 x 2 pixels
    const int2 l = 2 * int2(i % (TX / 2), i / (TX / 2)) - 3, p = corner + l, last = int2(a.w, a.h) - 1;
    const float per_pixel = LEVEL == 0 ? 1.0 : a.per_pixel;
    const float2 low = (float2(clamp(p, int2(0), last)) + 0.5) * a.s, high = (float2(clamp(p + 1, int2(0), last)) + 0.5) * a.s;
    const float2 at[4] = {low, float2(high.x, low.y), float2(low.x, high.y), high}, middle = 0.5 * (low + high);
    // At full resolution the four share the flow of the place where they meet: it comes from a map of half resolution
    Flow f[4];
    f[0] = flow_at(LEVEL == 0 ? middle : low);
    UNROLL for (int k = 1; k < 4; ++k) {
      f[k] = f[0];
      if (LEVEL > 0) f[k] = flow_at(at[k]);
    }
    float4 to[4];
    float first[4], second[4];
    UNROLL for (int k = 0; k < 4; ++k) {
      f[k].coarse += shared(f[k].u, t);
      to[k] = f[k].coarse + f[k].fine;
      const float4 g = (at[k].xyxy + to[k]) * per_pixel;
      first[k] = bilinear(I0, g.xy).x;
      second[k] = bilinear(I1, g.zw).x;
    }
    uint pair[4];
    UNROLL for (int k = 0; k < 4; ++k) {
      const float x = first[k] * a.gain, y = second[k] * a.gain;
      // where a frame is sampled outside of its edges they need not show the same: there is no difference to remove
      const float2 place = LEVEL == 0 ? middle : at[k];
      const float4 off = abs(place.xyxy + to[k] - 0.5 * a.size.xyxy);
      const bool inside = (max(off.x, off.z) <= 0.5 * a.size.x - 0.5) & (max(off.y, off.w) <= 0.5 * a.size.y - 0.5);
      pair[k] = bit_cast<uint>(half2(float2(t * (x - y) + y - 0.5, select(inside, x - y, 0.0))));
      const int2 q = l + int2(k & 1, k >> 1), c = corner + q;
      if (LEVEL == 1 && all(q >= 0) && q.x < 4 * NX && q.y < 4 * NY && all(c <= last)) stored[uint2(c)] = f[k].coarse;
    }
    const int row = i / (TX / 2) * TX, column = i % (TX / 2);  // the first of two rows
    seen[row + column] = uint2(pair[0], pair[1]);
    seen[row + TX / 2 + column] = uint2(pair[2], pair[3]);
  }
  GroupMemoryBarrierWithGroupSync();
  if (int(index) < BX * BY) {
    const int2 b = int2(int(index) % BX, int(index) / BX);
    half2 v[6][6];
    UNROLL for (int y = 0; y < 6; ++y)
      UNROLL for (int x = 0; x < 6; x += 2) {
        const uint2 two = seen[(4 * b.y + y) * (TX / 2) + 2 * b.x + x / 2];
        v[y][x] = bit_cast<half2>(two.x);
        v[y][x + 1] = bit_cast<half2>(two.y);
      }
    float4 p = 0, q = 0;
    UNROLL for (int y = 1; y < 5; ++y)
      UNROLL for (int x = 1; x < 5; ++x) {
        const float gx = float(v[y][x + 1].x - v[y][x - 1].x), gy = float(v[y + 1][x].x - v[y - 1][x].x), r = float(v[y][x].y);
        p.xyz += float3(gx, gy, r);
        p.w = fma(gx, gx, p.w);
        q.x = fma(gx, gy, q.x);
        q.y = fma(gy, gy, q.y);
        q.z = fma(gx, r, q.z);
        q.w = fma(gy, r, q.w);
      }
    sums[index][0] = p;
    sums[index][1] = q;
  }
  GroupMemoryBarrierWithGroupSync();
  const int2 n = int2(int(index) % NX, int(index) / NX), to = corner / 4 + n;
  if (n.y >= NY || 4 * to.x >= a.w || 4 * to.y >= a.h) return;
  const int b = n.y * BX + n.x;
  const float4 p = (sums[b][0] + sums[b + 1][0] + sums[b + BX][0] + sums[b + BX + 1][0]) * (1.0 / 64.0);
  const float4 q = (sums[b][1] + sums[b + 1][1] + sums[b + BX][1] + sums[b + BX + 1][1]) * (1.0 / 64.0);
  const float xx = p.w - p.x * p.x + a.damping, xy = q.x - p.x * p.y, yy = q.y - p.y * p.y + a.damping, xr = q.z - p.x * p.z, yr = q.w - p.y * p.z;
  const float2 v = float2(xy * yr - yy * xr, xy * xr - xx * yr) / (xx * yy - xy * xy);
  float2 found = v * (a.s * min(a.limit / max(length(v), 1e-6), 1.0));
  if (LEVEL == 0) found += bilinear(correction, (float2(4 * to) + 2.0) * a.flow.cells).xy;
  u[to.y * a.pitch + to.x] = bit_cast<uint>(half2(found));
}
