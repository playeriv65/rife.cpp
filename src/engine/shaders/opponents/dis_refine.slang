// DIS: the variational refinement of the flow, as OpenCV's VariationalRefinement: brightness and slopes stay the same along the flow, the flow is smooth, all with a
// robust penalty. FIXED times the penalties are made anew, and then SWEEPS times all pixels are relaxed, first the red ones, then the black ones (SOR).
//
// A group does all of it for 40 x 40 pixels (24 x 24 for 16 KB) in its own memory, with a border of 4 pixels around them that it computes too and throws away.
#define CONSTANT_FILTER
#include "common.slang"
#include "arguments.h"
ARGS(DisArgs, 4);
[[vk::constant_id(0)]] const int FIXED = 5;
[[vk::constant_id(1)]] const int SWEEPS = 5;
BIND(0) Map I0;
BIND(1) Map I1;
BIND(2) Map dense;
PICTURE(3, half2, float2, "rg32f", flow);

#ifdef SMALL
static const int LANES = 128, CORE = SMALL_REFINED;
#else
static const int LANES = 256, CORE = REFINED;
#endif
static const int T = CORE + 2 * BORDER, OWN = T * T / LANES;  // pixels per lane
static const float ALPHA = 20, DELTA = 5, GAMMA = 10, OMEGA = 1.6, ZETA = 0.1 * 0.1, EPSILON = 0.01 * 0.01;
groupshared uint start[T * T];     // the flow as it comes, a pair of fp16
groupshared uint change[T * T];    // what is added to it, likewise. Before: the mean of both frames, and their difference
groupshared float weight[T * T];   // of the smoothness towards the pixels on the right and below
float2 pair(uint v) { return float2(halves(v)); }

