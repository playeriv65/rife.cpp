// The flow of the output at any place of the frame, in frame pixels (x, y towards the first frame, x, y towards the second one), for correct.slang and
// output.slang. Included behind ARGS and FLOW_AT, the first of its seven bindings.
[[vk::constant_id(0)]] const int BLOCKS = 1;  // the flow of the blocks 0 to BLOCKS - 1; 0: what the correction at 1 / 2 resolution has stored of it
[[vk::constant_id(1)]] const int FINE = 0;    // 1: and of the full-resolution block
[[vk::constant_id(2)]] const int STEPS = 0;   // corrections on top of it
[[vk::binding(FLOW_AT)]] Map flow0;           // or the stored sum
[[vk::binding(FLOW_AT + 1)]] Map flow1;
[[vk::binding(FLOW_AT + 2)]] Map flow2;
[[vk::binding(FLOW_AT + 3)]] Map flow3;
[[vk::binding(FLOW_AT + 4)]] Map fine;
[[vk::binding(FLOW_AT + 5)]] Map u0;
[[vk::binding(FLOW_AT + 6)]] Map u1;

// What the maps hold for a place of the frame. The samples of several places are read before any of them is used: they do not wait for each other
struct Flow {
  float4 coarse, fine;
  float2 u0, u1;
};
[ForceInline] Flow flow_at(float2 at) {
  const float2 n = at * a.flow.to_net;
  Flow f = {float4(0), float4(0), float2(0), float2(0)};
  if (BLOCKS == 0) {
    f.coarse = bilinear(flow0, at * 0.5);
  } else {
    f.coarse = bilinear(flow0, n / a.flow.sj[0]) * a.flow.sj[0];
    if (BLOCKS > 1) f.coarse += bilinear(flow1, n / a.flow.sj[1]) * a.flow.sj[1];
    if (BLOCKS > 2) f.coarse += bilinear(flow2, n / a.flow.sj[2]) * a.flow.sj[2];
    if (BLOCKS > 3) f.coarse += bilinear(flow3, n / a.flow.sj[3]) * a.flow.sj[3];
    f.coarse *= a.flow.from_net.xyxy;
  }
  if (FINE == 1) f.fine = bilinear(fine, n) * a.flow.from_net.xyxy;
  if (STEPS > 0) f.u0 = bilinear(u0, at * a.flow.cells.x).xy;
  if (STEPS > 1) f.u1 = bilinear(u1, at * a.flow.cells.y).xy;
  return f;
}

// The largest distance of the two places from the middle of the frame, x and y
float2 distance(float2 at, float4 f) {
  const float4 p = abs(at.xyxy - 0.5 * a.flow.size.xyxy + f);
  return max(p.xy, p.zw);
}
// A correction makes both frames show the same by moving them against each other, but not where one of them is sampled outside of its edges
float4 moved(float2 at, float4 f, float2 u) {
  const float4 g = f + float4(2.0 * a.flow.t * u, (2.0 * a.flow.t - 2.0) * u);
  const float2 far = max(distance(at, f), distance(at, g)), edge = 0.5 * a.flow.size - 0.5;
  return select((far.x <= edge.x) & (far.y <= edge.y), g, f);
}
[ForceInline] float4 corrected(float2 at, Flow f) {
  float4 g = f.coarse + f.fine;
  if (STEPS > 0) g = moved(at, g, f.u0);
  if (STEPS > 1) g = moved(at, g, f.u1);
  return g;
}
