// What neon.h takes from the instructions of 64 bits, made of those of ARMv7 with NEON and VFPv4: the same names and the same results. Included by neon.h
// inside its namespace.
using float64x2_t = float32x4_t;  // only carried from a load to a cast
inline float32x4_t vreinterpretq_f64_u8(uint8x16_t v) { return vreinterpretq_f32_u8(v); }
inline float32x4_t vreinterpretq_f32_f64(float32x4_t v) { return v; }

// Without a vector instruction, number by number
inline float32x4_t vdivq_f32(float32x4_t v, float32x4_t w) { return float32x4_t{v[0] / w[0], v[1] / w[1], v[2] / w[2], v[3] / w[3]}; }
inline float32x4_t vsqrtq_f32(float32x4_t v) { return float32x4_t{__builtin_sqrtf(v[0]), __builtin_sqrtf(v[1]), __builtin_sqrtf(v[2]), __builtin_sqrtf(v[3])}; }

// Of a number and none the number
inline float32x4_t vminnmq_f32(float32x4_t v, float32x4_t w) { return vminq_f32(vbslq_f32(vceqq_f32(v, v), v, w), vbslq_f32(vceqq_f32(w, w), w, v)); }
inline float32x4_t vmaxnmq_f32(float32x4_t v, float32x4_t w) { return vmaxq_f32(vbslq_f32(vceqq_f32(v, v), v, w), vbslq_f32(vceqq_f32(w, w), w, v)); }

// To whole numbers. From 2^23 on a float is one; below that, adding 2^23 rounds to the nearest, to even between two
inline float32x4_t vrndnq_f32(float32x4_t v) {
  const float32x4_t large = vdupq_n_f32(8388608), size = vabsq_f32(v), rounded = vsubq_f32(vaddq_f32(size, large), large);
  const uint32x4_t sign = vdupq_n_u32(0x80000000);
  return vbslq_f32(vcltq_f32(size, large), vbslq_f32(sign, v, rounded), v);
}
inline float32x4_t vrndmq_f32(float32x4_t v) {
  const float32x4_t near = vrndnq_f32(v);
  return vbslq_f32(vcgtq_f32(near, v), vsubq_f32(near, vdupq_n_f32(1)), near);
}
inline int32x4_t vcvtnq_s32_f32(float32x4_t v) { return vcvtq_s32_f32(vrndnq_f32(v)); }

inline float32x4_t vpaddq_f32(float32x4_t v, float32x4_t w) {
  return vcombine_f32(vpadd_f32(vget_low_f32(v), vget_high_f32(v)), vpadd_f32(vget_low_f32(w), vget_high_f32(w)));
}
inline int32x4_t vpaddq_s32(int32x4_t v, int32x4_t w) {
  return vcombine_s32(vpadd_s32(vget_low_s32(v), vget_high_s32(v)), vpadd_s32(vget_low_s32(w), vget_high_s32(w)));
}
inline float32x4_t vzip1q_f32(float32x4_t v, float32x4_t w) { return vzipq_f32(v, w).val[0]; }
inline float32x4_t vzip2q_f32(float32x4_t v, float32x4_t w) { return vzipq_f32(v, w).val[1]; }
inline int32x4_t vzip1q_s32(int32x4_t v, int32x4_t w) { return vzipq_s32(v, w).val[0]; }
inline int32x4_t vzip2q_s32(int32x4_t v, int32x4_t w) { return vzipq_s32(v, w).val[1]; }
inline int64x2_t vzip1q_s64(int64x2_t v, int64x2_t w) { return vcombine_s64(vget_low_s64(v), vget_low_s64(w)); }
inline int64x2_t vzip2q_s64(int64x2_t v, int64x2_t w) { return vcombine_s64(vget_high_s64(v), vget_high_s64(w)); }
inline float32x4_t vuzp1q_f32(float32x4_t v, float32x4_t w) { return vuzpq_f32(v, w).val[0]; }
inline float32x4_t vuzp2q_f32(float32x4_t v, float32x4_t w) { return vuzpq_f32(v, w).val[1]; }
inline float32x4_t vtrn2q_f32(float32x4_t v, float32x4_t w) { return vtrnq_f32(v, w).val[1]; }

inline int32x4_t vmull_high_s16(int16x8_t v, int16x8_t w) { return vmull_s16(vget_high_s16(v), vget_high_s16(w)); }
inline int16x8_t vqmovn_high_s32(int16x4_t low, int32x4_t v) { return vcombine_s16(low, vqmovn_s32(v)); }
inline uint16x8_t vqmovun_high_s32(uint16x4_t low, int32x4_t v) { return vcombine_u16(low, vqmovun_s32(v)); }
inline uint8x16_t vqmovun_high_s16(uint8x8_t low, int16x8_t v) { return vcombine_u8(low, vqmovun_s16(v)); }
inline int32x4_t vmovl_high_s16(int16x8_t v) { return vmovl_s16(vget_high_s16(v)); }
inline uint32x4_t vmovl_high_u16(uint16x8_t v) { return vmovl_u16(vget_high_u16(v)); }

// A look into a table of 16 or 32 bytes; 0 where the place is beyond it
inline uint8x16_t vqtbl1q_u8(uint8x16_t from, uint8x16_t at) {
  const uint8x8x2_t table = {{vget_low_u8(from), vget_high_u8(from)}};
  return vcombine_u8(vtbl2_u8(table, vget_low_u8(at)), vtbl2_u8(table, vget_high_u8(at)));
}
inline uint8x16_t vqtbl2q_u8(uint8x16x2_t from, uint8x16_t at) {
  const uint8x8x4_t table = {{vget_low_u8(from.val[0]), vget_high_u8(from.val[0]), vget_low_u8(from.val[1]), vget_high_u8(from.val[1])}};
  return vcombine_u8(vtbl4_u8(table, vget_low_u8(at)), vtbl4_u8(table, vget_high_u8(at)));
}

inline int32_t vmaxvq_s32(int32x4_t v) {
  const int32x2_t two = vpmax_s32(vget_low_s32(v), vget_high_s32(v));
  return vget_lane_s32(vpmax_s32(two, two), 0);
}
inline int32_t vminvq_s32(int32x4_t v) {
  const int32x2_t two = vpmin_s32(vget_low_s32(v), vget_high_s32(v));
  return vget_lane_s32(vpmin_s32(two, two), 0);
}
inline uint32_t vmaxvq_u32(uint32x4_t v) {
  const uint32x2_t two = vpmax_u32(vget_low_u32(v), vget_high_u32(v));
  return vget_lane_u32(vpmax_u32(two, two), 0);
}
inline uint32x4_t vcltzq_s32(int32x4_t v) { return vcltq_s32(v, vdupq_n_s32(0)); }

#define vdupq_laneq_f32(v, k) vdupq_lane_f32((k) < 2 ? vget_low_f32(v) : vget_high_f32(v), (k) & 1)
#define vdupq_laneq_s32(v, k) vdupq_lane_s32((k) < 2 ? vget_low_s32(v) : vget_high_s32(v), (k) & 1)
#define vfmaq_lane_f32(sum, v, x, k) vfmaq_f32(sum, v, vdupq_lane_f32(x, k))
