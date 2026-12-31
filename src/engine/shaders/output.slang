// Planes of the output frame that have the same size (Y; U and V; R, G and B): flow and mask per pixel, a sample of both frames, blend. The plane may have another
// size than the network's picture. It goes to a buffer; a lane computes the pixels of one 32-bit word of every plane.
//
// MOVED: flow and mask are those of the middle between the frames, for an output at another time t. With linear motion the point seen at y in the middle is at
// x = y + (1 - t) F0(y) + t F1(y) at time t. One step finds y for a pixel x; its motion w = F1(y) - F0(y) gives the flows - t w and (1 - t) w. The mask comes from y
// too, and leans to the closer frame: the error of a flow moves that one's picture less.
#define CONSTANT_FILTER
#include "common.slang"
ARGS(OutputArgs, 14);
#define FLOW_AT 8
#include "flow.slang"
[[vk::constant_id(4)]] const int PIXELS = 4;  // of a word: 4 of 8 bits or 2 of 16
[[vk::constant_id(5)]] const int PLANES = 1;
[[vk::constant_id(6)]] const int MOVED = 0;
BIND(0) RWStructuredBuffer<uint> o;
BIND(1) Map mask_map;
BIND(2) Map a0;  // the planes of both frames; BSPLINE: a0 and b0 have the coefficients of all
BIND(3) Map a1;
BIND(4) Map a2;
BIND(5) Map b0;
BIND(6) Map b1;
BIND(7) Map b2;

#include "sampling.slang"
OF_IMAGE uint3 blended(Map p, Map q, float2 u, float4 f, float mask) {
  return uint3(lerp(clamp(sampled(q, u + f.zw), 0.0, 1.0), clamp(sampled(p, u + f.xy), 0.0, 1.0), mask) * a.codes + 0.5);
}

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(int(id.x) * PIXELS, a.y0 + int(id.y));
  if (c.x >= a.w || c.y >= a.h) return;
  uint3 word = uint3(0);
#ifdef WEB
  [loop]  // Slang takes minutes to unroll this one too
#else
  UNROLL
#endif
  for (int first = 0; first < 4; first += 2) {  // two pixels at once: their samples do not wait for each other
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
        mask[i] = bilinear(mask_map, y * a.flow.to_net / a.flow.last).x + 3.0 * log(max(1.0 - t, 1e-35) / max(t, 1e-35));
      }
    UNROLL for (int i = 0; i < 2; ++i) {
      float4 g = f[i].coarse + f[i].fine + shared(f[i].u, MOVED == 1 ? 0.5 : t);
      if (MOVED == 1) g = float4(-t, -t, 1.0 - t, 1.0 - t) * (g.zw - g.xy).xyxy;
      g /= a.sub.xyxy;
      const float m = 1.0 / (1.0 + exp(min(-mask[i], 80.0)));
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
