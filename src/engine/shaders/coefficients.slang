// A plane of a new frame -> the coefficients of the cubic B-spline that passes through its pixels (output.slang samples them): the plane filtered along both axes
// with the inverse of [1, 4, 1] / 6, which is proportional to (sqrt(3) - 2)^|k| and cut to 9 taps. Edges are repeated.
//
// All values are less 0.5: fp16 then has a step of 1 / 4096 at most over the range of a picture, and the filter, whose taps add up to 1, does not mind.
#define CONSTANT_FILTER
#include "common.slang"
ARGS(CoefficientArgs, 2);
BIND(0) Map x;
BIND(1) RWStructuredBuffer<uint2> o;  // the memory of the image: four values side by side

static const int LANES = 128;
static const int CW = 14, CH = 32;  // output of a group: columns of four pixels, rows
static const int TW = CW + 2, TH = CH + 8;
static const half TAPS[5] = {1.72553938h, -0.46235688h, 0.12388815h, -0.03319573h, 0.00889477h};  // of the distances 0 to 4

groupshared half4 texels[TH * TW];
groupshared half4 columns[CH * TW];  // filtered along the columns

// Four texels in a row, from the two rows y and y + 1. Between four texels a gather reads all of them
void read(int2 c, out half4 upper, out half4 lower) {
  float4 p, q;
#if defined(EXACT)
  const int2 n = size_of(x) - 1;
  UNROLL for (int i = 0; i < 4; ++i) {
    p[i] = x.Load(int3(clamp(c + int2(i, 0), int2(0), n), 0)).x;
    q[i] = x.Load(int3(clamp(c + int2(i, 1), int2(0), n), 0)).x;
  }
#else
#ifdef WEB
#define GATHER(at) x.GatherRed(linear_clamp, (at) / float2(size_of(x)))
#else
#define GATHER(at) x.GatherRed(at)
#endif
  const float4 l = GATHER(float2(c + 1)), r = GATHER(float2(c) + float2(3, 1));  // lower left, lower right, upper right, upper left
  p = float4(l.wz, r.wz);
  q = float4(l.xy, r.xy);
#endif
  upper = half4(p * a.gain - 0.5);
  lower = half4(q * a.gain - 0.5);
}

[shader("compute")]
[numthreads(LANES, 1, 1)]
void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
  const int2 corner = int2(group.xy) * int2(4 * CW, CH);
  [loop] for (int i = int(index); i < TH / 2 * TW; i += LANES) {
    const int row = i / TW * 2, column = i % TW;
    half4 p, q;
    read(corner + int2(4 * (column - 1), row - 4), p, q);
    texels[row * TW + column] = p;
    texels[(row + 1) * TW + column] = q;
  }
  GroupMemoryBarrierWithGroupSync();
  [loop] for (int i = int(index); i < CH * TW; i += LANES) {
    half4 s = texels[i + 4 * TW] * TAPS[0];
    UNROLL for (int k = 1; k < 5; ++k) s = fma(texels[i + (4 - k) * TW] + texels[i + (4 + k) * TW], half4(TAPS[k]), s);
    columns[i] = s;
  }
  GroupMemoryBarrierWithGroupSync();
  [loop] for (int i = int(index); i < CH * CW; i += LANES) {
    const int2 c = int2(i % CW, i / CW), to = corner + c * int2(4, 1);
    if (to.x >= a.w || to.y >= a.h) continue;
    const int at = c.y * TW + c.x;
    const half4 l = columns[at], m = columns[at + 1], r = columns[at + 2];
    half4 s = m * TAPS[0];
    s = fma(half4(l.w, m.xyz) + half4(m.yzw, r.x), half4(TAPS[1]), s);
    s = fma(half4(l.zw, m.xy) + half4(m.zw, r.xy), half4(TAPS[2]), s);
    s = fma(half4(l.yzw, m.x) + half4(m.w, r.xyz), half4(TAPS[3]), s);
    s = fma(l + r, half4(TAPS[4]), s);
    o[to.y * a.pitch + to.x / 4] = uint2(bit_cast<uint>(s.xy), bit_cast<uint>(s.zw));
  }
}
