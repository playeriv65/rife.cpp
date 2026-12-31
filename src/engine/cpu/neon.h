// The vectors of loops.h for processors of ARM with NEON: all with 64 bits, and those with 32 that also have VFPv4. A vector of 8 numbers is two registers of
// 4. The names are Intel's, because the loops were written with them; here is what the loops use, and no more.
#pragma once
#include <arm_neon.h>

#include "kernels.h"

namespace cpu {
namespace {

#ifndef __aarch64__
#include "neon32.h"
#endif

struct __m256 {
  float32x4_t a, b;
};
struct __m256i {
  int32x4_t a, b;
};
using __m128 = float32x4_t;
using __m128i = int32x4_t;
using __m128d = float64x2_t;
using __m64 = float32x2_t;

inline uint32x4_t bits(float32x4_t v) { return vreinterpretq_u32_f32(v); }
inline float32x4_t floats(uint32x4_t v) { return vreinterpretq_f32_u32(v); }
inline int32x4_t whole(uint32x4_t v) { return vreinterpretq_s32_u32(v); }
inline int16x8_t halves(int32x4_t v) { return vreinterpretq_s16_s32(v); }
inline int32x4_t whole(int16x8_t v) { return vreinterpretq_s32_s16(v); }
inline uint8x16_t bytes_of(int32x4_t v) { return vreinterpretq_u8_s32(v); }
// Numbers of places to the numbers of their bytes, for a look into a table
inline uint8x16_t table(int32x4_t i) { return bytes_of(vmlaq_s32(vdupq_n_s32(0x03020100), i, vdupq_n_s32(0x04040404))); }

// Both registers alike
#define BOTH(name, type, call) \
  inline type name(type v, type w) { return {call(v.a, w.a), call(v.b, w.b)}; }
#define SAME(name, type, call) \
  inline type name(type v, type w) { return call(v, w); }
BOTH(_mm256_add_ps, __m256, vaddq_f32)
BOTH(_mm256_sub_ps, __m256, vsubq_f32)
BOTH(_mm256_mul_ps, __m256, vmulq_f32)
BOTH(_mm256_div_ps, __m256, vdivq_f32)
BOTH(_mm256_min_ps, __m256, vminnmq_f32)  // of a number and none it is the number, as the loops have it
BOTH(_mm256_max_ps, __m256, vmaxnmq_f32)
BOTH(_mm256_hadd_ps, __m256, vpaddq_f32)
BOTH(_mm256_unpacklo_ps, __m256, vzip1q_f32)
BOTH(_mm256_unpackhi_ps, __m256, vzip2q_f32)
BOTH(_mm256_add_epi32, __m256i, vaddq_s32)
BOTH(_mm256_sub_epi32, __m256i, vsubq_s32)
BOTH(_mm256_mullo_epi32, __m256i, vmulq_s32)
BOTH(_mm256_min_epi32, __m256i, vminq_s32)
BOTH(_mm256_hadd_epi32, __m256i, vpaddq_s32)
BOTH(_mm256_and_si256, __m256i, vandq_s32)
BOTH(_mm256_or_si256, __m256i, vorrq_s32)
BOTH(_mm256_unpacklo_epi32, __m256i, vzip1q_s32)
BOTH(_mm256_unpackhi_epi32, __m256i, vzip2q_s32)
SAME(_mm_add_ps, __m128, vaddq_f32)
SAME(_mm_sub_ps, __m128, vsubq_f32)
SAME(_mm_mul_ps, __m128, vmulq_f32)
SAME(_mm_add_ss, __m128, vaddq_f32)  // only the first value is asked for
SAME(_mm_mul_ss, __m128, vmulq_f32)
SAME(_mm_min_ps, __m128, vminnmq_f32)
SAME(_mm_max_ps, __m128, vmaxnmq_f32)
SAME(_mm_add_epi32, __m128i, vaddq_s32)
SAME(_mm_mullo_epi32, __m128i, vmulq_s32)
SAME(_mm_min_epi32, __m128i, vminq_s32)
SAME(_mm_unpacklo_ps, __m128, vzip1q_f32)
#undef SAME

inline int32x4_t pairs_of_products(int32x4_t v, int32x4_t w) {
  return vpaddq_s32(vmull_s16(vget_low_s16(halves(v)), vget_low_s16(halves(w))), vmull_high_s16(halves(v), halves(w)));
}
inline int32x4_t rounded_products(int32x4_t v, int32x4_t w) { return whole(vqrdmulhq_s16(halves(v), halves(w))); }
inline int32x4_t add_halves(int32x4_t v, int32x4_t w) { return whole(vaddq_s16(halves(v), halves(w))); }
inline int32x4_t sub_halves(int32x4_t v, int32x4_t w) { return whole(vsubq_s16(halves(v), halves(w))); }
inline int32x4_t add_bytes(int32x4_t v, int32x4_t w) { return vreinterpretq_s32_u8(vaddq_u8(bytes_of(v), bytes_of(w))); }
inline int32x4_t packed(int32x4_t v, int32x4_t w) { return whole(vqmovn_high_s32(vqmovn_s32(v), w)); }
inline int32x4_t looked_up(int32x4_t v, int32x4_t i) { return vreinterpretq_s32_u8(vqtbl1q_u8(bytes_of(v), bytes_of(i))); }
inline int32x4_t greater(int32x4_t v, int32x4_t w) { return whole(vcgtq_s32(v, w)); }
inline int32x4_t low_of_both(int32x4_t v, int32x4_t w) { return vreinterpretq_s32_s64(vzip1q_s64(vreinterpretq_s64_s32(v), vreinterpretq_s64_s32(w))); }
inline int32x4_t high_of_both(int32x4_t v, int32x4_t w) { return vreinterpretq_s32_s64(vzip2q_s64(vreinterpretq_s64_s32(v), vreinterpretq_s64_s32(w))); }
BOTH(_mm256_madd_epi16, __m256i, pairs_of_products)
BOTH(_mm256_mulhrs_epi16, __m256i, rounded_products)
BOTH(_mm256_add_epi16, __m256i, add_halves)
BOTH(_mm256_sub_epi16, __m256i, sub_halves)
BOTH(_mm256_add_epi8, __m256i, add_bytes)
BOTH(_mm256_packs_epi32, __m256i, packed)
BOTH(_mm256_shuffle_epi8, __m256i, looked_up)
BOTH(_mm256_cmpgt_epi32, __m256i, greater)
BOTH(_mm256_unpacklo_epi64, __m256i, low_of_both)
#undef BOTH

inline __m256 _mm256_fmadd_ps(__m256 v, __m256 w, __m256 s) { return {vfmaq_f32(s.a, v.a, w.a), vfmaq_f32(s.b, v.b, w.b)}; }
inline __m256 _mm256_fnmadd_ps(__m256 v, __m256 w, __m256 s) { return {vfmsq_f32(s.a, v.a, w.a), vfmsq_f32(s.b, v.b, w.b)}; }
inline __m256 _mm256_fmsub_ps(__m256 v, __m256 w, __m256 s) { return _mm256_fmadd_ps(v, w, {vnegq_f32(s.a), vnegq_f32(s.b)}); }
inline __m128 _mm_fmadd_ps(__m128 v, __m128 w, __m128 s) { return vfmaq_f32(s, v, w); }
inline __m256 _mm256_sqrt_ps(__m256 v) { return {vsqrtq_f32(v.a), vsqrtq_f32(v.b)}; }
inline __m256 _mm256_floor_ps(__m256 v) { return {vrndmq_f32(v.a), vrndmq_f32(v.b)}; }
inline __m256 nearest(__m256 v) { return {vrndnq_f32(v.a), vrndnq_f32(v.b)}; }

// Memory
inline __m256 _mm256_loadu_ps(const float* p) { return {vld1q_f32(p), vld1q_f32(p + 4)}; }
inline __m256 _mm256_load_ps(const float* p) { return _mm256_loadu_ps(p); }
inline void _mm256_storeu_ps(float* p, __m256 v) { vst1q_f32(p, v.a), vst1q_f32(p + 4, v.b); }
inline void _mm256_store_ps(float* p, __m256 v) { _mm256_storeu_ps(p, v); }
inline __m256i _mm256_loadu_si256(const __m256i* p) {
  const auto* const at = reinterpret_cast<const uint8_t*>(p);
  return {vreinterpretq_s32_u8(vld1q_u8(at)), vreinterpretq_s32_u8(vld1q_u8(at + 16))};
}
inline __m256i _mm256_load_si256(const __m256i* p) { return _mm256_loadu_si256(p); }
inline void _mm256_storeu_si256(__m256i* p, __m256i v) {
  auto* const at = reinterpret_cast<uint8_t*>(p);
  vst1q_u8(at, bytes_of(v.a)), vst1q_u8(at + 16, bytes_of(v.b));
}
inline void _mm256_store_si256(__m256i* p, __m256i v) { _mm256_storeu_si256(p, v); }
inline __m128 _mm_loadu_ps(const float* p) { return vld1q_f32(p); }
inline void _mm_storeu_ps(float* p, __m128 v) { vst1q_f32(p, v); }
inline void _mm_store_ss(float* p, __m128 v) { vst1q_lane_f32(p, v, 0); }
inline __m128i _mm_loadu_si128(const __m128i* p) { return vreinterpretq_s32_u8(vld1q_u8(reinterpret_cast<const uint8_t*>(p))); }
inline void _mm_storeu_si128(__m128i* p, __m128i v) { vst1q_u8(reinterpret_cast<uint8_t*>(p), bytes_of(v)); }
inline void _mm_store_si128(__m128i* p, __m128i v) { _mm_storeu_si128(p, v); }
inline __m128i _mm_loadl_epi64(const __m128i* p) { return vreinterpretq_s32_u8(vcombine_u8(vld1_u8(reinterpret_cast<const uint8_t*>(p)), vdup_n_u8(0))); }
inline void _mm_storel_epi64(__m128i* p, __m128i v) { vst1_u8(reinterpret_cast<uint8_t*>(p), vget_low_u8(bytes_of(v))); }
inline __m128d _mm_load_sd(const double* p) { return vreinterpretq_f64_u8(vcombine_u8(vld1_u8(reinterpret_cast<const uint8_t*>(p)), vdup_n_u8(0))); }
inline __m128 _mm_loadh_pi(__m128 v, const __m64* p) { return vcombine_f32(vget_low_f32(v), vld1_f32(reinterpret_cast<const float*>(p))); }
// Only what the mask names is written: another thread may be writing beside it
inline void _mm256_maskstore_ps(float* p, __m256i mask, __m256 v) {
  if (vmaxvq_s32(vmaxq_s32(mask.a, mask.b)) < 0) {
    _mm256_storeu_ps(p, v);
    return;
  }
  int32_t wanted[8];
  float values[8];
  vst1q_s32(wanted, mask.a), vst1q_s32(wanted + 4, mask.b), _mm256_storeu_ps(values, v);
  for (int i = 0; i < 8; ++i)
    if (wanted[i] < 0) p[i] = values[i];
}

// Numbers
inline float32x4_t of_four(float a, float b, float c, float d) {
  const float v[4] = {a, b, c, d};
  return vld1q_f32(v);
}
inline int32x4_t of_four(int a, int b, int c, int d) {
  const int32_t v[4] = {a, b, c, d};
  return vld1q_s32(v);
}
inline __m256 _mm256_set1_ps(float v) { return {vdupq_n_f32(v), vdupq_n_f32(v)}; }
inline __m256 _mm256_setzero_ps() { return _mm256_set1_ps(0); }
inline __m256 _mm256_setr_ps(float a, float b, float c, float d, float e, float f, float g, float h) { return {of_four(a, b, c, d), of_four(e, f, g, h)}; }
inline __m256i _mm256_set1_epi32(int v) { return {vdupq_n_s32(v), vdupq_n_s32(v)}; }
inline __m256i _mm256_setzero_si256() { return _mm256_set1_epi32(0); }
inline __m256i _mm256_set1_epi16(int v) { return {whole(vdupq_n_s16(static_cast<int16_t>(v))), whole(vdupq_n_s16(static_cast<int16_t>(v)))}; }
inline __m256i _mm256_set1_epi64x(int64_t v) { return {vreinterpretq_s32_s64(vdupq_n_s64(v)), vreinterpretq_s32_s64(vdupq_n_s64(v))}; }
inline __m256i _mm256_setr_epi32(int a, int b, int c, int d, int e, int f, int g, int h) { return {of_four(a, b, c, d), of_four(e, f, g, h)}; }
inline __m256i _mm256_set_epi32(int h, int g, int f, int e, int d, int c, int b, int a) { return {of_four(a, b, c, d), of_four(e, f, g, h)}; }
inline __m128 _mm_set1_ps(float v) { return vdupq_n_f32(v); }
inline __m128 _mm_set_ss(float v) { return vsetq_lane_f32(v, vdupq_n_f32(0), 0); }
inline __m128 _mm_setzero_ps() { return vdupq_n_f32(0); }
inline __m128 _mm_setr_ps(float a, float b, float c, float d) { return of_four(a, b, c, d); }
inline __m128i _mm_set1_epi32(int v) { return vdupq_n_s32(v); }
inline __m128i _mm_setzero_si128() { return vdupq_n_s32(0); }
inline float _mm_cvtss_f32(__m128 v) { return vgetq_lane_f32(v, 0); }
inline int _mm_cvtsi128_si32(__m128i v) { return vgetq_lane_s32(v, 0); }
inline int _mm256_cvtsi256_si32(__m256i v) { return vgetq_lane_s32(v.a, 0); }

// From one kind to another
inline __m256i _mm256_cvtps_epi32(__m256 v) { return {vcvtnq_s32_f32(v.a), vcvtnq_s32_f32(v.b)}; }
inline __m256i _mm256_cvttps_epi32(__m256 v) { return {vcvtq_s32_f32(v.a), vcvtq_s32_f32(v.b)}; }
inline __m256 _mm256_cvtepi32_ps(__m256i v) { return {vcvtq_f32_s32(v.a), vcvtq_f32_s32(v.b)}; }
inline __m128i _mm_cvtps_epi32(__m128 v) { return vcvtnq_s32_f32(v); }
inline __m128i _mm_cvttps_epi32(__m128 v) { return vcvtq_s32_f32(v); }
inline __m128 _mm_cvtepi32_ps(__m128i v) { return vcvtq_f32_s32(v); }
inline __m256i _mm256_cvtepi16_epi32(__m128i v) { return {vmovl_s16(vget_low_s16(halves(v))), vmovl_high_s16(halves(v))}; }
inline __m256i _mm256_cvtepu16_epi32(__m128i v) {
  const uint16x8_t u = vreinterpretq_u16_s32(v);
  return {whole(vmovl_u16(vget_low_u16(u))), whole(vmovl_high_u16(u))};
}
inline __m256i _mm256_cvtepu8_epi32(__m128i v) { return _mm256_cvtepu16_epi32(vreinterpretq_s32_u16(vmovl_u8(vget_low_u8(bytes_of(v))))); }
inline __m128i _mm_packs_epi32(__m128i v, __m128i w) { return packed(v, w); }
inline __m128i _mm_packus_epi32(__m128i v, __m128i w) { return vreinterpretq_s32_u16(vqmovun_high_s32(vqmovun_s32(v), w)); }
inline __m128i _mm_packus_epi16(__m128i v, __m128i w) { return vreinterpretq_s32_u8(vqmovun_high_s16(vqmovun_s16(halves(v)), halves(w))); }
inline __m256 _mm256_castsi256_ps(__m256i v) { return {vreinterpretq_f32_s32(v.a), vreinterpretq_f32_s32(v.b)}; }
inline __m128 _mm_castpd_ps(__m128d v) { return vreinterpretq_f32_f64(v); }
inline __m128 _mm256_castps256_ps128(__m256 v) { return v.a; }
inline __m128i _mm256_castsi256_si128(__m256i v) { return v.a; }
inline __m256i _mm256_castsi128_si256(__m128i v) { return {v, v}; }
inline __m256 _mm256_castps128_ps256(__m128 v) { return {v, v}; }
inline __m256 _mm256_set_m128(__m128 b, __m128 a) { return {a, b}; }

// Masks
enum { _CMP_GE_OQ, _CMP_LE_OQ, _CMP_GT_OQ };
inline __m256 _mm256_cmp_ps(__m256 v, __m256 w, int how) {
  const auto one = [how](float32x4_t x, float32x4_t y) {
    return floats(how == _CMP_GE_OQ ? vcgeq_f32(x, y) : how == _CMP_LE_OQ ? vcleq_f32(x, y) : vcgtq_f32(x, y));
  };
  return {one(v.a, w.a), one(v.b, w.b)};
}
inline __m256 _mm256_and_ps(__m256 v, __m256 w) { return {floats(vandq_u32(bits(v.a), bits(w.a))), floats(vandq_u32(bits(v.b), bits(w.b)))}; }
inline __m256 _mm256_andnot_ps(__m256 v, __m256 w) { return {floats(vbicq_u32(bits(w.a), bits(v.a))), floats(vbicq_u32(bits(w.b), bits(v.b)))}; }
inline __m128 _mm_blendv_ps(__m128 v, __m128 w, __m128 mask) { return vbslq_f32(vcltzq_s32(vreinterpretq_s32_f32(mask)), w, v); }
inline __m256 _mm256_blendv_ps(__m256 v, __m256 w, __m256 mask) { return {_mm_blendv_ps(v.a, w.a, mask.a), _mm_blendv_ps(v.b, w.b, mask.b)}; }
inline __m256i _mm256_blendv_epi8(__m256i v, __m256i w, __m256i mask) {  // the masks of the loops are whole numbers
  return {vbslq_s32(vreinterpretq_u32_s32(mask.a), w.a, v.a), vbslq_s32(vreinterpretq_u32_s32(mask.b), w.b, v.b)};
}
inline bool none(__m256i v) { return !vmaxvq_u32(vreinterpretq_u32_s32(vorrq_s32(v.a, v.b))); }
inline bool any_negative(__m256i v) { return vminvq_s32(vminq_s32(v.a, v.b)) < 0; }
inline int least_of_all(__m256i v) { return vminvq_s32(vminq_s32(v.a, v.b)); }

// From place to place
inline __m128 _mm_movehl_ps(__m128 v, __m128 w) { return vcombine_f32(vget_high_f32(w), vget_high_f32(v)); }
inline __m128 _mm_movehdup_ps(__m128 v) { return vtrn2q_f32(v, v); }
inline __m128 _mm_permutevar_ps(__m128 v, __m128i i) { return vreinterpretq_f32_u8(vqtbl1q_u8(vreinterpretq_u8_f32(v), table(i))); }
inline __m256 _mm256_permutevar_ps(__m256 v, __m256i i) { return {_mm_permutevar_ps(v.a, i.a), _mm_permutevar_ps(v.b, i.b)}; }
inline __m256 _mm256_permutevar8x32_ps(__m256 v, __m256i i) {
  const uint8x16x2_t from = {{vreinterpretq_u8_f32(v.a), vreinterpretq_u8_f32(v.b)}};
  return {vreinterpretq_f32_u8(vqtbl2q_u8(from, table(i.a))), vreinterpretq_f32_u8(vqtbl2q_u8(from, table(i.b)))};
}
template <int k>
inline float32x4_t picked(float32x4_t v, float32x4_t w) {
  static_assert(k == 0x88 || k == 0xdd || k == 0x44 || k == 0xee || k == 0 || k == 0x55 || k == 0xaa || k == 0xff, "not used by the loops");
  if constexpr (k == 0x88) return vuzp1q_f32(v, w);
  if constexpr (k == 0xdd) return vuzp2q_f32(v, w);
  if constexpr (k == 0x44) return vcombine_f32(vget_low_f32(v), vget_low_f32(w));
  if constexpr (k == 0xee) return vcombine_f32(vget_high_f32(v), vget_high_f32(w));
  if constexpr (k == 0) return vdupq_laneq_f32(v, 0);  // the loops give the same for both
  if constexpr (k == 0x55) return vdupq_laneq_f32(v, 1);
  if constexpr (k == 0xaa) return vdupq_laneq_f32(v, 2);
  if constexpr (k == 0xff) return vdupq_laneq_f32(v, 3);
}
template <int k>
inline __m256 picked(__m256 v, __m256 w) {
  return {picked<k>(v.a, w.a), picked<k>(v.b, w.b)};
}
template <int k, class V>  // the lower half of the result is half k & 3 of the two, the upper one half k >> 4
inline V halves_of(V v, V w) {
  const auto one = [&](int i) { return i == 0 ? v.a : i == 1 ? v.b : i == 2 ? w.a : w.b; };
  return {one(k & 3), one(k >> 4)};
}
template <int k, class V, class H>
inline V with_half(V v, H h) {
  return k ? V{v.a, h} : V{h, v.b};
}
template <int k>
inline __m256i shifted_left(__m256i v) {
  return {vshlq_n_s32(v.a, k), vshlq_n_s32(v.b, k)};
}
template <int k>
inline __m256i shifted_right(__m256i v) {
  return {vshrq_n_s32(v.a, k), vshrq_n_s32(v.b, k)};
}
template <int k>
inline __m256i shifted_right_unsigned(__m256i v) {
  return {whole(vshrq_n_u32(vreinterpretq_u32_s32(v.a), k)), whole(vshrq_n_u32(vreinterpretq_u32_s32(v.b), k))};
}
template <int k>
inline __m256i four_alike(__m256i v) {
  static_assert(k == 0 || k == 0xff, "not used by the loops");
  return {vdupq_laneq_s32(v.a, k & 3), vdupq_laneq_s32(v.b, k & 3)};
}
template <int k>
inline __m256i odd_halves(__m256i v, __m256i w) {  // of w, the others of v
  static_assert(k == 0xaa, "not used by the loops");
  const uint32x4_t upper = vdupq_n_u32(0xffff0000);
  return {vbslq_s32(upper, w.a, v.a), vbslq_s32(upper, w.b, v.b)};
}
#define _mm_shuffle_ps(v, w, k) picked<k>(v, w)
#define _mm256_shuffle_ps(v, w, k) picked<k>(v, w)
#define _mm256_shuffle_epi32(v, k) four_alike<k>(v)
#define _mm256_blend_epi16(v, w, k) odd_halves<k>(v, w)
#define _mm256_permute2f128_ps(v, w, k) halves_of<k>(v, w)
#define _mm256_permute2x128_si256(v, w, k) halves_of<k>(v, w)
#define _mm256_insertf128_ps(v, h, k) with_half<k>(v, h)
#define _mm256_inserti128_si256(v, h, k) with_half<k>(v, h)
#define _mm256_extractf128_ps(v, k) ((k) ? (v).b : (v).a)
#define _mm256_extracti128_si256(v, k) ((k) ? (v).b : (v).a)
#define _mm256_slli_epi32(v, k) shifted_left<k>(v)
#define _mm256_srai_epi32(v, k) shifted_right<k>(v)
#define _mm256_srli_epi32(v, k) shifted_right_unsigned<k>(v)

// See avx2.cpp
inline __m256i in_order(__m256i v) { return {low_of_both(v.a, v.b), high_of_both(v.a, v.b)}; }
inline __m256i pairs_turned(__m256i v) { return {whole(vrev32q_s16(halves(v.a))), whole(vrev32q_s16(halves(v.b)))}; }

template <class T>  // 4 bytes at each place, which counts in T
inline int32x4_t four_from(const T* from, int32x4_t at) {
  const auto one = [&](int i) {  // the address may be that of a sample of 2 bytes, which a load of 4 may not assume with 32 bits
    int32_t v = 0;
    __builtin_memcpy(&v, from + i, 4);
    return v;
  };
  int32x4_t v = vdupq_n_s32(one(vgetq_lane_s32(at, 0)));
  v = vsetq_lane_s32(one(vgetq_lane_s32(at, 1)), v, 1), v = vsetq_lane_s32(one(vgetq_lane_s32(at, 2)), v, 2);
  return vsetq_lane_s32(one(vgetq_lane_s32(at, 3)), v, 3);
}
inline __m256 gathered(const float* from, __m256i at) { return {vreinterpretq_f32_s32(four_from(from, at.a)), vreinterpretq_f32_s32(four_from(from, at.b))}; }
inline __m256i gathered(const int16_t* from, __m256i at) { return {four_from(from, at.a), four_from(from, at.b)}; }  // two samples each

#ifdef __aarch64__
// 32 registers: 20 sums, the inputs of 5 places, two by two, and 4 of the filter
constexpr int kTile = 5;
#else
// 16 registers: 12 sums, 2 of the filter and the inputs of 3 places
constexpr int kTile = 3;
#endif
using Inputs = float32x2_t;
inline Inputs two_inputs(const float* x) { return vld1_f32(x); }
inline Inputs one_input(const float* x) { return vld1_dup_f32(x); }
template <int k>
inline __m256 plus(__m256 sum, Inputs x, __m256 f) {
  return {vfmaq_lane_f32(sum.a, f.a, x, k), vfmaq_lane_f32(sum.b, f.b, x, k)};
}

}  // namespace
}  // namespace cpu
