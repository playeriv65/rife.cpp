// DIS optical flow (Kroeger et al. 2016), the search: for patches of 8 x 8 pixels, one every 3 pixels, the place in the other frame, by descent on the squared
// difference without its mean. As in OpenCV (preset medium), but all patches at once: a patch takes the vectors of its neighbours from the round before,
// where OpenCV walks through the patches and has them from this one.
#define CONSTANT_FILTER
#include "common.slang"
#include "arguments.h"
ARGS(DisArgs, 5);
#include "window.slang"
BIND(0) Map I0;
BIND(1) Map I1;
BIND(2) Map coarser;  // the flow of the level before
BIND(3) StructuredBuffer<float2> from;
BIND(4) RWStructuredBuffer<float2> to;

static const int P = 8, STRIDE = 3, N = 8;             // pixels of a patch, from patch to patch, patches of a group per side
static const int T = (N - 1) * STRIDE + P, G = T + 3;  // pixels of a group; with a border, an even number
groupshared float shade[G * G];
groupshared uint2 pixels[T * T];  // halves: luma, its differences along x and y (Sobel)

struct Patch {
  int at;        // first pixel, in `pixels`
  float2 place;  // in the frame
  float2 sum;    // of the differences
};
float4 texel(int i) { return float4(unpack4(pixels[i])); }

// The squared difference to the patch that u leads to, and its slopes
float3 measured(Patch p, float2 u) {
  const float2 to = clamp(p.place + u, float2(1 - P), float2(a.w, a.h) - 1.0), c = floor(to);
  half above[P];
  UNROLL for (int i = 0; i < P; ++i) above[i] = 0;
  float sum = 0, squares = 0;
  float2 slope = 0;
  UNROLL for (int k = 0; k <= P / 2; ++k) {
    half r[2][P];
    rows<P>(I1, int2(c), half2(to - c), k, above, r[0], r[1]);
    UNROLL for (int s = 0; s < 2; ++s) {
      const int y = 2 * k - 1 + s;
      if (y >= 0 && y < P) UNROLL for (int x = 0; x < P; ++x) {
        const float4 v = texel(p.at + y * T + x);
        const float d = float(r[s][x]) - v.x;
        sum += d;
        squares = fma(d, d, squares);
        slope = fma(v.yz, float2(d), slope);
      }
    }
  }
  return float3(squares - sum * sum / float(P * P), slope - sum * p.sum / float(P * P));
}

[shader("compute")]
[numthreads(N * N, 1, 1)]
void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
  const int2 corner = int2(group.xy) * (N * STRIDE), size = int2(a.w, a.h);
  [loop] for (int i = int(index); i < G * G / 4; i += N * N) {
    const int2 q = 2 * int2(i % (G / 2), i / (G / 2));
    const half4 v = four(I0, corner + q - 1);
    const int to = q.y * G + q.x;
    shade[to] = v.x, shade[to + 1] = v.y, shade[to + G] = v.z, shade[to + G + 1] = v.w;
  }
  GroupMemoryBarrierWithGroupSync();
  [loop] for (int i = int(index); i < T * T; i += N * N) {
    const int c = (i / T + 1) * G + i % T + 1;
    const float x = 2.0 * (shade[c + 1] - shade[c - 1]) + shade[c + 1 - G] - shade[c - 1 - G] + shade[c + 1 + G] - shade[c - 1 + G];
    const float y = 2.0 * (shade[c + G] - shade[c - G]) + shade[c + G - 1] - shade[c - G - 1] + shade[c + G + 1] - shade[c - G + 1];
    const half4 h = half4(half(shade[c]), half(x), half(y), 0);
    pixels[i] = uint2(bit_cast<uint>(h.xy), bit_cast<uint>(h.zw));
  }
  GroupMemoryBarrierWithGroupSync();
  const int2 n = int2(int(index) % N, int(index) / N), me = int2(group.xy) * N + n;
  if (me.x >= a.columns || me.y >= a.rows) return;
  Patch p = {(n.y * T + n.x) * STRIDE, float2(me * STRIDE), float2(0)};
  float3 squares = 0;
  UNROLL for (int y = 0; y < P; ++y) UNROLL for (int x = 0; x < P; ++x) {
    const float4 v = texel(p.at + y * T + x);
    p.sum += v.yz;
    squares += v.yzy * v.yzz;
  }
  const int at = me.y * a.columns + me.x;
  float2 best = 0;
  if (a.reach > 0) {
    best = from[at];
    float least = measured(p, best).x;
    static const int2 AROUND[4] = {int2(-1, 0), int2(1, 0), int2(0, -1), int2(0, 1)};
    [loop] for (int i = 0; i < 4; ++i) {
      const int2 o = me + a.reach * AROUND[i];
      if (any(o < 0) || o.x >= a.columns || o.y >= a.rows) continue;
      const float2 u = from[o.y * a.columns + o.x];
      const float s = measured(p, u).x;
      if (s < least) best = u, least = s;
    }
  } else if (a.first == 0) {
    best = bilinear(coarser, (p.place + float(P / 2) + 0.5) * 0.5).xy * 2.0;
  }
  const float det = squares.x * squares.y - squares.z * squares.z, inverse = 1.0 / (abs(det) < 1e-3 ? 1e-3 : det);
  float2 u = best;
  float before = 1e30;
  [loop] for (int i = 0; i < a.steps; ++i) {
    const float3 m = measured(p, u);
    u -= a.stride * inverse * float2(squares.y * m.y - squares.z * m.z, squares.x * m.z - squares.z * m.y);
    if (m.x >= before) break;
    before = m.x;
  }
  to[at] = length(u - best) <= float(P) ? u : best;  // too far away it is another place that looks alike
}
