// What the kernels that do a block's input and its first convolution (head.slang, conv_shared.slang) read: the pictures, and the maps of the block before it
[[vk::constant_id(FEATURE_STRIDE_ID)]] const int FEATURE_STRIDE = 1;  // 2: features have half the width and height
[[vk::constant_id(FLOWS_ID)]] const int FLOWS = 4;                    // maps whose sum is the flow
OF_IMAGE float4 feature(Map t, float2 u) { return bilinear(t, FEATURE_STRIDE == 2 ? u * 0.5 : u); }  // at a place of the picture
BIND(0) Map I0;  // luma
BIND(1) Map I1;
BIND(2) Map F0;
BIND(3) Map F1;
BIND(6) Map mask_map;
BIND(7) Map g0;
BIND(8) Map g1;
BIND(9) Map flow0;
BIND(10) Map flow1;
BIND(11) Map flow2;
BIND(12) Map flow3;

float4 flow_at(float2 u) {
  float4 f = bilinear(flow0, u / a.sj[0]) * a.sj[0];
  if (FLOWS > 1) f = f + bilinear(flow1, u / a.sj[1]) * a.sj[1];
  if (FLOWS > 2) f = f + bilinear(flow2, u / a.sj[2]) * a.sj[2];
  if (FLOWS > 3) f = f + bilinear(flow3, u / a.sj[3]) * a.sj[3];
  return f;
}
