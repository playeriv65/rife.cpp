// Shared by the kernels. One source for Vulkan (SPIR-V), WebGPU (WGSL, -DWEB), CUDA (-DCUDA) and Metal (-DMETAL); kernels.txt lists the kernels with their defines,
// tests/test_targets.py those that WebGPU and Metal do not get yet.
//
// EXACT: filtered samples computed from single texels in fp32 instead of the sampler's (8 fraction bits); tells filter error from mistakes.
// EMULATE: the matrix step written out per lane, for GPUs without it (tests on the server). Implies EXACT.
#ifdef NO_FP16  // for GPUs and browsers without 16-bit arithmetic: computed in fp32; what is stored are values of fp16 all the same
#define half float
#define half2 float2
#define half3 float3
#define half4 float4
typedef float16_t Stored_half;  // what PICTURE has in memory: it may be written there, but not computed with
typedef vector<float16_t, 2> Stored_half2;
typedef vector<float16_t, 4> Stored_half4;
typedef uint Stored_uint;
typedef uint2 Stored_uint2;
typedef uint4 Stored_uint4;
#endif
#if !defined(CUDA) && !defined(METAL) && !defined(NO_FP16)
// Adreno GPUs before the 800s have a fused multiply-add of 32 bits only: an fma of 16-bit values converts all of them there and back, a quarter of the speed.
// Let the driver contract the pair where it can. A separate half product may underflow before the addition.
#define fma(x, y, z) ((x) * (y) + (z))
#endif
#include "args.h"
#ifdef EMULATE
#define EXACT
#endif

#if defined(WEB)
#define ARGS(T, slot) [[vk::binding(slot)]] ConstantBuffer<T> a
#define UNROLL [ForceUnroll]  // WGSL has no hint for the compiler behind it, and NVIDIA's gets sums in arrays wrong in nested loops
#elif defined(CUDA)
#define ARGS(T, slot) uniform T a  // among the parameters of the launch, as what Vulkan has in uniform buffers
#define UNROLL [unroll]
#elif defined(EMULATE)
#define ARGS(T, slot) [[vk::push_constant]] ConstantBuffer<T, ScalarDataLayout> a
#define UNROLL [loop]  // lavapipe compiles loops in seconds and unrolled kernels in minutes
#else
#define ARGS(T, slot) [[vk::push_constant]] ConstantBuffer<T, ScalarDataLayout> a
#ifdef CONSTANT_FILTER  // set by kernels whose filter or arrays must land in registers: every index known, no loop left for the driver
#define UNROLL [ForceUnroll]
#else
#define UNROLL [unroll]
#endif
#endif
#define BIND(slot) [[vk::binding(slot)]]
// What the lanes of a group share lies in its memory, or with IN_BUFFER in a buffer, where every group has a place: WebKit sets the memory of a group to zero
// before each group, one element after the other, which can take longer than the work (web/src/sharing.ts chooses)
#ifdef IN_BUFFER
[ForceInline]
void wait_for_group() {  // Slang's barrier for buffers is one for images too, which not every browser has
  __intrinsic_asm "storageBarrier(); workgroupBarrier()";
}
#else
#define wait_for_group GroupMemoryBarrierWithGroupSync
#endif
#if defined(WEB) || defined(METAL)
#define UNIFORM(T) ConstantBuffer<T>  // of vectors of 16 bytes only: they lie the same way everywhere
#ifdef WEB
#define GROUP_CONSTANT(id, name, value) static const int name = 770000 + id  // Slang has no such constant for the size of a group: web/build.mjs puts it in
#else
#define GROUP_CONSTANT(id, name, value) static const int name = value  // the size of a group cannot be chosen when the pipeline is made
#endif
#else
#ifdef CUDA
#define UNIFORM(T) uniform T
#else
#define UNIFORM(T) ConstantBuffer<T, Std140DataLayout>
#endif
#define GROUP_CONSTANT(id, name, value) [[vk::constant_id(id)]] const int name = value
#endif