[shader("compute")]
[numthreads(LANES, 1, 1)]
void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
  const int2 corner = int2(group.xy) * CORE + a.begin - BORDER, size = int2(a.w, a.h);
  UNROLL for (int j = 0; j < OWN; ++j) {
    const int i = int(index) + j * LANES;
    const int2 p = clamp(corner + int2(i % T, i / T), int2(0), size - 1);
    const float2 u = dense.Load(int3(p, 0)).xy;
    const float x = I0.Load(int3(p, 0)).x * a.range.x, y = bilinear(I1, float2(p) + 0.5 + u).x * a.range.x;
    start[i] = bits(half2(u));
    change[i] = bits(half2(half(0.5 * (x + y)), half(y - x)));
  }
  GroupMemoryBarrierWithGroupSync();
  half3 first[OWN];    // slopes along x and y, difference of the frames
  half4 second[OWN];   // slopes of the slopes: xx, xy, yy; and of the difference, x
  half last[OWN];      // the same, y
  UNROLL for (int j = 0; j < OWN; ++j) {
    const int2 q = int2((int(index) + j * LANES) % T, (int(index) + j * LANES) / T);
#define AT(dx, dy) pair(change[clamp(q.y + (dy), 0, T - 1) * T + clamp(q.x + (dx), 0, T - 1)])
    const float2 l = AT(-1, 0), r = AT(1, 0), t = AT(0, -1), b = AT(0, 1), c = AT(0, 0);
    first[j] = half3(half(r.x - l.x), half(b.x - t.x), half(c.y));
    second[j] = half4(half(AT(2, 0).x - 2.0 * c.x + AT(-2, 0).x), half(AT(1, 1).x - AT(-1, 1).x - AT(1, -1).x + AT(-1, -1).x),
                      half(AT(0, 2).x - 2.0 * c.x + AT(0, -2).x), half(r.y - l.y));
    last[j] = half(b.y - t.y);
#undef AT
  }
  GroupMemoryBarrierWithGroupSync();
  UNROLL for (int j = 0; j < OWN; ++j) change[int(index) + j * LANES] = 0;
  GroupMemoryBarrierWithGroupSync();
  [loop] for (int f = 0; f < FIXED; ++f) {
    UNROLL for (int j = 0; j < OWN; ++j) {
      const int i = int(index) + j * LANES;
      const int2 q = int2(i % T, i / T), p = corner + q;
      const float2 u = pair(start[i]) + pair(change[i]);
      const float2 dx = q.x + 1 < T && p.x + 1 < size.x ? pair(start[i + 1]) + pair(change[i + 1]) - u : float2(0);
      const float2 dy = q.y + 1 < T && p.y + 1 < size.y ? pair(start[i + T]) + pair(change[i + T]) - u : float2(0);
      weight[i] = 0.5 * ALPHA / sqrt(dot(dx, dx) + dot(dy, dy) + EPSILON);
    }
    GroupMemoryBarrierWithGroupSync();
    float3 A[OWN];  // the system of a pixel: 11, 12, 22
    float2 B[OWN];
    UNROLL for (int j = 0; j < OWN; ++j) {
      const int i = int(index) + j * LANES;
      const int2 q = int2(i % T, i / T), p = corner + q;
      const float3 g = float3(first[j]);
      const float4 h = float4(second[j]);
      const float hy = float(last[j]);
      const float2 d = pair(change[i]), u = pair(start[i]);
      float n = dot(g.xy, g.xy) + ZETA;
      const float z = g.z + dot(g.xy, d);
      float w = 0.5 * DELTA / (sqrt(z * z / n + EPSILON) * n);
      float3 m = w * float3(g.x * g.x, g.x * g.y, g.y * g.y) + float3(ZETA, 0, ZETA);
      float2 r = -w * g.z * g.xy;
      n = 1.0 / (dot(h.xy, h.xy) + ZETA);
      const float k = 1.0 / (dot(h.yz, h.yz) + ZETA), zx = h.w + dot(h.xy, d), zy = hy + dot(h.yz, d);
      w = 0.5 * GAMMA / sqrt(zx * zx * n + zy * zy * k + EPSILON);
      m += w * (n * float3(h.x * h.x, h.x * h.y, h.y * h.y) + k * float3(h.y * h.y, h.y * h.z, h.z * h.z));
      r -= w * (n * h.w * h.xy + k * hy * h.yz);
      UNROLL for (int s = 0; s < 4; ++s) {  // left, above, right, below
        const int along = s & 1, by = along == 1 ? T : 1, to = s < 2 ? i - by : i + by;
        const int2 o = q + (s < 2 ? -1 : 1) * int2(1 - along, along), place = corner + o;
        if (all(o >= 0) && all(o < T) && all(place >= 0) && all(place < size)) {
          const float v = weight[s < 2 ? to : i];
          m.xz += v;
          r += v * (pair(start[to]) - u);
        }
      }
      A[j] = m, B[j] = r;
    }
    [loop] for (int sweep = 0; sweep < 2 * SWEEPS; ++sweep) {
      UNROLL for (int j = 0; j < OWN; ++j) {
        const int i = int(index) + j * LANES;
        const int2 q = int2(i % T, i / T), p = corner + q;
        if (((p.x + p.y) & 1) == (sweep & 1)) {
          float2 sum = B[j];
          if (q.x > 0 && p.x > 0) sum += weight[i - 1] * pair(change[i - 1]);
          if (q.y > 0 && p.y > 0) sum += weight[i - T] * pair(change[i - T]);
          if (q.x + 1 < T && p.x + 1 < size.x) sum += weight[i] * pair(change[i + 1]);
          if (q.y + 1 < T && p.y + 1 < size.y) sum += weight[i] * pair(change[i + T]);
          float2 d = pair(change[i]);
          d.x += OMEGA * ((sum.x - d.y * A[j].y) / A[j].x - d.x);
          d.y += OMEGA * ((sum.y - d.x * A[j].y) / A[j].z - d.y);
          change[i] = bits(half2(d));
        }
      }
      GroupMemoryBarrierWithGroupSync();
    }
  }
  UNROLL for (int j = 0; j < OWN; ++j) {
    const int i = int(index) + j * LANES;
    const int2 q = int2(i % T, i / T), p = corner + q;
    if (all(q >= BORDER) && all(q < T - BORDER) && all(p < a.end)) PUT(flow, p, a.pitch, half2(pair(start[i]) + pair(change[i])));
  }
}
