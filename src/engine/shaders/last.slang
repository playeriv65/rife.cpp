// lastconv of the full-resolution block 4: flow and mask per pixel of the network's picture. One launch per parity: a lane computes the 2 x 2 pixels that share
// their 2 x 2 taps.
#define CONSTANT_FILTER
#include "common.slang"
ARGS(LastArgs, 4);
struct Filter { Quad f[4][6][5]; BIAS(5); };  // [tap][input group][output group]: flow of pixel 0-3, the four masks
BIND(0) Packed x;
BIND(1) ConstantBuffer<Filter, Std140DataLayout> k;
BIND(2) [format("rgba16f")] RWTexture2D<float4> flow;
BIND(3) [format("r16f")] RWTexture2D<float> mask_map;

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy), par = int2(a.parity & 1, a.parity >> 1);
  if (c.x >= a.w || c.y >= a.h) return;
  half4 s[5];
  UNROLL for (int j = 0; j < 5; ++j) s[j] = BIAS_AT(j);
  UNROLL for (int t = 0; t < 4; ++t)
    UNROLL for (int i = 0; i < 6; i += 2) {
      const uint4 r = x.Load(int3(int2(i / 2 * a.ipitch, 0) + c + par + int2(t & 1, t >> 1), 0));
      UNROLL for (int j = 0; j < 5; ++j) {
        mad4(s[j], unpack4(r.xy), k.f[t][i][j]);
        mad4(s[j], unpack4(r.zw), k.f[t][i + 1][j]);
      }
    }
  UNROLL for (int j = 0; j < 4; ++j) {
    const uint2 q = uint2(4 * c + 2 * par + int2(j & 1, j >> 1));
    flow[q] = float4(s[j]);
    mask_map[q] = float(s[4][j]);
  }
}
