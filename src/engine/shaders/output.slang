// Planes of the output frame that have the same size (Y; U and V; R, G and B): flow and mask per pixel, a sample of both frames, blend. The plane may have another
// size than the network's picture. It goes to a buffer; a lane computes the pixels of one 32-bit word of every plane.
//
// MOVED: flow and mask are those of the middle between the frames, for an output at another time t. With linear motion the point seen at y in the middle is at
// x = y + (1 - t) F0(y) + t F1(y) at time t. One step finds y for a pixel x; its motion w = F1(y) - F0(y) gives the flows - t w and (1 - t) w. The mask comes from y
// too, and leans to the closer frame: the error of a flow moves that one's picture less.
#ifndef WEB  // Slang takes minutes to unroll its loops
#define CONSTANT_FILTER
#endif
#include "common.slang"
ARGS(OutputArgs, 14);
#define FLOW_AT 8
#include "flow.slang"
[[vk::constant_id(3)]] const int FILTER = 0;
[[vk::constant_id(4)]] const int PIXELS = 4;  // of a word: 4 of 8 bits or 2 of 16
[[vk::constant_id(5)]] const int PLANES = 1;
[[vk::constant_id(6)]] const int MOVED = 0;
#define BILINEAR 0
#define CATMULL_ROM 1          // from nine bilinear samples
#define CATMULL_ROM_SAMPLER 2  // the sampler's own (Adreno)
#define BSPLINE 3              // from four bilinear samples of the coefficients (coefficients.slang)
BIND(0) RWStructuredBuffer<uint> o;
BIND(1) Map mask_map;
BIND(2) Map a0;  // the planes of both frames; BSPLINE: a0 and b0 have the coefficients of all
BIND(3) Map a1;
BIND(4) Map a2;
BIND(5) Map b0;
BIND(6) Map b1;
BIND(7) Map b2;

// The two middle taps of a Catmull-Rom filter, and both pairs of a B-spline, have weights of one sign: they are one bilinear sample between them
float3 sampled(Map t, float2 u) {
  if (FILTER == BILINEAR) return bilinear(t, u).xyz * a.gain;
#if !defined(EXACT) && !defined(WEB)
  if (FILTER == CATMULL_ROM_SAMPLER) return t.SampleLevel(u * a.inv, 0).xyz * a.gain;
#endif
  const float2 p = clamp(u, float2(0.5), 1.0 / a.inv - 0.5) - 0.5, c = floor(p), f = p - c, g = 1.0 - f;
  float3 s = 0;
  if (FILTER == BSPLINE) {
    const float2 w0 = g * g * g / 6.0, w1 = f * f * (0.5 * f - 1.0) + 2.0 / 3.0, w3 = f * f * f / 6.0, m = w0 + w1, n = 1.0 - m;
    const float2 at[2] = {c - 0.5 + w1 / m, c + 1.5 + w3 / n}, w[2] = {m, n};
    UNROLL for (int i = 0; i < 4; ++i) s += bilinear(t, float2(at[i & 1].x, at[i >> 1].y)).xyz * (w[i & 1].x * w[i >> 1].y);
    return s + 0.5;
  }
  const float2 w0 = -0.5 * f * g * g, w1 = 1.0 + f * f * (1.5 * f - 2.5), w3 = -0.5 * f * f * g, w2 = 1.0 - w0 - w1 - w3, m = w1 + w2;
  const float2 at[3] = {c - 0.5, c + 0.5 + w2 / m, c + 2.5}, w[3] = {w0, m, w3};
  UNROLL for (int i = 0; i < 9; ++i) s += bilinear(t, float2(at[i % 3].x, at[i / 3].y)).xyz * (w[i % 3].x * w[i / 3].y);
  return s * a.gain;
}
uint3 blended(Map p, Map q, float2 u, float4 f, float mask) {
  return uint3(lerp(clamp(sampled(q, u + f.zw), 0.0, 1.0), clamp(sampled(p, u + f.xy), 0.0, 1.0), mask) * a.codes + 0.5);
}

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(int(id.x) * PIXELS, a.y0 + int(id.y));
  if (c.x >= a.w || c.y >= a.h) return;
  uint3 word = uint3(0);
  UNROLL for (int first = 0; first < 4; first += 2) {  // two pixels at once: their samples do not wait for each other
    if (first >= PIXELS) break;
    float2 u[2], at[2];  // in the planes, in the frame
    Flow f[2];
    float mask[2];
    UNROLL for (int i = 0; i < 2; ++i) {
      u[i] = float2(c + int2(first + i, 0)) + 0.5;
      at[i] = u[i] * a.sub + a.shift;
      f[i] = flow_at(at[i]);
      if (MOVED == 0) mask[i] = bilinear(mask_map, at[i] * a.flow.to_net / a.flow.last).x;
    }
    const float t = a.flow.t;
    if (MOVED == 1) UNROLL for (int i = 0; i < 2; ++i) {
        const float4 g = f[i].coarse + f[i].fine + shared(f[i].u, 0.5);
        const float2 y = clamp(at[i] - lerp(g.xy, g.zw, t), float2(0.5), a.size - 0.5);
        f[i] = flow_at(y);
        mask[i] = bilinear(mask_map, y * a.flow.to_net / a.flow.last).x + 3.0 * log((1.0 - t) / t);
      }
    UNROLL for (int i = 0; i < 2; ++i) {
      float4 g = f[i].coarse + f[i].fine + shared(f[i].u, MOVED == 1 ? 0.5 : t);
      if (MOVED == 1) g = float4(-t, -t, 1.0 - t, 1.0 - t) * (g.zw - g.xy).xyxy;
      g /= a.sub.xyxy;
      const float m = 1.0 / (1.0 + exp(-mask[i]));
      const int bits = 32 / PIXELS * (first + i);
      uint3 code = blended(a0, b0, u[i], g, m);
      if (PLANES > 1 && FILTER != BSPLINE) code.y = blended(a1, b1, u[i], g, m).x;
      if (PLANES > 2 && FILTER != BSPLINE) code.z = blended(a2, b2, u[i], g, m).x;
      word |= code << bits;
    }
  }
  const int to = c.y * a.pitch + int(id.x);
  o[a.at.x + to] = word.x;
  if (PLANES > 1) o[a.at.y + to] = word.y;
  if (PLANES > 2) o[a.at.z + to] = word.z;
}
