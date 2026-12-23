// How well a block of W x W pixels of the frame fits, if it moves by v between the frames and is seen at time t: the mean difference. At half size, which costs a third.
// Behind the arguments, I0 and I1
#include "window.slang"
float difference<let FULL : int>(int2 corner, float2 v, float t) {
  static const int W = FULL / 2;
  const float2 p = 0.5 * (float2(corner) - v * t), q = 0.5 * (float2(corner) + v * (1.0 - t)), c = floor(p), d = floor(q);
  half x[W], y[W];
  UNROLL for (int i = 0; i < W; ++i) x[i] = y[i] = 0;
  float sum = 0;
  UNROLL for (int k = 0; k <= W / 2; ++k) {
    half m[2][W], n[2][W];
    rows<W>(I0, int2(c), half2(p - c), k, x, m[0], m[1]);
    rows<W>(I1, int2(d), half2(q - d), k, y, n[0], n[1]);
    UNROLL for (int s = 0; s < 2; ++s)
      if (2 * k - 1 + s >= 0 && 2 * k - 1 + s < W) UNROLL for (int i = 0; i < W; ++i) sum += float(abs(m[s][i] - n[s][i]));
  }
  return sum / float(W * W);
}
