// What a block above full resolution reads at one pixel of its grid: the 2 x 2 taps in the centre of its s x s cell (their mean is the network's bilinear resize
// by 1 / s of the warped planes); every read is a filtered sample. No warped or enlarged map is ever stored.
// The includer declares I0, I1, F0, F1, `feature` and `cell_flow`, the sum of the flows of the blocks before at a place of the picture.
// lum: of both frames; with INPUT_RGB their red, and `colours` green and blue. flow: in pixels of the block's grid.
[ForceInline] void cell_taps(float2 corner, int s, out float4 f0, out float4 f1, out float2 lum, out half4 colours, out float4 flow) {
  float4 at[4], fc = 0;  // the taps' positions in both frames
  UNROLL for (int k = 0; k < 4; ++k) {
    const float2 u = corner + float2(k & 1, k >> 1) - 0.5;
    const float4 f = cell_flow(u);
    fc += f;
    at[k] = u.xyxy + f;
  }
  // The taps of one image follow each other: they share texels, which are gone from the cache when the other images come in between
  f0 = feature(F0, at[0].xy), f1 = feature(F1, at[0].zw);
#ifdef INPUT_RGB
  float3 p0 = bilinear(I0, at[0].xy).xyz, p1 = bilinear(I1, at[0].zw).xyz;
#else
  lum = float2(bilinear(I0, at[0].xy).x, bilinear(I1, at[0].zw).x);
#endif
  UNROLL for (int k = 1; k < 4; ++k) f0 += feature(F0, at[k].xy);
  UNROLL for (int k = 1; k < 4; ++k) f1 += feature(F1, at[k].zw);
#ifdef INPUT_RGB
  UNROLL for (int k = 1; k < 4; ++k) p0 += bilinear(I0, at[k].xy).xyz;
  UNROLL for (int k = 1; k < 4; ++k) p1 += bilinear(I1, at[k].zw).xyz;
  lum = float2(p0.x, p1.x);
  colours = half4(float4(p0.yz, p1.yz) * 0.25);
#else
  UNROLL for (int k = 1; k < 4; ++k) lum.x += bilinear(I0, at[k].xy).x;
  UNROLL for (int k = 1; k < 4; ++k) lum.y += bilinear(I1, at[k].zw).x;
  colours = half4(0);
#endif
  f0 *= 0.25;
  f1 *= 0.25;
  lum *= 0.25;
  flow = fc * (0.25 / float(s));
}
