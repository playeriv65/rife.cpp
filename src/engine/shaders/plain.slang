// Convolution of a conv map in plain fp16 arithmetic, for GPUs and browsers without a matrix step; same maps and modes as conv.slang. A lane computes
// CO output channels of one pixel. All lanes of a wave read the same filter values, which a compiler can keep in registers shared by the wave.
//   LRELU, RES  3x3, bias, leaky ReLU, residual      LAST  the 16 values of one level pixel (CO = 16)
#include "common.slang"
ARGS(ConvArgs, 5);
#define LRELU 0
#define RES 1
#define LAST 2
#ifndef CO
#define CO 8  // 4, 8 or 16
#endif
[[vk::constant_id(0)]] const int CHUNKS = 1;  // 16 input channels each
BIND(0) StructuredBuffer<half4> x;
BIND(1) StructuredBuffer<half4> f;  // [CO output channels][tap][4 input channels][4 output channels][input channel]
BIND(2) StructuredBuffer<float> b;
BIND(3) RWStructuredBuffer<half4> o;  // LAST: the memory of the flow and feature images
#if MODE == LAST
BIND(4) RWStructuredBuffer<half> mask_map;
#endif

int off(int t) { return a.off[t >> 2][t & 3]; }
int row_of(int p) { return int((float(p) + 0.5) * a.inv_pitch); }  // p / pitch, exact for p < 2^20

[shader("compute")]
[numthreads(64, 1, 1)]
void main(uint3 id : SV_DispatchThreadID, uint3 group : SV_GroupID) {
  static const int G = CO / 4;
  const int p = int(id.x), nt = int(group.y), py = row_of(p), px = p - py * a.pitch;
  if (px >= a.w || py >= a.h) return;  // margin
  const int tap0 = a.taps == 4 ? nt >> 2 << 2 : 0;
  half4 s[G];
  UNROLL for (int j = 0; j < G; ++j) s[j] = half4(half(b[nt * CO + 4 * j]), half(b[nt * CO + 4 * j + 1]), half(b[nt * CO + 4 * j + 2]), half(b[nt * CO + 4 * j + 3]));
  [loop] for (int t = 0; t < a.taps; ++t) {
    const int at = (a.base + off(tap0 + t) + p) * (a.ps >> 2);
    [loop] for (int c = 0; c < CHUNKS; ++c) {
      const int filter_at = ((nt * a.taps + t) * CHUNKS + c) * 16 * G;
      half4 v[4];
      UNROLL for (int i = 0; i < 4; ++i) v[i] = x[at + c * (a.cs >> 2) + i];
      UNROLL for (int i = 0; i < 4; ++i)
        UNROLL for (int k = 0; k < 4; ++k)
          UNROLL for (int j = 0; j < G; ++j) s[j] = fma(half4(v[i][k]), f[filter_at + (i * G + j) * 4 + k], s[j]);
    }
  }
#if MODE == LAST
  const int parity = nt >> 2, i = nt & 3, qy = 4 * py + 2 * (parity >> 1) + (i >> 1), qx = 4 * px + 2 * (parity & 1) + (i & 1), q = qy * (a.level_pitch.x >> 2) + qx;
  o[(a.level_at.x >> 2) + q] = s[0];
  mask_map[qy * a.level_pitch.y + qx] = s[1].x;
  o[(a.level_at.y >> 2) + q] = s[2];
  o[(a.level_at.z >> 2) + q] = s[3];
#else
  const int out_px = a.oplane > 0 ? a.obase + ((py & 1) * 2 + (px & 1)) * a.oplane + (py >> 1) * a.opitch + (px >> 1) : a.obase + py * a.opitch + px;
  UNROLL for (int j = 0; j < G; ++j) {
    const int m = nt * CO + 4 * j;
#if MODE == RES
    s[j] += x[((a.base + off(4) + p) * a.ps + (m >> 4) * a.cs + (m & 15)) >> 2];
#endif
    o[(out_px * a.ops + (m >> 4) * a.ocs + (m & 15)) >> 2] = lrelu(s[j]);
  }
#endif
}