// Images are sampled with coordinates in texels (texel i has its centre at i + 0.5), border clamped
#ifdef WEB
typedef Texture2D<float4> Map;
typedef Texture2D<uint4> Packed;  // fp16 pairs, read texel by texel
BIND(15) SamplerState linear_clamp;
#define OF_IMAGE [ForceInline]  // a function that gets an image: web/build.mjs has to see which one, to put its size in as a constant
#else
typedef Sampler2D<float4> Map;
typedef Sampler2D<uint4> Packed;
#define OF_IMAGE
#endif
OF_IMAGE int2 size_of(Map t) {
  uint W, H;
  t.GetDimensions(W, H);
  return int2(int(W), int(H));
}
OF_IMAGE float4 bilinear(Map t, float2 u) {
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

// The first value of a texel inside of the image
#ifdef METAL  // for Load Slang 2026.24 writes code that mixes up place and sampler; in the centre of a texel a sample is its value
#define TEXEL_OF(t, c) t.SampleLevel(float2(c) + 0.5, 0).x
#else
#define TEXEL_OF(t, c) t.Load(int3(c, 0)).x
#endif

// The value of texel c, zero outside of the image. `t` comes with a sampler that does that
OF_IMAGE float texel_or_zero(Map t, int2 c) {
#ifdef WEB
  return all(c >= 0) && all(c < size_of(t)) ? t.Load(int3(c, 0)).x : 0.0;
#else
  return t.SampleLevel(float2(c) + 0.5, 0).x;
#endif
}

#ifdef INPUT_RGB  // the network's picture has three colours
// The colours of texel c, zero outside of the image. `t` comes with a sampler that does that
OF_IMAGE float4 texels_or_zero(Map t, int2 c) {
#ifdef WEB
  return all(c >= 0) && all(c < size_of(t)) ? t.Load(int3(c, 0)) : float4(0);
#else
  return t.SampleLevel(float2(c) + 0.5, 0);
#endif
}
#endif

#ifdef BITS16  // of the planes of a frame
#define TEXEL [format("r16")]
#else
#define TEXEL [format("r8")]
#endif

// The luma of a frame, whose three planes are R, G, B (BT.709) or have it in the first one
#ifdef RGB
#define LUMA(planes, at) (0.2126 * bilinear(planes##0, at).x + 0.7152 * bilinear(planes##1, at).x + 0.0722 * bilinear(planes##2, at).x)
#else
#define LUMA(planes, at) bilinear(planes##0, at).x
#endif

// Four texels around u, a corner of them, as GatherRed returns them
OF_IMAGE float4 gathered(Map t, float2 u) {
#ifdef WEB
  return t.GatherRed(linear_clamp, u / float2(size_of(t)));
#else
  return t.GatherRed(u);
#endif
}

// Numbers that lanes change together. In WGSL that is a type of its own, with functions for every access
#ifdef WEB
#define SHARED Atomic<uint>
#define ADD(x, v) (x).add(v)
#define MIN(x, v) (x).min(v)
#define MAX(x, v) (x).max(v)
#define READ(x) (x).load()
#define WRITE(x, v) (x).store(v)
#else
#define SHARED uint
#define ADD(x, v) InterlockedAdd(x, v)
#define MIN(x, v) InterlockedMin(x, v)
#define MAX(x, v) InterlockedMax(x, v)
#define READ(x) (x)
#define WRITE(x, v) (x) = v
#endif

// The memory of an image, for a kernel that writes it. Vulkan: a buffer over rows of texels, `pitch` values each. WebGPU has no memory for both, but writes images.
// Slang knows no images of one and two fp16 there: they are called r32f and rg32f here, and the host of WebGPU puts r16float in where the device has it
#ifdef WEB
#define PICTURE(slot, T, texel, kind, name) BIND(slot) [format(kind)] WTexture2D<texel> name
#define PUT(name, at, pitch, v) name.Store(uint2(at), v)
#else
#ifdef NO_FP16
#define PICTURE(slot, T, texel, kind, name) BIND(slot) RWStructuredBuffer<Stored_##T> name
#else
#define PICTURE(slot, T, texel, kind, name) BIND(slot) RWStructuredBuffer<T> name
#endif
#define PUT(name, at, pitch, v) name[(at).y * (pitch) + (at).x] = v
#endif

#ifdef NO_FP16
float4 lrelu(float4 v) { return max(v, v * 0.2); }
float2 halves(uint v) { return unpackHalf2x16ToFloat(v); }
uint bits(float2 v) { return packHalf2x16(v); }
#else
half4 lrelu(half4 v) { return max(v, v * half(0.2)); }
float4 lrelu(float4 v) { return max(v, v * 0.2); }
half2 halves(uint v) { return bit_cast<half2>(v); }
uint bits(half2 v) { return bit_cast<uint>(v); }
#endif
half4 unpack4(uint2 v) { return half4(halves(v.x), halves(v.y)); }
uint4 pack8(half4 p, half4 q) { return uint4(bits(p.xy), bits(p.zw), bits(q.xy), bits(q.zw)); }

// Filters of the kernels that work per pixel are uniform buffers: values for 4 x 4 channels, [input channel][output channel], and the bias for 4 channels.
//   fp32 on Adreno: there they sit in the constant registers for the whole launch, about 450 vec4 of them. (Its driver reads uniform buffers with fp16 members
//   wrongly and does not list them, and unpacking pairs costs as much as the arithmetic.)
//   PAIRS of fp16 on all others, which use them as they are; converting fp32 values would cost every lane more than the arithmetic
//   FP32: on NVIDIA, sums in fp32 too, which are as fast there. Its driver 550.120 multiplies fp16 pairs from uniform buffers wrongly on a Quadro RTX 6000
#ifdef FP32
typedef float4 Sum4;
#else
typedef half4 Sum4;
#endif
#ifdef PAIRS
typealias Quad = uint4[2];
#define BIAS(n) uint4 b[((n) + 1) / 2]
#define BIAS_AT(j) unpack4((j) % 2 == 0 ? k.b[(j) / 2].xy : k.b[(j) / 2].zw)
[ForceInline] half4 column(Quad m, int i) { return unpack4(i % 2 == 0 ? m[i / 2].xy : m[i / 2].zw); }
#else
typealias Quad = float4[4];
#define BIAS(n) float4 b[n]
#define BIAS_AT(j) Sum4(k.b[j])
[ForceInline] Sum4 column(Quad m, int i) { return Sum4(m[i]); }
#endif
[ForceInline] void mad4(inout Sum4 s, half4 v, Quad m) {  // s += v * m
  const Sum4 x = Sum4(v);
  s = fma(Sum4(x.x), column(m, 0), s);
  s = fma(Sum4(x.y), column(m, 1), s);
  s = fma(Sum4(x.z), column(m, 2), s);
  s = fma(Sum4(x.w), column(m, 3), s);
}
