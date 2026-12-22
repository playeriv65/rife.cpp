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

float4 coarse_flow(float2 at) {
  if (BLOCKS == 0) return bilinear(flow0, at * 0.5);
  const float2 n = at * a.flow.to_net;
  float4 f = bilinear(flow0, n / a.flow.sj[0]) * a.flow.sj[0];
  if (BLOCKS > 1) f += bilinear(flow1, n / a.flow.sj[1]) * a.flow.sj[1];
  if (BLOCKS > 2) f += bilinear(flow2, n / a.flow.sj[2]) * a.flow.sj[2];
  if (BLOCKS > 3) f += bilinear(flow3, n / a.flow.sj[3]) * a.flow.sj[3];
  return f * a.flow.from_net.xyxy;
}
float4 fine_flow(float2 at) {
  if (FINE == 0) return float4(0);
  return bilinear(fine, at * a.flow.to_net) * a.flow.from_net.xyxy;
}

// A correction makes both frames show the same by moving them against each other, but not where one of them is sampled outside of its edges
bool inside(float2 at, float4 f) {
  const float4 p = at.xyxy + f;
  return all(p >= 0.5) && all(p <= a.flow.size.xyxy - 0.5);
}
float4 moved(float2 at, float4 f, float2 u) {
  const float4 g = f + float4(2.0 * a.flow.t * u, -2.0 * (1.0 - a.flow.t) * u);
  return inside(at, f) && inside(at, g) ? g : f;
}
float4 corrected(float2 at, float4 f) {
  if (STEPS > 0) f = moved(at, f, bilinear(u0, at / a.flow.cells.x).xy);
  if (STEPS > 1) f = moved(at, f, bilinear(u1, at / a.flow.cells.y).xy);
  return f;
}
