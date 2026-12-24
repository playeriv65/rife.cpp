// What the kernels that Slang has translated (build.py) use instead of Slang's own functions. Included behind its header
#pragma once

template <class T>
__device__ __forceinline__ T rife_sampled(CUtexObject image, float x, float y, float) {  // the images have one level
  return tex2D<T>(image, x, y);
}

// The matrix step 16 x 16 x 16. Slang's needs the instruction with 16 inputs, which Turing lacks: there it is two with 8, on the same registers
template <class A, class B, class C>
__device__ __forceinline__ C rife_matrix_step(const A& a, const B& b, const C& c) {
#if __CUDA_ARCH__ >= 800
  return Slang_CUDA_WMMA::coopMatMulAdd<__half, __half, float, float, 16, 16, 16, false>(a, b, c);
#else
  C d = c;
#pragma unroll
  for (int i = 0; i < 4; ++i) {  // [half of the outputs][half of the inputs]
    uint32_t* const s = d.regs + i / 2 * 4;
    asm volatile("mma.sync.aligned.m16n8k8.row.col.f32.f16.f16.f32 {%0, %1, %2, %3}, {%4, %5}, {%6}, {%0, %1, %2, %3};"
                 : "+r"(s[0]), "+r"(s[1]), "+r"(s[2]), "+r"(s[3])
                 : "r"(a.regs[i % 2 * 2]), "r"(a.regs[i % 2 * 2 + 1]), "r"(b.regs[i]));
  }
  return d;
#endif
}
