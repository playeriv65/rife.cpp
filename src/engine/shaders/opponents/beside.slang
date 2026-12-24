// A part of the output frame, `area`, as another method than the network makes it: the planes that have the same size, written over what is there.
//
// DIS: the flows of both frames are followed back from the pixel at time t (four steps); a frame counts less where the flows do not agree, and the nearer one more.
// MEMC: the blocks of the new frame overlap, each fetches from both frames, or where only one shows it from that one. The median of what they fetch and of the
// unmoved pixels limits mistakes (US6385245; Ojo, de Haan 1997).
#define CONSTANT_FILTER
#include "common.slang"
#include "arguments.h"
ARGS(BesideArgs, 9);
[[vk::constant_id(4)]] const int PIXELS = 4;  // of a word
[[vk::constant_id(5)]] const int PLANES = 1;
BIND(0) RWStructuredBuffer<uint> o;
BIND(1) Map a0;  // as in output.slang
BIND(2) Map a1;
BIND(3) Map a2;
BIND(4) Map b0;
BIND(5) Map b1;
BIND(6) Map b2;
#include "../sampling.slang"

OF_IMAGE float3 planes(Map p0, Map p1, Map p2, float2 u) {
  float3 v = sampled(p0, u);
  if (PLANES > 1 && FILTER != BSPLINE) v.y = sampled(p1, u).x;
  if (PLANES > 2 && FILTER != BSPLINE) v.z = sampled(p2, u).x;
  return clamp(v, 0.0, 1.0);
}
float3 first(float2 u) { return planes(a0, a1, a2, u); }
float3 second(float2 u) { return planes(b0, b1, b2, u); }

#if MEMC
BIND(7) StructuredBuffer<uint> field;
BIND(8) StructuredBuffer<uint2> weights;
#include "vectors.slang"

float3 median(float3 x, float3 y, float3 z) { return max(min(x, y), min(max(x, y), z)); }

float3 made(float2 u, float2 at) {
  const float2 block = at / float(B), begin = floor(block - 0.5);  // the first of the 2 x 2 blocks whose windows, twice as wide, reach here
  float4 l = 0, r = 0;  // sums of what the frames show, and of the weights
  float one = 0;        // the share of blocks that one frame shows: 1 the first, -1 the second
  uint p[4];
  float w[4];
  UNROLL for (int i = 0; i < 4; ++i) {
    const int2 b = int2(begin) + int2(i & 1, i >> 1), c = clamp(b, int2(0), int2(a.columns, a.rows) - 1);
    const int n = c.y * a.columns + c.x;
    p[i] = field[n];
    const float2 s = sin(0.5 * 3.14159265 * (block - float2(b) + 0.5));
    const int2 beside = int2(floor(block)) - b + 1;
    const int j = beside.y * 3 + beside.x;
    w[i] = all(b == c) ? s.x * s.x * s.y * s.y + 1e-6 : 0.0;  // beyond the edge there is no block
    if (j != 4) {
      const int k = j < 4 ? j : j - 1;
      w[i] *= float(weights[n][k / 4] >> 8 * (k % 4) & 255) / 255.0;
    }
  }
  if (p[1] == p[0] && p[2] == p[0] && p[3] == p[0]) w[0] += w[1] + w[2] + w[3], w[1] = w[2] = w[3] = 0;  // most of the picture
  [loop] for (int i = 0; i < 4; ++i) {
    if (w[i] == 0.0) continue;
    const float2 v = vector(p[i]) / a.sub;
    l += w[i] * float4(first(u - v * a.t), 1.0);
    r.xyz += w[i] * second(u + v * (1.0 - a.t));
    one += w[i] * (kind(p[i]) == 1 ? 1.0 : kind(p[i]) == 2 ? -1.0 : 0.0);
  }
  const float3 x = l.xyz / l.w, y = r.xyz / l.w, f = first(u), g = second(u), mean = lerp(x, y, a.t);
  one /= l.w;
  const float3 made = median(mean, median(f, mean, g), median(x, lerp(f, g, a.t), y));
  return lerp(made, one > 0.0 ? x : y, abs(one));
}
#else
BIND(7) Map there;  // the flow of the first frame to the second one
BIND(8) Map back;

bool inside(float2 p) { return all(p >= 0.5) && all(p <= a.size - 0.5); }
OF_IMAGE float2 flow_of(Map m, float2 at) { return bilinear(m, clamp(at * a.range.y, a.known.xy, a.known.zw)).xy * a.range.x; }

// Where the pixel comes from in a frame that is s of the way before it, and how much to trust it
OF_IMAGE float3 source(Map flow, Map reverse, float2 at, float s) {
  float2 p = at - s * flow_of(flow, at);
  UNROLL for (int i = 0; i < 4; ++i) p = at - s * flow_of(flow, p);
  const float2 v = flow_of(flow, p), to = p + v;
  const float apart = length(v + flow_of(reverse, to)), missed = length(p + s * v - at);
  const float w = inside(p) ? (inside(to) ? 1.0 : 0.25) / (1.0 + 0.25 * apart * apart + missed * missed) : 0.0;
  return float3(p, w);
}

float3 made(float2 u, float2 at) {
  const float3 p = source(there, back, at, a.t), q = source(back, there, at, 1.0 - a.t);
  const float v = (1.0 - a.t) * p.z, w = a.t * q.z;
  const bool none = v + w <= 0.0;
  return lerp(first(none ? u : u + (p.xy - at) / a.sub), second(none ? u : u + (q.xy - at) / a.sub), none ? 0.5 : w / (v + w));
}
#endif

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2((a.area.x / PIXELS + int(id.x)) * PIXELS, a.area.z + int(id.y));
  if (c.x >= a.area.y || c.y >= a.area.w) return;
  uint3 word = 0;
  uint written = 0;
#ifdef WEB
  [loop]  // Slang runs out of memory when it unrolls this one too
#else
  UNROLL
#endif
  for (int i = 0; i < 4; ++i) {
    if (i < PIXELS && c.x + i >= a.area.x && c.x + i < a.area.y) {
      const float2 u = float2(c + int2(i, 0)) + 0.5;
      const int bits = 32 / PIXELS * i;
      word |= uint3(made(u, u * a.sub + a.shift) * a.codes + 0.5) << bits;
      written |= (PIXELS == 4 ? 0xffu : 0xffffu) << bits;
    }
  }
  const int to = c.y * a.pitch + c.x / PIXELS;
  o[a.at.x + to] = o[a.at.x + to] & ~written | word.x;
  if (PLANES > 1) o[a.at.y + to] = o[a.at.y + to] & ~written | word.y;
  if (PLANES > 2) o[a.at.z + to] = o[a.at.z + to] & ~written | word.z;
}
