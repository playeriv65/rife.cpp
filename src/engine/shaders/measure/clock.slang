// The clock of the shader cores while other work runs. A wave does `n` rounds of dependent arithmetic, notes the steady timer (Device::tick_ns, the one
// of the timestamps) and its cycle counter (20 bits on AMD), and repeats that `marks` times. On a queue of its own it follows the work of the other one.
#include "common.slang"
struct ClockArgs { int n, marks; };
ARGS(ClockArgs, 1);
BIND(0) RWStructuredBuffer<uint2> o;  // [mark] ticks, cycles

uint cycles() {
  return spirv_asm {
    OpCapability ShaderClockKHR;
    OpExtension "SPV_KHR_shader_clock";
    %scope = OpConstant $$uint 3;
    %both:$$uint2 = OpReadClockKHR %scope;
    result:$$uint = OpCompositeExtract %both 0;
  };
}
uint ticks() {
  return spirv_asm {
    OpCapability ShaderClockKHR;
    OpExtension "SPV_KHR_shader_clock";
    %scope = OpConstant $$uint 1;
    %both:$$uint2 = OpReadClockKHR %scope;
    result:$$uint = OpCompositeExtract %both 0;
  };
}

[shader("compute")]
[numthreads(64, 1, 1)]
void main(uint lane : SV_GroupIndex) {
  float v = 1.0 + 1e-7 * float(lane);
  [loop] for (int m = 0; m < a.marks; ++m) {
    if (lane == 0) o[m] = uint2(ticks(), cycles() + uint(v == 1234.5));
    [loop] for (int k = 0; k < a.n; ++k)
      UNROLL for (int r = 0; r < 16; ++r) v = v * 0.999 + 1e-3;
  }
  if (lane == 0 && v == 1234.5) o[0] = uint2(0);
}
