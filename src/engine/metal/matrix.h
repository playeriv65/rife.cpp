// The step that conv.metal and encoder.metal are written with: C += A B for matrices of 8 x 8 that the 32 lanes of a SIMD-group hold together, C [pixel][output
// channel], A [pixel][input channel], B [input channel][output channel]. In hardware from Apple7 on (A14, M1).
#pragma once
#include <metal_stdlib>
using namespace metal;

#ifndef SUM
#define SUM float  // of the products, and what the matrices are computed in
#endif
typedef vec<SUM, 2> Sum2;
#define EACH _Pragma("clang loop unroll(full)")

// The two values that a lane holds are neighbours in a row. Which ones: as in MLX, BaseMMAFrag::get_coord (Copyright 2024 Apple Inc., MIT)
struct Place {
  short row, column;
};
inline Place place_of(ushort lane) {
  const short quad = lane / 4;
  return {short((quad & 4) + (lane / 2) % 4), short((quad & 2) * 2 + lane % 2 * 2)};
}

template <typename T>
inline simdgroup_matrix<T, 8, 8> matrix_of(vec<T, 2> held) {
  simdgroup_matrix<T, 8, 8> m;
  reinterpret_cast<thread vec<T, 2>&>(m.thread_elements()) = held;
  return m;
}
template <typename T>
inline vec<T, 2> held_of(thread simdgroup_matrix<T, 8, 8>& m) {
  return reinterpret_cast<thread vec<T, 2>&>(m.thread_elements());
}
typedef simdgroup_matrix<SUM, 8, 8> Matrix;

inline float2 lrelu(float2 v) { return max(v, 0.2f * v); }
