// lastconv of the full-resolution block 4: flow and mask per frame pixel into on-chip maps, for output.slang. One launch per parity: a lane computes the
// 2 x 2 pixels that share their 2 x 2 taps. Few large stores: a texel of `delta` holds the flow of two neighbouring pixels, one of `masks` the four masks.
// IMAGES: a texel per pixel instead, for an output frame of another size than the network's picture, which samples between them.
#define CONSTANT_FILTER
#include "common.slang"
ARGS(LastArgs, 4);
struct Filter { float4 f[4][6][5][4]; float4 b[5]; };  // output groups: flow of pixel 0-3, the four masks
BIND(0) Packed x;
BIND(1) ConstantBuffer<Filter, Std140DataLayout> k;
#ifdef IMAGES
BIND(2) [format("rgba16f")] RWTexture2D<float4> flow;
BIND(3) [format("r16f")] RWTexture2D<float> mask_map;
#else
BIND(2) [format("rgba32ui")] RWTexture2D<uint4> delta;
BIND(3) [format("rgba16f")] RWTexture2D<float4> masks;
#endif

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 l = int2(id.xy) + int2(0, a.y0), c = l + int2(0, a.top), par = int2(a.parity & 1, a.parity >> 1);
  if (c.x >= a.w || c.y >= a.h) return;
  half4 s[5];
  UNROLL for (int j = 0; j < 5; ++j) s[j] = half4(k.b[j]);
  UNROLL for (int t = 0; t < 4; ++t)
    UNROLL for (int i = 0; i < 6; i += 2) {
      const uint4 r = x.Load(int3(int2(i / 2 * a.ipitch, 0) + c + par + int2(t & 1, t >> 1), 0));
      UNROLL for (int j = 0; j < 5; ++j) {
        mad4(s[j], unpack4(r.xy), k.f[t][i][j]);
        mad4(s[j], unpack4(r.zw), k.f[t][i + 1][j]);
      }
    }
#ifdef IMAGES
  UNROLL for (int j = 0; j < 4; ++j) {
    const uint2 q = uint2(4 * c + 2 * par + int2(j & 1, j >> 1));
    flow[q] = float4(s[j]);
    mask_map[q] = float(s[4][j]);
  }
#else
  const int2 q = 2 * l + par;
  delta[uint2(q.x, 2 * q.y)] = pack8(s[0], s[1]);
  delta[uint2(q.x, 2 * q.y + 1)] = pack8(s[2], s[3]);
  masks[uint2(q)] = float4(s[4]);
#endif
}
