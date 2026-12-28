// Last layer of the full-resolution block 4: flow and mask.
//   transposed 4x4, stride 2, and PixelShuffle: per pixel of the network's picture. One launch per parity: a lane computes the 2 x 2 pixels that share their
//   2 x 2 taps
//   ONE_PER_CELL  a plain 3x3 convolution: per pixel of the layer's own grid
#define CONSTANT_FILTER
#include "common.slang"
ARGS(LastArgs, 4);
#ifdef ONE_PER_CELL
#define TAPS 9
#define GROUPS 2  // flow; the mask and three zeros
#else
#define TAPS 4
#define GROUPS 5  // flow of pixel 0-3, the four masks
#endif
struct Filter { Quad f[TAPS][6][GROUPS]; BIAS(GROUPS); };  // [tap][input group][output group]
BIND(0) Packed x;
BIND(1) UNIFORM(Filter) k;
BIND(2) [format("rgba16f")] WTexture2D<float4> flow;
#ifdef WEB  // as PICTURE in common.slang
BIND(3) [format("r32f")] WTexture2D<float> mask_map;
#else
BIND(3) [format("r16f")] WTexture2D<float> mask_map;
#endif

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy), par = int2(a.parity & 1, a.parity >> 1);
  if (c.x >= a.w || c.y >= a.h) return;
  Sum4 s[GROUPS];
  UNROLL for (int j = 0; j < GROUPS; ++j) s[j] = BIAS_AT(j);
  UNROLL for (int t = 0; t < TAPS; ++t)
    UNROLL for (int i = 0; i < 6; i += 2) {
      const int2 tap = TAPS == 9 ? int2(t % 3, t / 3) : par + int2(t & 1, t >> 1);
      const uint4 r = x.Load(int3(int2(i / 2 * a.ipitch, 0) + c + tap, 0));
      UNROLL for (int j = 0; j < GROUPS; ++j) {
        mad4(s[j], unpack4(r.xy), k.f[t][i][j]);
        mad4(s[j], unpack4(r.zw), k.f[t][i + 1][j]);
      }
    }
#ifdef ONE_PER_CELL
  flow.Store(uint2(c), float4(s[0]));
  mask_map.Store(uint2(c), float(s[1].x));
#else
  UNROLL for (int j = 0; j < 4; ++j) {
    const uint2 q = uint2(4 * c + 2 * par + int2(j & 1, j >> 1));
    flow.Store(q, float4(s[j]));
    mask_map.Store(q, float(s[4][j]));
  }
#endif
}
