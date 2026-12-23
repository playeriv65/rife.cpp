// The flow of the output at any place of the frame, in frame pixels (x, y towards the first frame, x, y towards the second one), for correct.slang and
// output.slang. Included behind ARGS and FLOW_AT, the first of its six bindings.
[[vk::constant_id(0)]] const int BLOCKS = 1;  // the flow of the blocks 0 to BLOCKS - 1; 0: what the correction at 1 / 2 resolution has stored of it
[[vk::constant_id(1)]] const int FINE = 0;    // 1: and of the full-resolution block; 4: of it too, on a grid of 1 / 4, which makes it part of the coarse sum
[[vk::constant_id(2)]] const int CORRECTED = 0;  // 1: and the correction so far
[[vk::binding(FLOW_AT)]] Map flow0;           // or the stored sum
[[vk::binding(FLOW_AT + 1)]] Map flow1;
[[vk::binding(FLOW_AT + 2)]] Map flow2;
[[vk::binding(FLOW_AT + 3)]] Map flow3;
[[vk::binding(FLOW_AT + 4)]] Map fine;
[[vk::binding(FLOW_AT + 5)]] Map correction;

// What the maps hold for a place of the frame. The samples of several places are read before any of them is used: they do not wait for each other
struct Flow {
  float4 coarse, fine;
  float2 u;
};
[ForceInline] Flow flow_at(float2 at) {
  const float2 n = at * a.flow.to_net;
  Flow f = {float4(0), float4(0), float2(0)};
  if (BLOCKS == 0) {
    f.coarse = bilinear(flow0, at * 0.5);
  } else {
    f.coarse = bilinear(flow0, n / a.flow.sj[0]) * a.flow.sj[0];
    if (BLOCKS > 1) f.coarse += bilinear(flow1, n / a.flow.sj[1]) * a.flow.sj[1];
    if (BLOCKS > 2) f.coarse += bilinear(flow2, n / a.flow.sj[2]) * a.flow.sj[2];
    if (BLOCKS > 3) f.coarse += bilinear(flow3, n / a.flow.sj[3]) * a.flow.sj[3];
    if (FINE > 1) f.coarse += bilinear(fine, n / float(FINE));
    f.coarse *= a.flow.from_net.xyxy;
  }
  if (FINE == 1) f.fine = bilinear(fine, n) * a.flow.from_net.xyxy;
  if (CORRECTED == 1) f.u = bilinear(correction, at * a.flow.cells).xy;
  return f;
}
// A correction for time t moves both frames against each other, each by its share: the closer frame less
float4 shared(float2 u, float t) { return float4(2.0 * t * u, (2.0 * t - 2.0) * u); }
