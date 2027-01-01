// 3x3 convolutions of 12 to 24 channels in plain fp16 arithmetic, one lane per output pixel, on plane maps (args.h). A 64-wide matrix step wants 64 output
// channels; here every multiply-add counts. On Adreno one launch computes 8 output channels (16 of a 12-channel input), so that its filter fits the
// constant registers; the launches of a layer write different channels and run at the same time. KIND:
//   ENC0   luma picture -> 16 channels, stride 2 (one launch)
//   ENC3   16 channels -> features: transposed 4x4 stride 2, the four pixels of a cell from the 2 x 2 taps of their parity (one launch)
//   FEATURES  the same with a plain 3x3 convolution: features on the grid of the 16 channels (one launch)
//   CONV   4 CI -> 4 CO channels (CO even), STRIDE 1 or 2, bias, leaky ReLU; RESIDUAL adds the input pixel (ResConv)
#define CONSTANT_FILTER
#include "common.slang"
ARGS(PlaneArgs, 3);
#define ENC0 0
#define ENC3 1
#define CONV 2
#define FEATURES 3
#if KIND == ENC0 && defined(INPUT_RGB)
struct Filter { Quad f[9][4]; BIAS(4); float4 activation; };  // [tap][output group], the fourth colour is zero
BIND(0) Map x;  // the picture, zero outside
#elif KIND == ENC0
struct Filter { Quad f[9]; BIAS(4); float4 activation; };  // the one input channel, output channels in place of the four input channels
BIND(0) Map x;  // the picture, zero outside
#else
#if KIND == ENC3
struct Filter { Quad f[4][4][4]; BIAS(1); };  // [parity][tap][input group]
#elif KIND == FEATURES
struct Filter { Quad f[9][4]; BIAS(1); };  // [tap][input group]
#else
struct Filter { Quad f[9][CI][CO]; BIAS(CO); float4 activation; };  // [tap][input group][output group]
#endif
BIND(0) Packed x;
#endif
#ifdef CONV_MAP
BIND(1) RWStructuredBuffer<uint4> o;
#elif KIND == ENC3 || KIND == FEATURES
BIND(1) [format("rgba16f")] WTexture2D<float4> o;
#else
BIND(1) [format("rgba32ui")] WTexture2D<uint4> o;
#endif
BIND(2) UNIFORM(Filter) k;

#if KIND == ENC0 || KIND == CONV
// Some drivers fold a literal slope to zero in large unrolled filters.
Sum4 activate(Sum4 v) { return max(v, v * Sum4(k.activation.x)); }
#endif

[shader("compute")]
[numthreads(16, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int2 c = int2(id.xy) + int2(0, a.y0);
  if (c.x >= a.w || c.y >= a.h) return;
#if KIND == ENC0
  Sum4 s[4] = {BIAS_AT(0), BIAS_AT(1), BIAS_AT(2), BIAS_AT(3)};
  UNROLL for (int t = 0; t < 9; ++t) {
#ifdef INPUT_RGB
    const half4 v = half4(texels_or_zero(x, 2 * c + int2(t % 3, t / 3) - 1));
    UNROLL for (int j = 0; j < 4; ++j) mad4(s[j], v, k.f[t][j]);
#else
    const Sum4 v = Sum4(texel_or_zero(x, 2 * c + int2(t % 3, t / 3) - 1));
    UNROLL for (int j = 0; j < 4; ++j) s[j] = fma(v, column(k.f[t], j), s[j]);
#endif
  }
#ifdef CONV_MAP  // of plain.slang: the pixels of 8 channels, then those of the others
  UNROLL for (int j = 0; j < 2; ++j) o[a.obase + c.y * a.opitch + c.x + j * a.next] = pack8(half4(activate(s[2 * j])), half4(activate(s[2 * j + 1])));
#else
  UNROLL for (int j = 0; j < 2; ++j) o.Store(uint2(j * a.opitch + c.x + 1, c.y + 1), pack8(half4(activate(s[2 * j])), half4(activate(s[2 * j + 1]))));
#endif
#elif KIND == ENC3
  Sum4 s[4] = {BIAS_AT(0), BIAS_AT(0), BIAS_AT(0), BIAS_AT(0)};
  UNROLL for (int t = 0; t < 9; ++t) {
    const int2 q = int2(t % 3, t / 3);
    UNROLL for (int i = 0; i < 4; i += 2) {
      const uint4 r = x.Load(int3(int2(i / 2 * a.ipitch, 0) + c + q, 0));
      UNROLL for (int p = 0; p < 4; ++p) {
        const int2 d = q - int2(p & 1, p >> 1);
        if (d.x >= 0 && d.x < 2 && d.y >= 0 && d.y < 2) {
          mad4(s[p], unpack4(r.xy), k.f[p][d.y * 2 + d.x][i]);
          mad4(s[p], unpack4(r.zw), k.f[p][d.y * 2 + d.x][i + 1]);
        }
      }
    }
  }
  UNROLL for (int p = 0; p < 4; ++p) o.Store(uint2(2 * c + int2(p & 1, p >> 1)), float4(s[p]));
#elif KIND == FEATURES
  Sum4 s = BIAS_AT(0);
  UNROLL for (int t = 0; t < 9; ++t)
    UNROLL for (int i = 0; i < 4; i += 2) {
      const uint4 r = x.Load(int3(int2(i / 2 * a.ipitch, 0) + c + int2(t % 3, t / 3), 0));
      mad4(s, unpack4(r.xy), k.f[t][i]);
      mad4(s, unpack4(r.zw), k.f[t][i + 1]);
    }
  o.Store(uint2(c), float4(s));
#else
  Sum4 s[CO];
  UNROLL for (int j = 0; j < CO; ++j) s[j] = BIAS_AT(j);
#ifdef RESIDUAL
  UNROLL for (int j = 0; j < CO; j += 2) {
    const uint4 r = x.Load(int3(int2((a.ogroup + j / 2) * a.ipitch, 0) + c + 1, 0));
    s[j] += Sum4(unpack4(r.xy));
    s[j + 1] += Sum4(unpack4(r.zw));
  }
#endif
  UNROLL for (int t = 0; t < 9; ++t)
    UNROLL for (int i = 0; i < CI; i += 2) {
      const uint4 r = x.Load(int3(int2(i / 2 * a.ipitch, 0) + STRIDE * c + int2(t % 3, t / 3), 0));
      UNROLL for (int j = 0; j < CO; ++j) mad4(s[j], unpack4(r.xy), k.f[t][i][j]);
      if (i + 1 < CI) UNROLL for (int j = 0; j < CO; ++j) mad4(s[j], unpack4(r.zw), k.f[t][min(i + 1, CI - 1)][j]);
    }
  UNROLL for (int j = 0; j < CO; j += 2) o.Store(uint2((a.ogroup + j / 2) * a.opitch + c.x + 1, c.y + 1), pack8(half4(activate(s[j])), half4(activate(s[j + 1]))));
#endif
}
