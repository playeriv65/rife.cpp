// A sample of the planes of a frame anywhere between their pixels, for output.slang and opponents/beside.slang. Included behind the arguments, with `inv` and `gain`
[[vk::constant_id(3)]] const int FILTER = 0;
#define BILINEAR 0
#define CATMULL_ROM 1          // from nine bilinear samples
#define CATMULL_ROM_SAMPLER 2  // the sampler's own (Adreno)
#define BSPLINE 3              // from four bilinear samples of the coefficients (coefficients.slang)

// The two middle taps of a Catmull-Rom filter, and both pairs of a B-spline, have weights of one sign: they are one bilinear sample between them
OF_IMAGE float3 sampled(Map t, float2 u) {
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
