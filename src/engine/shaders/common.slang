// Shared by the kernels. One source for Vulkan (SPIR-V) and WebGPU (WGSL, -DWEB); kernels.txt lists the kernels with their defines.
//
// EXACT: filtered samples computed from single texels in fp32 instead of the sampler's (8 fraction bits); tells filter error from mistakes.
// EMULATE: the matrix step written out per lane, for GPUs without it (tests on the server). Implies EXACT.
// CUBIC: how a Catmull-Rom sample is made: SAMPLER (its filter, Adreno), BILINEAR (9 bilinear samples), TEXELS (16)
#include "args.h"
#ifdef EMULATE
#define EXACT
#endif

#if defined(WEB)
#define ARGS(T, slot) [[vk::binding(slot)]] ConstantBuffer<T> a
#define UNROLL [ForceUnroll]  // WGSL has no such hint for the compiler behind it
#elif defined(EMULATE)
#define ARGS(T, slot) [[vk::push_constant]] ConstantBuffer<T, ScalarDataLayout> a
#define UNROLL [loop]  // lavapipe compiles loops in seconds and unrolled kernels in minutes
#else
#define ARGS(T, slot) [[vk::push_constant]] ConstantBuffer<T, ScalarDataLayout> a
#ifdef CONSTANT_FILTER  // set by kernels whose filter must land in constant registers: every index known, no loop left for the driver
#define UNROLL [ForceUnroll]
#else
#define UNROLL [unroll]
#endif
#endif
#define BIND(slot) [[vk::binding(slot)]]

// Images are sampled with coordinates in texels (texel i has its centre at i + 0.5), border clamped
#ifdef WEB
typedef Texture2D<float4> Map;
typedef Texture2D<uint4> Packed;  // fp16 pairs, read texel by texel
BIND(15) SamplerState linear_clamp;
#else
typedef Sampler2D<float4> Map;
typedef Sampler2D<uint4> Packed;
#endif
int2 size_of(Map t) {
  uint W, H;
  t.GetDimensions(W, H);
  return int2(int(W), int(H));
}
float4 bilinear(Map t, float2 u) {
#if defined(EXACT)
  const int2 n = size_of(t);
  u = clamp(u - 0.5, float2(0), float2(n - 1));
  const int2 i = int2(u), j = min(i + 1, n - 1);
  const float2 f = u - float2(i);
  return lerp(lerp(t.Load(int3(i, 0)), t.Load(int3(j.x, i.y, 0)), f.x), lerp(t.Load(int3(i.x, j.y, 0)), t.Load(int3(j, 0)), f.x), f.y);
#elif defined(WEB)
  return t.SampleLevel(linear_clamp, u / float2(size_of(t)), 0);
#else
  return t.SampleLevel(u, 0);
#endif
}

half4 lrelu(half4 v) { return max(v, v * half(0.2)); }
half4 unpack4(uint2 v) { return half4(bit_cast<half2>(v.x), bit_cast<half2>(v.y)); }
uint4 pack8(half4 p, half4 q) { return uint4(bit_cast<uint>(p.xy), bit_cast<uint>(p.zw), bit_cast<uint>(q.xy), bit_cast<uint>(q.zw)); }

// s += v * m, m[input channel][output channel]. Filters of the kernels that work per pixel are fp32 uniform buffers: on Adreno they sit in the constant
// registers for the whole launch, about 450 vec4 of them. (Its driver reads uniform buffers with fp16 members wrongly and does not list them, and
// unpacking pairs costs as much as the arithmetic.)
[ForceInline] void mad4(inout half4 s, half4 v, float4 m[4]) {
  s = fma(half4(v.x), half4(m[0]), s);
  s = fma(half4(v.y), half4(m[1]), s);
  s = fma(half4(v.z), half4(m[2]), s);
  s = fma(half4(v.w), half4(m[3]), s);
}
