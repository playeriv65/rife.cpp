// Windows of a map of luma that begin anywhere between its pixels, W of them wide, with W even. Read four texels at a time: that costs a sampler as much as one
// bilinear sample. Two rows per step k = 0, 1, ...: those before and behind the row 2 k of texels, 2 k - 1 and 2 k; `above` is kept from step to step.

float grey(float sample) { return sample * a.range.x + a.range.y; }

// The four texels whose upper left one is c: upper left, upper right, lower left, lower right
OF_IMAGE half4 four(Map m, int2 c) {
#ifdef EXACT
  const int2 n = size_of(m) - 1;
  float4 v;
  UNROLL for (int i = 0; i < 4; ++i) v[i] = m.Load(int3(clamp(c + int2(i & 1, i >> 1), int2(0), n), 0)).x;
#else
  const float4 v = gathered(m, float2(c + 1)).wzxy;
#endif
  return half4(v * a.range.x + a.range.y);
}

[ForceInline] void rows<let W : int>(Map m, int2 corner, half2 f, int k, inout half above[W], out half before[W], out half behind[W]) {
  const int2 c = corner + int2(0, 2 * k);
  half2 q[W + 2];
  UNROLL for (int i = 0; i < W + 2; i += 2) {
    const half4 v = four(m, c + int2(i, 0));
    q[i] = v.xz;
    q[i + 1] = v.yw;
  }
  UNROLL for (int i = 0; i < W; ++i) {
    const half2 r = lerp(q[i], q[i + 1], half2(f.x));
    before[i] = lerp(above[i], r.x, f.y);
    behind[i] = lerp(r.x, r.y, f.y);
    above[i] = r.y;
  }
}
