// The loops for processors with AVX2, FMA and F16C (Intel from Haswell, 2013, AMD from Zen on). The only file that is compiled for them: no header of the C++
// library but those of plain types, see kernels.h.
#include <immintrin.h>

#include "kernels.h"

namespace cpu {
namespace {

// Eight numbers from anywhere. Not by the instruction for it, which is slow on processors of Intel since 2023, when their microcode closed a leak in it
// (Gather Data Sampling)
inline __m256 gathered(const float* from, __m256i at) {
  alignas(32) int i[8];
  _mm256_store_si256(reinterpret_cast<__m256i*>(i), at);
  const auto two = [&](int a, int b) { return _mm_unpacklo_ps(_mm_load_ss(from + i[a]), _mm_load_ss(from + i[b])); };
  return _mm256_insertf128_ps(_mm256_castps128_ps256(_mm_movelh_ps(two(0, 1), two(2, 3))), _mm_movelh_ps(two(4, 5), two(6, 7)), 1);
}
inline __m256i gathered(const int16_t* from, __m256i at) {  // two samples each
  alignas(32) int i[8];
  _mm256_store_si256(reinterpret_cast<__m256i*>(i), at);
  const auto one = [&](int k) { return _mm_castps_si128(_mm_load_ss(reinterpret_cast<const float*>(from + i[k]))); };
  const auto four = [&](int k) { return _mm_unpacklo_epi64(_mm_unpacklo_epi32(one(k), one(k + 1)), _mm_unpacklo_epi32(one(k + 2), one(k + 3))); };
  return _mm256_inserti128_si256(_mm256_castsi128_si256(four(0)), four(4), 1);
}
inline int least_of_all(__m256i v) {  // of numbers from 0 to 65535
  return _mm_cvtsi128_si32(_mm_minpos_epu16(_mm_packus_epi32(_mm256_castsi256_si128(v), _mm256_extracti128_si256(v, 1)))) & 0xffff;
}
inline bool none(__m256i v) { return _mm256_testz_si256(v, v); }
inline bool any_negative(__m256i v) { return _mm256_movemask_ps(_mm256_castsi256_ps(v)); }
inline __m256 nearest(__m256 v) { return _mm256_round_ps(v, _MM_FROUND_TO_NEAREST_INT | _MM_FROUND_NO_EXC); }
inline __m256i in_order(__m256i v) { return _mm256_permute4x64_epi64(v, 0xd8); }  // what an instruction made of two vectors, half by half
inline __m256i pairs_turned(__m256i v) { return _mm256_shufflehi_epi16(_mm256_shufflelo_epi16(v, 0xb1), 0xb1); }  // two halves of 32 bits change places

// 16 registers: 12 sums, 2 values of the filter and one of the map
constexpr int kTile = 6;
using Inputs = const float*;
inline Inputs two_inputs(const float* x) { return x; }
inline Inputs one_input(const float* x) { return x; }
template <int k>
inline __m256 plus(__m256 sum, Inputs x, __m256 f) {
  return _mm256_fmadd_ps(_mm256_broadcast_ss(x + k), f, sum);
}

}  // namespace
}  // namespace cpu

#include "loops.h"

const cpu::Kernels& cpu::avx2() { return kLoops; }
