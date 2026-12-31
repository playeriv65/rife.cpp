// PLANES planes of a new frame that have the same size -> the coefficients of the cubic B-splines that pass through their pixels, in the channels of one image, so
// that one sample of output.slang has them all: a plane is filtered along both axes with the inverse of [1, 4, 1] / 6, which is proportional to
// (sqrt(3) - 2)^|k| and cut to 9 taps. Edges are repeated.
//
// All values are less 0.5: fp16 then has a step of 1 / 4096 at most over the range of a picture, and the filter, whose taps add up to 1, does not mind.
#define CONSTANT_FILTER
#include "common.slang"
ARGS(CoefficientArgs, 4);
BIND(0) Map x0;
BIND(1) Map x1;
BIND(2) Map x2;
#ifdef TO_IMAGE
#if PLANES == 1
BIND(3) [format("r16f")] WTexture2D<float> o;
#elif PLANES == 2
BIND(3) [format("rg16f")] WTexture2D<float2> o;
#else
BIND(3) [format("rgba16f")] WTexture2D<float4> o;
#endif
#else
// The memory of the image, whose rows are texels side by side: four of them in one or two pieces
#if PLANES == 1
PICTURE(3, uint2, float, "r32f", o);
#elif PLANES == 2
PICTURE(3, uint4, float2, "rg32f", o);
#else
PICTURE(3, uint4, float4, "rgba16f", o);
#endif
#endif

static const int LANES = 128;
static const int CW = COEFFICIENTS_W / 8, CH = COEFFICIENTS_H;  // output of a group: columns of eight pixels, rows
static const int TW = CW + 1, TH = CH + 8;  // with a border of four pixels
static const half TAPS[5] = {1.72553938h, -0.46235688h, 0.12388815h, -0.03319573h, 0.00889477h};  // of the distances 0 to 4

// Eight pixels side by side, halves: Adreno loads four values as fast as one
groupshared uint4 texels[TH * TW];
groupshared uint4 columns[CH * TW];  // filtered along the columns

// Four texels in a row, from the two rows y and y + 1. Between four texels a gather reads all of them
OF_IMAGE void read(Map x, int2 c, out half4 upper, out half4 lower) {
  float4 p, q;
#if defined(EXACT)
  const int2 n = size_of(x) - 1;
  UNROLL for (int i = 0; i < 4; ++i) {
    p[i] = TEXEL_OF(x, clamp(c + int2(i, 0), int2(0), n));
    q[i] = TEXEL_OF(x, clamp(c + int2(i, 1), int2(0), n));
  }
#else
  const float4 l = gathered(x, float2(c + 1)), r = gathered(x, float2(c) + float2(3, 1));  // lower left, lower right, upper right, upper left
  p = float4(l.wz, r.wz);
  q = float4(l.xy, r.xy);
#endif
  upper = half4(p * a.gain - 0.5);
  lower = half4(q * a.gain - 0.5);
}

half4 along(half4 l, half4 m, half4 r) {  // the filter along a row, for the four pixels in the middle
  half4 s = m * TAPS[0];
  s = fma(half4(l.w, m.xyz) + half4(m.yzw, r.x), half4(TAPS[1]), s);
  s = fma(half4(l.zw, m.xy) + half4(m.zw, r.xy), half4(TAPS[2]), s);
  s = fma(half4(l.yzw, m.x) + half4(m.w, r.xyz), half4(TAPS[3]), s);
  return fma(l + r, half4(TAPS[4]), s);
}

[shader("compute")]
[numthreads(LANES, 1, 1)]
void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
  const int2 corner = int2(group.xy) * int2(8 * CW, CH);
  static const int ROUNDS = (CH * CW + LANES - 1) / LANES;
  half4 made[PLANES][ROUNDS][2];
  UNROLL for (int plane = 0; plane < PLANES; ++plane) {
    if (plane > 0) GroupMemoryBarrierWithGroupSync();
    [loop] for (int i = int(index); i < TH / 2 * TW; i += LANES) {
      const int row = i / TW * 2, column = i % TW;
      const int2 c = corner + int2(8 * column - 4, row - 4), d = c + int2(4, 0);
      half4 p[2], q[2];
#if PLANES > 1
      if (plane == 1) {
        read(x1, c, p[0], q[0]);
        read(x1, d, p[1], q[1]);
      } else if (plane == 2) {
        read(x2, c, p[0], q[0]);
        read(x2, d, p[1], q[1]);
      } else
#endif
      {
        read(x0, c, p[0], q[0]);
        read(x0, d, p[1], q[1]);
      }
      texels[row * TW + column] = pack8(p[0], p[1]);
      texels[(row + 1) * TW + column] = pack8(q[0], q[1]);
    }
    GroupMemoryBarrierWithGroupSync();
    [loop] for (int i = int(index); i < CH * TW; i += LANES) {
      const uint4 x = texels[i + 4 * TW];
      half4 s = unpack4(x.xy) * TAPS[0], t = unpack4(x.zw) * TAPS[0];
      UNROLL for (int k = 1; k < 5; ++k) {
        const uint4 y = texels[i + (4 - k) * TW], z = texels[i + (4 + k) * TW];
        s = fma(unpack4(y.xy) + unpack4(z.xy), half4(TAPS[k]), s);
        t = fma(unpack4(y.zw) + unpack4(z.zw), half4(TAPS[k]), t);
      }
      columns[i] = pack8(s, t);
    }
    GroupMemoryBarrierWithGroupSync();
    UNROLL for (int j = 0; j < ROUNDS; ++j) {
      const int i = min(int(index) + j * LANES, CH * CW - 1), at = i / CW * TW + i % CW;
      const uint4 x = columns[at], y = columns[at + 1];
      const half4 l = unpack4(x.xy), m = unpack4(x.zw), n = unpack4(y.xy), r = unpack4(y.zw);
      made[plane][j][0] = along(l, m, n);
      made[plane][j][1] = along(m, n, r);
    }
  }
  UNROLL for (int j = 0; j < ROUNDS; ++j) {
    const int i = int(index) + j * LANES;
    if (i >= CH * CW) break;
    UNROLL for (int k = 0; k < 2; ++k) {
      const int2 to = corner + int2(i % CW * 8 + 4 * k, i / CW);
      if (to.x >= a.w || to.y >= a.h) continue;
      const half4 x = made[0][j][k];
#if defined(WEB) || defined(TO_IMAGE)
      UNROLL for (int q = 0; q < 4; ++q) {
        if (to.x + q >= a.w) continue;
#if PLANES == 1
        o.Store(uint2(to + int2(q, 0)), float(x[q]));
#elif PLANES == 2
        o.Store(uint2(to + int2(q, 0)), float2(x[q], made[1][j][k][q]));
#else
        o.Store(uint2(to + int2(q, 0)), float4(x[q], made[1][j][k][q], made[2][j][k][q], 0));
#endif
      }
#elif PLANES == 1
      o[to.y * a.pitch + to.x / 4] = uint2(bits(x.xy), bits(x.zw));
#elif PLANES == 2
      const half4 y = made[1][j][k];
      o[to.y * a.pitch + to.x / 4] = pack8(half4(x.x, y.x, x.y, y.y), half4(x.z, y.z, x.w, y.w));
#else
      const half4 y = made[1][j][k], z = made[2][j][k];
      const int at = to.y * a.pitch + to.x / 2;
      o[at] = pack8(half4(x.x, y.x, z.x, 0), half4(x.y, y.y, z.y, 0));
      o[at + 1] = pack8(half4(x.z, y.z, z.z, 0), half4(x.w, y.w, z.w, 0));
#endif
    }
  }
}
