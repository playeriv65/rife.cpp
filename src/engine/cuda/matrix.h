// The step of the tensor cores that conv.cu and encoder.cu are written with: C += A B on fp16 with sums in fp32, C [16 pixels][8 output channels], over 32
// inputs.
//
// A lane does not hold the rows and columns that the instruction names but 8 values that are neighbours in memory, one load: its inputs are 8 part ... 8 part +
// 7
// (`part`: lane % 4). The instruction pairs them differently, and the sum over all inputs is the same, because A and B are held alike. Of a wave's lanes
//   A   pixels `row` and `row` + 8 (`row`: lane / 4)
//   B   output channel `row`
//   C   those two pixels, output channels 2 part and 2 part + 1
#pragma once
#include <cstdint>

#include <cuda_fp16.h>

#define FN __device__ __forceinline__
#define EACH _Pragma("unroll")

FN void matrix_step(float2 (&c)[2], uint4 a, uint4 b, uint4 f) {  // the first pixel's inputs, the other one's, the filter
#define STEP(shape, A, B, ...)                                                                                        \
  asm volatile("mma.sync.aligned." shape ".row.col.f32.f16.f16.f32 {%0, %1, %2, %3}, " A ", " B ", {%0, %1, %2, %3};" \
               : "+f"(c[0].x), "+f"(c[0].y), "+f"(c[1].x), "+f"(c[1].y)                                               \
               : __VA_ARGS__)
#if __CUDA_ARCH__ >= 800
  STEP("m16n8k16", "{%4, %5, %6, %7}", "{%8, %9}", "r"(a.x), "r"(b.x), "r"(a.y), "r"(b.y), "r"(f.x), "r"(f.y));
  STEP("m16n8k16", "{%4, %5, %6, %7}", "{%8, %9}", "r"(a.z), "r"(b.z), "r"(a.w), "r"(b.w), "r"(f.z), "r"(f.w));
#else
  STEP("m16n8k8", "{%4, %5}", "{%6}", "r"(a.x), "r"(b.x), "r"(f.x));
  STEP("m16n8k8", "{%4, %5}", "{%6}", "r"(a.y), "r"(b.y), "r"(f.y));
  STEP("m16n8k8", "{%4, %5}", "{%6}", "r"(a.z), "r"(b.z), "r"(f.z));
  STEP("m16n8k8", "{%4, %5}", "{%6}", "r"(a.w), "r"(b.w), "r"(f.w));
#endif
#undef STEP
}

FN uint4 load(const __half* p) {
  uint4 v;
  asm volatile("ld.global.v4.u32 {%0, %1, %2, %3}, [%4];" : "=r"(v.x), "=r"(v.y), "=r"(v.z), "=r"(v.w) : "l"(p));
  return v;
}
FN uint4 load_shared(const uint4* p) {
  uint4 v;
  asm volatile("ld.shared.v4.u32 {%0, %1, %2, %3}, [%4];"
               : "=r"(v.x), "=r"(v.y), "=r"(v.z), "=r"(v.w)
               : "r"(static_cast<uint32_t>(__cvta_generic_to_shared(p))));
  return v;
}
FN float2 values(const __half* p) { return __half22float2(*reinterpret_cast<const __half2*>(p)); }
FN void put(__half* p, float2 v) { *reinterpret_cast<__half2*>(p) = __floats2half2_rn(v.x, v.y); }
FN float2 lrelu(float2 v) { return make_float2(fmaxf(v.x, 0.2f * v.x), fmaxf(v.y, 0.2f * v.y)); }
FN float2 operator+(float2 a, float2 b) { return make_float2(a.x + b.x, a.y + b.y); }
