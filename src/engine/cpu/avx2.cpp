// The loops for processors with AVX2, FMA and F16C (Intel from Haswell, 2013, AMD from Zen on). The only file that is compiled for them: no header of the C++
// library but those of plain types, see kernels.h.
#include <immintrin.h>

#include "kernels.h"

// A function that is not made a part of its caller
#ifdef _MSC_VER
#define APART __declspec(noinline)
#else
#define APART __attribute__((noinline))
#endif

namespace cpu {
namespace {

using F = __m256;
using I = __m256i;

inline int least(int a, int b) { return a < b ? a : b; }
inline int most(int a, int b) { return a > b ? a : b; }
inline float least(float a, float b) { return a < b ? a : b; }
inline float most(float a, float b) { return a > b ? a : b; }
inline F all(float v) { return _mm256_set1_ps(v); }
inline F clamped(F v, F low, F high) { return _mm256_min_ps(_mm256_max_ps(v, low), high); }
inline __m128 lerp(__m128 a, __m128 b, __m128 t) { return _mm_fmadd_ps(_mm_sub_ps(b, a), t, a); }
inline F lerp(F a, F b, F t) { return _mm256_fmadd_ps(_mm256_sub_ps(b, a), t, a); }

// ------------------------------------------------------------------------------------------------ layers

// Written out for every number of places: 12 sums, 2 values of the filter and one of the map are what 16 registers hold. Of the four instructions that a core
// starts per cycle the sums and what they read take nearly all: hence two inputs per round, and two places from which an address reaches the others
#define PLACES1(DO) DO(0)
#define PLACES2(DO) PLACES1(DO) DO(1)
#define PLACES3(DO) PLACES2(DO) DO(2)
#define PLACES4(DO) PLACES3(DO) DO(3)
#define PLACES5(DO) PLACES4(DO) DO(4)
#define PLACES6(DO) PLACES5(DO) DO(5)
#define INPUT(p, i) _mm256_broadcast_ss(((p) < 3 ? q : r) + (p) % 3 * step + (i))
#define BEGIN(p) F a##p = first, b##p = second;
#define STEP(p)                                                             \
  {                                                                         \
    const F v = INPUT(p, 0);                                                \
    a##p = _mm256_fmadd_ps(v, f, a##p), b##p = _mm256_fmadd_ps(v, g, b##p); \
  }
#define NEXT(p)                                                             \
  {                                                                         \
    const F v = INPUT(p, 1);                                                \
    a##p = _mm256_fmadd_ps(v, f, a##p), b##p = _mm256_fmadd_ps(v, g, b##p); \
  }
#define END(p) finish(c, a##p, add, out, p, 0), finish(c, b##p, add, out, p, c.second);
#define BEGIN_HALF(p) F a##p = first;
#define STEP_HALF(p) a##p = _mm256_fmadd_ps(INPUT(p, 0), f, a##p);
#define END_HALF(p) finish(c, a##p, add, out, p, 0);
#define BEGIN_SUM(p) F a##p = _mm256_setzero_ps(), b##p = _mm256_setzero_ps();
#define END_SUM(p) _mm256_storeu_ps(out + p * out_step, a##p), _mm256_storeu_ps(out + p * out_step + 8, b##p);

inline void finish(const Conv& c, F sum, const float* add, float* out, int p, ptrdiff_t from) {
  if (add) sum = _mm256_add_ps(sum, _mm256_loadu_ps(add + p * c.add_step + from));
  if (c.leaky) sum = _mm256_blendv_ps(sum, _mm256_mul_ps(sum, all(0.2f)), sum);
  _mm256_storeu_ps(out + p * c.out_step + from, sum);
}

#define TILE(N)                                                                                              \
  void tile##N(const Conv& c, const float* x, const float* add, float* out) {                                \
    const F first = _mm256_loadu_ps(c.bias), second = _mm256_loadu_ps(c.bias + 8);                           \
    const ptrdiff_t step = c.x_step;                                                                         \
    PLACES##N(BEGIN) const float* w = c.filter;                                                              \
    for (int t = 0; t < c.tap_count; ++t) {                                                                  \
      const float *q = x + c.taps[t], *r = q + 3 * step, *const end = q + c.inputs;                          \
      for (; q + 2 <= end; q += 2, r += 2, w += 32) {                                                        \
        F f = _mm256_loadu_ps(w), g = _mm256_loadu_ps(w + 8);                                                \
        PLACES##N(STEP) f = _mm256_loadu_ps(w + 16), g = _mm256_loadu_ps(w + 24);                            \
        PLACES##N(NEXT)                                                                                      \
      }                                                                                                      \
      if (q < end) {                                                                                         \
        const F f = _mm256_loadu_ps(w), g = _mm256_loadu_ps(w + 8);                                          \
        PLACES##N(STEP) w += 16;                                                                             \
      }                                                                                                      \
    }                                                                                                        \
    PLACES##N(END)                                                                                           \
  }                                                                                                          \
  void half##N(const Conv& c, const float* x, const float* add, float* out) {                                \
    const F first = _mm256_loadu_ps(c.bias);                                                                 \
    const ptrdiff_t step = c.x_step;                                                                         \
    PLACES##N(BEGIN_HALF) const float* w = c.filter;                                                         \
    for (int t = 0; t < c.tap_count; ++t) {                                                                  \
      const float *q = x + c.taps[t], *r = q + 3 * step, *const end = q + c.inputs;                          \
      for (; q < end; ++q, ++r, w += 8) {                                                                    \
        const F f = _mm256_loadu_ps(w);                                                                      \
        PLACES##N(STEP_HALF)                                                                                 \
      }                                                                                                      \
    }                                                                                                        \
    PLACES##N(END_HALF)                                                                                      \
  }                                                                                                          \
  void sums##N(const float* q, ptrdiff_t step, int inputs, const float* w, float* out, ptrdiff_t out_step) { \
    PLACES##N(BEGIN_SUM) const float* r = q + 3 * step;                                                      \
    for (const float* const end = q + inputs; q < end; q += 2, r += 2, w += 32) {                            \
      F f = _mm256_loadu_ps(w), g = _mm256_loadu_ps(w + 8);                                                  \
      PLACES##N(STEP) f = _mm256_loadu_ps(w + 16), g = _mm256_loadu_ps(w + 24);                              \
      PLACES##N(NEXT)                                                                                        \
    }                                                                                                        \
    PLACES##N(END_SUM)                                                                                       \
  }
TILE(1)
TILE(2)
TILE(3)
TILE(4)
TILE(5)
TILE(6)

using Tile = void (*)(const Conv&, const float*, const float*, float*);
constexpr Tile kTiles[2][kPlaces] = {{tile1, tile2, tile3, tile4, tile5, tile6}, {half1, half2, half3, half4, half5, half6}};

// 4 outputs would leave half of every vector empty. Here a vector holds 8 inputs, and every output its own sums, for two places at once
void four_outputs(const Conv& c) {
  const __m128 bias = _mm_loadu_ps(c.bias);
  const auto put = [&](const F s[4], int p) {
    const F v = _mm256_hadd_ps(_mm256_hadd_ps(s[0], s[1]), _mm256_hadd_ps(s[2], s[3]));
    __m128 sum = _mm_add_ps(_mm_add_ps(_mm256_castps256_ps128(v), _mm256_extractf128_ps(v, 1)), bias);
    if (c.add) sum = _mm_add_ps(sum, _mm_loadu_ps(c.add + p * c.add_step));
    if (c.leaky) sum = _mm_blendv_ps(sum, _mm_mul_ps(sum, _mm_set1_ps(0.2f)), sum);
    _mm_storeu_ps(c.out + p * c.out_step, sum);
  };
  for (int p = 0; p < c.n; p += 2) {
    const ptrdiff_t next = p + 1 < c.n ? c.x_step : 0;
    F a[4], b[4];
    for (int k = 0; k < 4; ++k) a[k] = b[k] = _mm256_setzero_ps();
    const float* w = c.filter;
    for (int t = 0; t < c.tap_count; ++t) {
      const float* const q = c.x + p * c.x_step + c.taps[t];
      for (int i = 0; i < c.inputs; i += 8, w += 32) {
        const F u = _mm256_loadu_ps(q + i), v = _mm256_loadu_ps(q + next + i);
        for (int k = 0; k < 4; ++k) {
          const F f = _mm256_loadu_ps(w + static_cast<ptrdiff_t>(8) * k);
          a[k] = _mm256_fmadd_ps(u, f, a[k]), b[k] = _mm256_fmadd_ps(v, f, b[k]);
        }
      }
    }
    put(a, p);
    if (next) put(b, p + 1);
  }
}

void conv(const Conv& c) {
  if (c.outputs == 4) {
    four_outputs(c);
    return;
  }
  // Tiles of about the same size: 7 places are 4 and 3, not 6 and 1, as a tile with few places waits for its own sums
  const int tiles = (c.n + kPlaces - 1) / kPlaces;
  for (int i = 0, at = 0; i < tiles; ++i) {
    const int n = (c.n - at + tiles - i - 1) / (tiles - i);
    kTiles[c.outputs == kPanel / 2][n - 1](c, c.x + at * c.x_step, c.add ? c.add + at * c.add_step : nullptr, c.out + at * c.out_step);
    at += n;
  }
}

void multiply(const float* x, int inputs, const float* filter, float* o, int o_step, int n) {
  using Sums = void (*)(const float*, ptrdiff_t, int, const float*, float*, ptrdiff_t);
  static constexpr Sums kSizes[kPlaces] = {sums1, sums2, sums3, sums4, sums5, sums6};
  for (int tiles = (n + kPlaces - 1) / kPlaces; tiles; --tiles) {
    const int some = (n + tiles - 1) / tiles;
    kSizes[some - 1](x, inputs, inputs, filter, o, o_step);
    x += static_cast<ptrdiff_t>(some) * inputs, o += static_cast<ptrdiff_t>(some) * o_step, n -= some;
  }
}

// Values v[0], v[step], ... to the six sums of a row or column, and six sums back to four values
inline void six(const F v[6], F o[6]) {
  const F two = all(2), four = all(4), five = all(5);
  const F a = _mm256_fnmadd_ps(four, v[2], v[4]), b = _mm256_fnmadd_ps(four, v[1], v[3]), c = _mm256_sub_ps(v[4], v[2]),
          e = _mm256_mul_ps(two, _mm256_sub_ps(v[3], v[1]));
  o[0] = _mm256_fmadd_ps(four, v[0], _mm256_fnmadd_ps(five, v[2], v[4]));
  o[1] = _mm256_add_ps(a, b), o[2] = _mm256_sub_ps(a, b), o[3] = _mm256_add_ps(c, e), o[4] = _mm256_sub_ps(c, e);
  o[5] = _mm256_fmadd_ps(four, v[1], _mm256_fnmadd_ps(five, v[3], v[5]));
}
inline void back(const F v[6], F o[4]) {
  const F a = _mm256_add_ps(v[1], v[2]), b = _mm256_sub_ps(v[1], v[2]), c = _mm256_add_ps(v[3], v[4]), e = _mm256_sub_ps(v[3], v[4]);
  o[0] = _mm256_add_ps(_mm256_add_ps(v[0], a), c), o[1] = _mm256_fmadd_ps(all(2), e, b), o[2] = _mm256_fmadd_ps(all(4), c, a);
  o[3] = _mm256_add_ps(_mm256_fmadd_ps(all(8), e, b), v[5]);
}
void to_sums(const Squares& s) {
  for (int n = 0; n < s.n; ++n)
    for (int c = 0; c < s.channels; c += 8) {
      const float* const x = s.x + static_cast<ptrdiff_t>(n) * kSquare * s.channels + c - s.x_pitch - s.channels;
      float* const o = s.sums + static_cast<ptrdiff_t>(n) * s.channels + c;
      F t[6][6];
      for (int i = 0; i < 6; ++i) {
        F v[6];
        for (int j = 0; j < 6; ++j) v[j] = _mm256_loadu_ps(x + i * s.x_pitch + static_cast<ptrdiff_t>(j) * s.channels);
        six(v, t[i]);
      }
      for (int j = 0; j < 6; ++j) {
        const F v[6] = {t[0][j], t[1][j], t[2][j], t[3][j], t[4][j], t[5][j]};
        F r[6];
        six(v, r);
        for (int i = 0; i < 6; ++i) _mm256_storeu_ps(o + (static_cast<ptrdiff_t>(i) * 6 + j) * s.sum_step, r[i]);
      }
    }
}
void from_sums(const Squares& s) {
  for (int n = 0; n < s.n; ++n) {
    const int w = least(s.w - n * kSquare, kSquare);
    const ptrdiff_t first = static_cast<ptrdiff_t>(n) * kSquare * s.channels;
    for (int c = 0; c < s.channels; c += 8) {
      const float* const u = s.sums + static_cast<ptrdiff_t>(n) * s.channels + c;
      F t[4][6];
      for (int j = 0; j < 6; ++j) {
        F v[6], r[4];
        for (int i = 0; i < 6; ++i) v[i] = _mm256_loadu_ps(u + (static_cast<ptrdiff_t>(i) * 6 + j) * s.sum_step);
        back(v, r);
        for (int i = 0; i < 4; ++i) t[i][j] = r[i];
      }
      const F bias = _mm256_loadu_ps(s.bias + c), slope = all(0.2f);
      for (int i = 0; i < s.h; ++i) {
        F v[4];
        back(t[i], v);
        for (int j = 0; j < w; ++j) {
          const ptrdiff_t at = first + static_cast<ptrdiff_t>(j) * s.channels + c;
          F sum = _mm256_add_ps(v[j], bias);
          if (s.add) sum = _mm256_add_ps(sum, _mm256_loadu_ps(s.add + i * s.add_pitch + at));
          if (s.leaky) sum = _mm256_blendv_ps(sum, _mm256_mul_ps(sum, slope), sum);
          _mm256_storeu_ps(s.out + i * s.out_pitch + at, sum);
        }
      }
    }
  }
}

// ------------------------------------------------------------------------------------------------ frames

inline F codes(const void* row, int bytes, int x) {  // 8 samples
  const __m128i v = bytes == 1 ? _mm_loadl_epi64(reinterpret_cast<const __m128i*>(static_cast<const uint8_t*>(row) + x))
                               : _mm_loadu_si128(reinterpret_cast<const __m128i*>(static_cast<const uint16_t*>(row) + x));
  return _mm256_cvtepi32_ps(bytes == 1 ? _mm256_cvtepu8_epi32(v) : _mm256_cvtepu16_epi32(v));
}
inline float code(const void* row, int bytes, int x) {
  return static_cast<float>(bytes == 1 ? static_cast<const uint8_t*>(row)[x] : static_cast<const uint16_t*>(row)[x]);
}
inline __m128i words(F v) {
  const I i = _mm256_cvtps_epi32(v);
  return _mm_packs_epi32(_mm256_castsi256_si128(i), _mm256_extracti128_si256(i, 1));
}
inline int16_t word(float v) { return static_cast<int16_t>(_mm_cvtsi128_si32(_mm_packs_epi32(_mm_cvtps_epi32(_mm_set_ss(v)), _mm_setzero_si128()))); }

void luma(const Samples& s, int16_t* o, int n) {
  int x = 0;
  for (; x + 8 <= n; x += 8) {
    F sum = _mm256_fmadd_ps(codes(s.rows[0], s.bytes, x), all(s.scale[0] * kUnit), all(-kMiddle * kUnit));
    for (int i = 1; i < 3 && s.rows[i]; ++i) sum = _mm256_fmadd_ps(codes(s.rows[i], s.bytes, x), all(s.scale[i] * kUnit), sum);
    _mm_storeu_si128(reinterpret_cast<__m128i*>(o + x), words(sum));
  }
  for (; x < n; ++x) {
    float sum = -kMiddle * kUnit;
    for (int i = 0; i < 3 && s.rows[i]; ++i) sum += code(s.rows[i], s.bytes, x) * (s.scale[i] * kUnit);
    o[x] = word(sum);
  }
}

// (3^0.5 - 2)^|k|, their sum is 1
constexpr float kInverse[5] = {1.72553938f, -0.46235688f, 0.12388815f, -0.03319573f, 0.00889477f};
void coefficients(const void* const rows[9], int bytes, float scale, float* line, int16_t* o, int n) {
  F taps[5];
  for (int k = 0; k < 5; ++k) taps[k] = all(kInverse[k] * scale * kUnit);
  float* const l = line + 8;
  int x = 0;
  for (; x + 8 <= n; x += 8) {
    F sum = _mm256_fmadd_ps(codes(rows[4], bytes, x), taps[0], all(-kMiddle * kUnit));
    for (int k = 1; k < 5; ++k) sum = _mm256_fmadd_ps(_mm256_add_ps(codes(rows[4 - k], bytes, x), codes(rows[4 + k], bytes, x)), taps[k], sum);
    _mm256_storeu_ps(l + x, sum);
  }
  for (; x < n; ++x) {
    float sum = code(rows[4], bytes, x) * kInverse[0];
    for (int k = 1; k < 5; ++k) sum += (code(rows[4 - k], bytes, x) + code(rows[4 + k], bytes, x)) * kInverse[k];
    l[x] = sum * scale * kUnit - kMiddle * kUnit;
  }
  for (int k = 1; k < 5; ++k) l[-k] = l[0], l[n - 1 + k] = l[n - 1];
  for (int k = 0; k < 5; ++k) taps[k] = all(kInverse[k]);
  for (x = 0; x + 8 <= n; x += 8) {
    F sum = _mm256_mul_ps(_mm256_loadu_ps(l + x), taps[0]);
    for (int k = 1; k < 5; ++k) sum = _mm256_fmadd_ps(_mm256_add_ps(_mm256_loadu_ps(l + x - k), _mm256_loadu_ps(l + x + k)), taps[k], sum);
    _mm_storeu_si128(reinterpret_cast<__m128i*>(o + x), words(sum));
  }
  for (; x < n; ++x) {
    float sum = l[x] * kInverse[0];
    for (int k = 1; k < 5; ++k) sum += (l[x - k] + l[x + k]) * kInverse[k];
    o[x] = word(sum);
  }
}

void halve(const int16_t* upper, const int16_t* lower, int16_t* o, int n) {
  const I one = _mm256_set1_epi16(1);
  int x = 0;
  const auto pairs = [&](int at) {
    const I a = _mm256_madd_epi16(_mm256_loadu_si256(reinterpret_cast<const I*>(upper + at)), one);
    const I b = _mm256_madd_epi16(_mm256_loadu_si256(reinterpret_cast<const I*>(lower + at)), one);
    return _mm256_srai_epi32(_mm256_add_epi32(_mm256_add_epi32(a, b), _mm256_set1_epi32(2)), 2);
  };
  for (; x + 16 <= n; x += 16)
    _mm256_storeu_si256(reinterpret_cast<I*>(o + x), _mm256_permute4x64_epi64(_mm256_packs_epi32(pairs(2 * x), pairs(2 * x + 16)), 0xd8));
  for (; x < n; ++x) o[x] = static_cast<int16_t>((upper[2 * x] + upper[2 * x + 1] + lower[2 * x] + lower[2 * x + 1] + 2) >> 2);
}

void reduce(const int16_t* const* rows, const float* weights, int count, float* line, int n, const int* first, const float* across, int taps, float gain,
            float offset, float* o, int16_t* o2, int m) {
  // Whole vectors: a Plane has room behind its rows, and so has the line
  for (int x = 0; x < n; x += 8) {
    F sum = _mm256_setzero_ps();
    for (int k = 0; k < count; ++k)
      sum = _mm256_fmadd_ps(_mm256_cvtepi32_ps(_mm256_cvtepi16_epi32(_mm_loadu_si128(reinterpret_cast<const __m128i*>(rows[k] + x)))), all(weights[k]), sum);
    _mm256_storeu_ps(line + x, sum);
  }
  const F scale = all(gain / kUnit), shift = all(kMiddle * gain + offset);
  for (int x = 0; x < m; x += 8) {
    const auto one = [&](int i) {
      const float *const l = line + first[x + i], *const w = across + static_cast<ptrdiff_t>(x + i) * taps;
      F sum = _mm256_mul_ps(_mm256_loadu_ps(l), _mm256_loadu_ps(w));
      for (int k = 8; k < taps; k += 8) sum = _mm256_fmadd_ps(_mm256_loadu_ps(l + k), _mm256_loadu_ps(w + k), sum);
      return sum;
    };
    const auto four = [&](int i) { return _mm256_hadd_ps(_mm256_hadd_ps(one(i), one(i + 1)), _mm256_hadd_ps(one(i + 2), one(i + 3))); };
    const F a = four(0), b = four(4), sum = _mm256_add_ps(_mm256_permute2f128_ps(a, b, 0x20), _mm256_permute2f128_ps(a, b, 0x31));
    const F v = clamped(_mm256_fmadd_ps(sum, scale, shift), _mm256_setzero_ps(), all(1));
    _mm256_maskstore_ps(o + x, _mm256_cmpgt_epi32(_mm256_set1_epi32(m - x), _mm256_setr_epi32(0, 1, 2, 3, 4, 5, 6, 7)), v);  // zeros lie behind the row
    _mm_storeu_si128(reinterpret_cast<__m128i*>(o2 + x), words(_mm256_mul_ps(_mm256_sub_ps(v, all(kMiddle)), all(kUnit))));
  }
}

// ------------------------------------------------------------------------------------------------ places of maps

struct Place {
  const float* at;  // the first of the four around it
  ptrdiff_t right, down;
  float x, y;
};
inline Place place(const Map& m, float x, float y) {  // x, y: in places of the map
  x = most(0.f, least(static_cast<float>(m.w - 1), x - 0.5f)), y = most(0.f, least(static_cast<float>(m.h - 1), y - 0.5f));
  const int i = static_cast<int>(x), j = static_cast<int>(y);
  return {m.at + j * m.pitch + static_cast<ptrdiff_t>(i) * m.c, i + 1 < m.w ? m.c : 0, j + 1 < m.h ? m.pitch : 0, x - static_cast<float>(i),
          y - static_cast<float>(j)};
}
struct FourPlaces {  // the same for four points. A map has two places or more along both axes
  __m128 x, y;
  alignas(16) int at[4];
};
inline void places(const Map& m, __m128 x, __m128 y, FourPlaces& o) {
  const auto axis = [](__m128 v, int n, __m128& part) {
    v = _mm_max_ps(_mm_setzero_ps(), _mm_min_ps(_mm_set1_ps(static_cast<float>(n - 1)), _mm_sub_ps(v, _mm_set1_ps(0.5f))));
    const __m128i i = _mm_min_epi32(_mm_cvttps_epi32(v), _mm_set1_epi32(n - 2));
    part = _mm_sub_ps(v, _mm_cvtepi32_ps(i));
    return i;
  };
  const __m128i i = axis(x, m.w, o.x), j = axis(y, m.h, o.y);
  _mm_store_si128(reinterpret_cast<__m128i*>(o.at),
                  _mm_add_epi32(_mm_mullo_epi32(j, _mm_set1_epi32(static_cast<int>(m.pitch))), _mm_mullo_epi32(i, _mm_set1_epi32(m.c))));
}
// One value at each of the four points
inline __m128 ones(const Map& m, const FourPlaces& p) {
  const auto row = [&](const float* from) {
    const auto two = [&](int a, int b) {
      return _mm_loadh_pi(_mm_castpd_ps(_mm_load_sd(reinterpret_cast<const double*>(from + p.at[a]))), reinterpret_cast<const __m64*>(from + p.at[b]));
    };
    const __m128 a = two(0, 1), b = two(2, 3);
    return lerp(_mm_shuffle_ps(a, b, 0x88), _mm_shuffle_ps(a, b, 0xdd), p.x);
  };
  return lerp(row(m.at), row(m.at + m.pitch), p.y);
}
// Four values, the sum over the four points
inline __m128 sum_of_fours(const Map& m, const FourPlaces& p) {
  const F x = _mm256_set_m128(p.x, p.x), y = _mm256_set_m128(p.y, p.y);
  const auto two = [&](int a, int b, F u, F v) {
    const auto load = [&](ptrdiff_t from) {
      return _mm256_insertf128_ps(_mm256_castps128_ps256(_mm_loadu_ps(m.at + p.at[a] + from)), _mm_loadu_ps(m.at + p.at[b] + from), 1);
    };
    return lerp(lerp(load(0), load(m.c), u), lerp(load(m.pitch), load(m.pitch + m.c), u), v);
  };
  const F s = _mm256_add_ps(
      two(0, 1, _mm256_permutevar_ps(x, _mm256_set_epi32(1, 1, 1, 1, 0, 0, 0, 0)), _mm256_permutevar_ps(y, _mm256_set_epi32(1, 1, 1, 1, 0, 0, 0, 0))),
      two(2, 3, _mm256_permutevar_ps(x, _mm256_set_epi32(3, 3, 3, 3, 2, 2, 2, 2)), _mm256_permutevar_ps(y, _mm256_set_epi32(3, 3, 3, 3, 2, 2, 2, 2))));
  return _mm_add_ps(_mm256_castps256_ps128(s), _mm256_extractf128_ps(s, 1));
}
inline F eight(const Place& p, int from = 0) {
  const F x = all(p.x);
  const float* const a = p.at + from;
  return lerp(lerp(_mm256_loadu_ps(a), _mm256_loadu_ps(a + p.right), x), lerp(_mm256_loadu_ps(a + p.down), _mm256_loadu_ps(a + p.down + p.right), x), all(p.y));
}

void read(const Read& r, float* o, int y, int n) {
  const float cy = static_cast<float>(y) * r.step + r.shift;
  const int values = r.flows.count ? 24 : 12;
  for (int i = 0; i < n; ++i, o += values) {
    const float cx = static_cast<float>(i) * r.step + r.shift;
    __m128 flow = _mm_setzero_ps(), dx = flow, dy = flow, dxy = flow;
    __m128 state = flow;
    F carried = _mm256_setzero_ps();
    for (int k = 0; k < r.flows.count; ++k) {
      const Level& l = r.flows.level[k];
      const Place p = place(l.map, cx / l.grid, cy / l.grid);
      const __m128 a = _mm_loadu_ps(p.at), b = _mm_loadu_ps(p.at + p.right), c = _mm_loadu_ps(p.at + p.down), d = _mm_loadu_ps(p.at + p.down + p.right);
      const __m128 px = _mm_set1_ps(p.x), py = _mm_set1_ps(p.y), scale = _mm_set1_ps(l.scale);
      const __m128 upper = lerp(a, b, px), lower = lerp(c, d, px);
      flow = _mm_fmadd_ps(lerp(upper, lower, py), scale, flow);
      if (r.four) {  // half a pixel is so much of the way to the next place
        const float part = 0.5f / l.grid;
        const __m128 near = _mm_set1_ps(part * l.scale), above = _mm_sub_ps(b, a), below = _mm_sub_ps(d, c);
        const bool across = p.right && cx > l.grid / 2, down = p.down && cy > l.grid / 2;  // outside of the middles nothing changes
        if (across) dx = _mm_fmadd_ps(lerp(above, below, py), near, dx);
        if (down) dy = _mm_fmadd_ps(_mm_sub_ps(lower, upper), near, dy);
        if (across && down) dxy = _mm_fmadd_ps(_mm_sub_ps(below, above), _mm_set1_ps(part * part * l.scale), dxy);
      }
      if (k + 1 == r.flows.count) state = _mm256_castps256_ps128(eight(p, 4)), carried = eight(p, 8);
    }
    // Four points, each with a way of its own, or one that counts for all of them
    const __m128 middle = _mm_add_ps(flow, _mm_setr_ps(cx, cy, cx, cy)), sides = _mm_setr_ps(-1, 1, -1, 1), ends = _mm_setr_ps(-1, -1, 1, 1);
    for (int f = 0; f < 2; ++f) {
      __m128 px, py;
      if (f == 0)
        px = _mm_shuffle_ps(middle, middle, 0x00), py = _mm_shuffle_ps(middle, middle, 0x55);
      else
        px = _mm_shuffle_ps(middle, middle, 0xaa), py = _mm_shuffle_ps(middle, middle, 0xff);
      if (r.four) {
        const auto add = [&](__m128 v, __m128 own_x, __m128 own_y, int k) {
          const auto all_of = [&](__m128 d) { return _mm_permutevar_ps(d, _mm_set1_epi32(2 * f + k)); };
          v = _mm_fmadd_ps(_mm_add_ps(all_of(dx), own_x), sides, v), v = _mm_fmadd_ps(_mm_add_ps(all_of(dy), own_y), ends, v);
          return _mm_fmadd_ps(all_of(dxy), _mm_mul_ps(sides, ends), v);
        };
        const __m128 half = _mm_set1_ps(0.5f), none = _mm_setzero_ps();
        px = add(px, half, none, 0), py = add(py, none, half, 1);
      }
      FourPlaces p;
      places(r.luma[f], px, py, p);
      const __m128 l = ones(r.luma[f], p), two = _mm_add_ps(l, _mm_movehl_ps(l, l)), quarter = _mm_set1_ps(0.25f), per = _mm_set1_ps(r.feature_scale);
      _mm_store_ss(o + f, _mm_mul_ss(_mm_add_ss(two, _mm_movehdup_ps(two)), quarter));
      places(r.features[f], _mm_mul_ps(px, per), _mm_mul_ps(py, per), p);
      _mm_storeu_ps(o + 2 + 4 * f, _mm_mul_ps(sum_of_fours(r.features[f], p), quarter));
    }
    o[10] = r.time;
    if (!r.flows.count) {
      o[11] = 0;
      continue;
    }
    o[11] = _mm_cvtss_f32(state), _mm256_storeu_ps(o + 12, carried), _mm_storeu_ps(o + 20, _mm_mul_ps(flow, _mm_set1_ps(r.flow_scale)));
  }
}

// The first five of the 8 values of 8 places, one vector for each
inline void columns(const F r[8], F o[5]) {
  F s[8];
  for (int k = 0; k < 8; k += 2) s[k] = _mm256_unpacklo_ps(r[k], r[k + 1]), s[k + 1] = _mm256_unpackhi_ps(r[k], r[k + 1]);
  const F a = _mm256_shuffle_ps(s[0], s[2], 0x44), b = _mm256_shuffle_ps(s[0], s[2], 0xee), c = _mm256_shuffle_ps(s[1], s[3], 0x44),
          d = _mm256_shuffle_ps(s[1], s[3], 0xee), e = _mm256_shuffle_ps(s[4], s[6], 0x44), f = _mm256_shuffle_ps(s[4], s[6], 0xee),
          g = _mm256_shuffle_ps(s[5], s[7], 0x44), h = _mm256_shuffle_ps(s[5], s[7], 0xee);
  o[0] = _mm256_permute2f128_ps(a, e, 0x20), o[1] = _mm256_permute2f128_ps(b, f, 0x20), o[2] = _mm256_permute2f128_ps(c, g, 0x20);
  o[3] = _mm256_permute2f128_ps(d, h, 0x20), o[4] = _mm256_permute2f128_ps(a, e, 0x31);
}

// Eight numbers from anywhere. Not by the instruction for it, which is slow on processors of Intel since 2023, when their microcode closed a leak in it
// (Gather Data Sampling)
inline F gathered(const float* from, I at) {
  alignas(32) int i[8];
  _mm256_store_si256(reinterpret_cast<I*>(i), at);
  const auto two = [&](int a, int b) { return _mm_unpacklo_ps(_mm_load_ss(from + i[a]), _mm_load_ss(from + i[b])); };
  return _mm256_insertf128_ps(_mm256_castps128_ps256(_mm_movelh_ps(two(0, 1), two(2, 3))), _mm_movelh_ps(two(4, 5), two(6, 7)), 1);
}
inline I gathered(const int16_t* from, I at) {  // two samples each
  alignas(32) int i[8];
  _mm256_store_si256(reinterpret_cast<I*>(i), at);
  const auto one = [&](int k) { return _mm_castps_si128(_mm_load_ss(reinterpret_cast<const float*>(from + i[k]))); };
  const auto four = [&](int k) { return _mm_unpacklo_epi64(_mm_unpacklo_epi32(one(k), one(k + 1)), _mm_unpacklo_epi32(one(k + 2), one(k + 3))); };
  return _mm256_inserti128_si256(_mm256_castsi128_si256(four(0)), four(4), 1);
}
inline int least_of_all(I v) {  // of numbers from 0 to 65535
  return _mm_cvtsi128_si32(_mm_minpos_epu16(_mm_packus_epi32(_mm256_castsi256_si128(v), _mm256_extracti128_si256(v, 1)))) & 0xffff;
}
inline F next(int i) { return _mm256_add_ps(all(static_cast<float>(i)), _mm256_setr_ps(0, 1, 2, 3, 4, 5, 6, 7)); }

void field(const Flows& l, const Field& f, const float to_net[2], int row) {
  constexpr int kValues = 5, kSome = 64, kLine = 1024;  // places at a time; places of a map for them
  const float y = (static_cast<float>(row) + f.first) * f.step[1] * to_net[1], step = f.step[0] * to_net[0];
  alignas(32) float line[kValues][kLine + 16], sum[kValues][kSome];
  bool apart = false;  // more than one place of a map from place to place
  for (int k = 0; k < l.count; ++k) apart |= step > l.level[k].grid;
  const int some = apart ? 8 : kSome;
  for (int from = 0; from < f.w; from += some) {
    const int n = least(some, f.w - from);
    for (int k = 0; k < l.count; ++k) {
      const Level& level = l.level[k];
      const Map& m = level.map;
      const float last = static_cast<float>(m.w - 1);
      const auto at = [&](int i) { return static_cast<int>(most(0.f, least(last, (static_cast<float>(from + i) + f.first) * step / level.grid - 0.5f))); };
      const int first = at(0), places = least(at(n - 1) + 2 - first, kLine), values = k + 1 == l.count ? kValues : 4;
      const Place p = place(m, 0, y / level.grid);
      const F down = all(p.y),
              scale = _mm256_setr_ps(level.scale / to_net[0], level.scale / to_net[1], level.scale / to_net[0], level.scale / to_net[1], 1, 1, 1, 1);
      for (int i = 0; i < places; i += 8) {
        F v[8], c[kValues];
        for (int j = 0; j < 8; ++j) {
          const float* const upper = p.at + static_cast<ptrdiff_t>(least(first + i + j, m.w - 1)) * m.c;
          v[j] = _mm256_mul_ps(lerp(_mm256_loadu_ps(upper), _mm256_loadu_ps(upper + p.down), down), scale);
        }
        columns(v, c);
        for (int j = 0; j < values; ++j) _mm256_store_ps(line[j] + i, c[j]);
      }
      for (int i = 0; i < n; i += 8) {
        const F u = clamped(_mm256_fmsub_ps(_mm256_add_ps(next(from + i), all(f.first)), all(step / level.grid), all(0.5f)), _mm256_setzero_ps(), all(last));
        const I to = _mm256_cvttps_epi32(u);
        const F part = _mm256_sub_ps(u, _mm256_cvtepi32_ps(to));
        const int begin = _mm256_cvtsi256_si32(to);
        const I beside = _mm256_sub_epi32(to, _mm256_set1_epi32(begin));
        for (int j = 0; j < values; ++j) {
          const float* const v = line[j] + begin - first;
          const F here = apart ? lerp(gathered(v, beside), gathered(v + 1, beside), part)
                               : lerp(_mm256_permutevar8x32_ps(_mm256_loadu_ps(v), beside), _mm256_permutevar8x32_ps(_mm256_loadu_ps(v + 1), beside), part);
          _mm256_store_ps(sum[j] + i, k && j < 4 ? _mm256_add_ps(_mm256_load_ps(sum[j] + i), here) : here);
        }
      }
    }
    for (int j = 0; j < kValues; ++j)
      for (int i = 0; i < n; i += 8) _mm256_storeu_ps(f.at + row * f.pitch + j * f.apart + from + i, _mm256_load_ps(sum[j] + i));
  }
}

// g(k, i, value `from` + k for 8 points) for `values` values of a field at n points that lie anywhere
template <int values, class G>
inline void look(const Field& f, const float* px, const float* py, int from, int n, const G& g) {
  const ptrdiff_t right = f.w > 1, down = f.h > 1 ? f.pitch : 0, apart = f.apart;
  const F first = all(f.first), zero = _mm256_setzero_ps(), one = all(1), per_x = all(1 / f.step[0]), per_y = all(1 / f.step[1]),
          last_x = all(static_cast<float>(f.w - 1)), last_y = all(static_cast<float>(f.h - 1));
  // The last place of an axis is the end of the way from the one before
  const I most_i = _mm256_set1_epi32(most(f.w - 2, 0)), most_j = _mm256_set1_epi32(most(f.h - 2, 0));
  const float* const at = f.at + from * apart;
  for (int p = 0; p < n; p += 8) {
    const F u = clamped(_mm256_fmsub_ps(_mm256_loadu_ps(px + p), per_x, first), zero, last_x),
            v = clamped(_mm256_fmsub_ps(_mm256_loadu_ps(py + p), per_y, first), zero, last_y);
    const I i = _mm256_min_epi32(_mm256_cvttps_epi32(u), most_i), j = _mm256_min_epi32(_mm256_cvttps_epi32(v), most_j);
    const F x = _mm256_sub_ps(u, _mm256_cvtepi32_ps(i)), y = _mm256_sub_ps(v, _mm256_cvtepi32_ps(j));
    const int column = least_of_all(i), row = least_of_all(j);
    const I beside = _mm256_sub_epi32(i, _mm256_set1_epi32(column)), below = _mm256_sub_epi32(j, _mm256_set1_epi32(row));
    const float* const a = at + row * f.pitch + column;
    const auto line = [&](const float* l) {
      return lerp(_mm256_permutevar8x32_ps(_mm256_loadu_ps(l), beside), _mm256_permutevar8x32_ps(_mm256_loadu_ps(l + right), beside), x);
    };
    // Mostly they lie within 8 places along x, and between two rows or on both sides of one
    const I far = _mm256_or_si256(_mm256_cmpgt_epi32(beside, _mm256_set1_epi32(7)), _mm256_cmpgt_epi32(below, _mm256_set1_epi32(1)));
    if (!_mm256_testz_si256(far, far)) {
      const I to = _mm256_add_epi32(beside, _mm256_mullo_epi32(below, _mm256_set1_epi32(static_cast<int>(f.pitch))));
      for (int k = 0; k < values; ++k) {
        const float *const c = a + k * apart, *const d = c + down;
        g(k, p, lerp(lerp(gathered(c, to), gathered(c + right, to), x), lerp(gathered(d, to), gathered(d + right, to), x), y));
      }
    } else if (_mm256_testz_si256(below, below)) {
      for (int k = 0; k < values; ++k) g(k, p, lerp(line(a + k * apart), line(a + k * apart + down), y));
    } else {  // the shares of three rows
      const F lower = _mm256_castsi256_ps(_mm256_cmpgt_epi32(below, _mm256_setzero_si256())), rest = _mm256_sub_ps(one, y);
      const F share[3] = {_mm256_andnot_ps(lower, rest), _mm256_blendv_ps(y, rest, lower), _mm256_and_ps(lower, y)};
      for (int k = 0; k < values; ++k) {
        const float* const c = a + k * apart;
        g(k, p, _mm256_fmadd_ps(line(c), share[0], _mm256_fmadd_ps(line(c + down), share[1], _mm256_mul_ps(line(c + 2 * down), share[2]))));
      }
    }
  }
}

void add(const Field& f, const Field& u, const float share[2], int row) {
  constexpr int kSome = 64;
  alignas(32) float x[kSome], y[kSome];
  _mm256_store_ps(y, all((static_cast<float>(row) + f.first) * f.step[1]));
  for (int i = 8; i < kSome; i += 8) _mm256_store_ps(y + i, _mm256_load_ps(y));
  for (int from = 0; from < f.w; from += kSome) {
    const int n = least(kSome, f.w - from);
    for (int i = 0; i < n; i += 8) _mm256_store_ps(x + i, _mm256_mul_ps(_mm256_add_ps(next(from + i), all(f.first)), all(f.step[0])));
    float* const o = f.at + row * f.pitch + from;
    look<2>(u, x, y, 0, n, [&](int k, int i, F v) {
      for (int m = 0; m < 2; ++m) {
        float* const to = o + (2 * m + k) * f.apart + i;
        _mm256_storeu_ps(to, _mm256_fmadd_ps(v, all(share[m]), _mm256_loadu_ps(to)));
      }
    });
  }
}

// ------------------------------------------------------------------------------------------------ rows of pixels

// A row is computed in runs of so many pixels, every step for all of them before the next one: the steps for one pixel wait for each other, those for its
// neighbours do not
constexpr int kRun = 128;

// The first values of a field at the pixels [from, from + n) of a row, times `share`, or that added to what is in o
template <int values, bool added>
APART void along(const Field& f, const Axis& x, const Axis& y, int row, int from, int n, const float share[], float* const given[]) {
  constexpr int kLine = 2 * kRun + 128;  // samples of colour are 2 pixels apart, and a field has a place per pixel and few more
  alignas(32) float line[values][kLine + 8];
  const int first = x.place[from], places = least(x.place[from + n - 1] + 2 - first, kLine), j = y.place[row];
  const float* const a = f.at + j * f.pitch + first;
  const ptrdiff_t below = j + 1 < f.h ? f.pitch : 0;
  const F down = all(y.part[row]);
  for (int k = 0; k < values; ++k) {
    const float *const upper = a + k * f.apart, *const lower = upper + below;
    const F times = all(share[k]);
    for (int i = 0; i < places; i += 8) _mm256_store_ps(line[k] + i, _mm256_mul_ps(lerp(_mm256_loadu_ps(upper + i), _mm256_loadu_ps(lower + i), down), times));
  }
  const int* const place = x.place + from;
  const float* const part = x.part + from;
  float* o[values];
  for (int k = 0; k < values; ++k) o[k] = given[k];
  const auto put = [&](int k, int i, F v) { _mm256_store_ps(o[k] + i, added ? _mm256_add_ps(_mm256_load_ps(o[k] + i), v) : v); };
  for (int i = 0; i < n; i += 8) {
    const F t = _mm256_loadu_ps(part + i);
    const ptrdiff_t at = place[i];
    const I beside = _mm256_sub_epi32(_mm256_loadu_si256(reinterpret_cast<const I*>(place + i)), _mm256_set1_epi32(place[i]));
    const float* const l = line[0] + at - first;
    if (x.wide)
      for (int k = 0; k < values; ++k) put(k, i, lerp(gathered(l + k * (kLine + 8), beside), gathered(l + k * (kLine + 8) + 1, beside), t));
    else
      for (int k = 0; k < values; ++k) {
        const float* const v = l + k * (kLine + 8);
        put(k, i, lerp(_mm256_permutevar8x32_ps(_mm256_loadu_ps(v), beside), _mm256_permutevar8x32_ps(_mm256_loadu_ps(v + 1), beside), t));
      }
  }
}

// The motion of a run of pixels, and the mask
struct Way {
  alignas(32) float to[4][kRun], mask[kRun];
};
constexpr float kWhole[] = {1, 1, 1, 1, 1};
void way(const Motion& m, int row, int from, int n, bool mask_too, Way& w) {
  float* const o[] = {w.to[0], w.to[1], w.to[2], w.to[3], w.mask};
  if (mask_too && !m.fine.at)
    along<5, false>(m.field, m.x, m.y, row, from, n, kWhole, o);
  else
    along<4, false>(m.field, m.x, m.y, row, from, n, kWhole, o);
  if (m.fine.at) along<4, true>(m.fine, m.fine_x, m.fine_y, row, from, n, kWhole, o);
  if (m.fine.at && mask_too) {
    Field mask = m.fine;
    mask.at += 4 * mask.apart;
    along<1, false>(mask, m.fine_x, m.fine_y, row, from, n, kWhole, o + 4);
  }
  for (int k = 0; k < 2 && m.u.at; ++k) {
    const float share[] = {m.share[k], m.share[k]};
    along<2, true>(m.u, m.ux, m.uy, row, from, n, share, o + 2 * k);
  }
}

inline F sigmoid(F x) {
  x = clamped(_mm256_sub_ps(_mm256_setzero_ps(), x), all(-87), all(87));
  const F n = _mm256_round_ps(_mm256_mul_ps(x, all(1.44269504f)), _MM_FROUND_TO_NEAREST_INT | _MM_FROUND_NO_EXC);
  const F r = _mm256_fnmadd_ps(n, all(0.693147181f), x);
  F e = _mm256_fmadd_ps(r, all(1.f / 120), all(1.f / 24));
  e = _mm256_fmadd_ps(e, r, all(1.f / 6)), e = _mm256_fmadd_ps(e, r, all(0.5f)), e = _mm256_fmadd_ps(e, r, all(1)), e = _mm256_fmadd_ps(e, r, all(1));
  e = _mm256_mul_ps(e, _mm256_castsi256_ps(_mm256_slli_epi32(_mm256_add_epi32(_mm256_cvtps_epi32(n), _mm256_set1_epi32(127)), 23)));
  return _mm256_div_ps(all(1), _mm256_add_ps(all(1), e));
}

void move(const Time& time, int row) {
  const Motion& m = time.motion;
  const Field& to = time.to;
  alignas(32) float x[kRun], y[kRun], mask[kRun];
  float* const o[] = {x, y, mask};
  const F half = all(0.5f), right = all(time.size[0] - 0.5f), bottom = all(time.size[1] - 0.5f), down = all((static_cast<float>(row) + to.first) * to.step[1]);
  const F odds = all(time.odds), share = all(m.share[1]);
  for (int from = 0; from < to.w; from += kRun) {
    const int n = least(kRun, to.w - from);
    along<2, false>(m.field, m.x, m.y, row, from, n, kWhole, o);
    if (m.fine.at) along<2, true>(m.fine, m.fine_x, m.fine_y, row, from, n, kWhole, o);
    const float steps[] = {m.share[0], m.share[0]};
    if (m.u.at) along<2, true>(m.u, m.ux, m.uy, row, from, n, steps, o);
    alignas(32) float px[kRun], py[kRun];
    for (int i = 0; i < n; i += 8) {
      const F own = _mm256_mul_ps(_mm256_add_ps(next(from + i), all(to.first)), all(to.step[0]));
      _mm256_store_ps(px + i, clamped(_mm256_add_ps(own, _mm256_load_ps(x + i)), half, right));
      _mm256_store_ps(py + i, clamped(_mm256_add_ps(down, _mm256_load_ps(y + i)), half, bottom));
    }
    const auto add = [&](int k, int i, F v) { _mm256_store_ps(o[k] + i, _mm256_add_ps(_mm256_load_ps(o[k] + i), v)); };
    look<3>(m.field, px, py, 2, n, [&](int k, int i, F v) { _mm256_store_ps(o[k] + i, v); });
    if (m.fine.at) look<3>(m.fine, px, py, 2, n, [&](int k, int i, F v) { k < 2 ? add(k, i, v) : _mm256_store_ps(mask + i, v); });
    if (m.u.at) look<2>(m.u, px, py, 0, n, [&](int k, int i, F v) { add(k, i, _mm256_mul_ps(v, share)); });
    float* const made = to.at + row * to.pitch + from;
    for (int i = 0; i < n; i += 8) {
      _mm256_storeu_ps(made + i, _mm256_load_ps(x + i)), _mm256_storeu_ps(made + to.apart + i, _mm256_load_ps(y + i));
      _mm256_storeu_ps(made + 2 * to.apart + i, sigmoid(_mm256_add_ps(_mm256_load_ps(mask + i), odds)));
    }
  }
}

// Where the samples of 8 pixels lie in a plane: a square of a few for each. Neighbours mostly read from the same rows, a little further on, so that one load
// has the samples of four pixels, as many as a half of a vector can shuffle
struct Fours {
  // taps: samples from the first one on that a pixel needs of a row
  inline void find(I column, I row, I pitch, int taps) {
    // Of four neighbours the first one reads the first samples, and the first or the last one the upper rows. Where that is not so they count as far apart
    const I c = _mm256_shuffle_epi32(column, 0), r = _mm256_min_epi32(_mm256_shuffle_epi32(row, 0), _mm256_shuffle_epi32(row, 0xff));
    const I right = _mm256_sub_epi32(column, c), down = _mm256_sub_epi32(row, r);
    const I far = _mm256_or_si256(_mm256_or_si256(right, down),
                                  _mm256_or_si256(_mm256_sub_epi32(_mm256_set1_epi32(8 - taps), right), _mm256_sub_epi32(_mm256_set1_epi32(1), down)));
    lower = _mm256_cmpgt_epi32(down, _mm256_setzero_si256());
    if (_mm256_movemask_ps(_mm256_castsi256_ps(far))) {  // something is negative
      rows = kFar, _mm256_store_si256(reinterpret_cast<I*>(at), _mm256_add_epi32(_mm256_mullo_epi32(row, pitch), column));
      return;
    }
    rows = _mm256_testz_si256(lower, lower) ? kSame : kTwo;
    _mm256_store_si256(reinterpret_cast<I*>(at), _mm256_add_epi32(_mm256_mullo_epi32(r, pitch), c));
    const I twice =
        _mm256_shuffle_epi8(_mm256_add_epi32(right, right), _mm256_set_epi32(0x0c0c0c0c, 0x08080808, 0x04040404, 0, 0x0c0c0c0c, 0x08080808, 0x04040404, 0));
    pairs = _mm256_add_epi8(twice, _mm256_set1_epi32(0x03020100));
  }
  I load(const int16_t* row) const {
    return _mm256_inserti128_si256(_mm256_castsi128_si256(_mm_loadu_si128(reinterpret_cast<const __m128i*>(row + at[0]))),
                                   _mm_loadu_si128(reinterpret_cast<const __m128i*>(row + at[4])), 1);
  }
  I pairs;                          // the bytes of the first two samples in what is loaded, for a shuffle
  I lower;                          // all bits of a pixel are set where its rows are one further down
  alignas(32) int at[8];            // the first sample that each half loads, or, far apart, that of every pixel
  enum { kSame, kTwo, kFar } rows;  // the pixels of a four share their rows; do not; they lie far from each other, and of the rest only `at` counts
};

// 8 bilinear samples, (v - kMiddle) kUnit. x, y: in pixels from the middle of the first one
inline F sampled(const Plane& p, F x, F y) {
  x = clamped(x, _mm256_setzero_ps(), all(static_cast<float>(p.w - 1))), y = clamped(y, _mm256_setzero_ps(), all(static_cast<float>(p.h - 1)));
  const I fixed = _mm256_cvtps_epi32(_mm256_mul_ps(x, all(1024))), i = _mm256_srai_epi32(fixed, 10), fx = _mm256_and_si256(fixed, _mm256_set1_epi32(1023));
  const F row = _mm256_floor_ps(y), part = _mm256_sub_ps(y, row);
  const I j = _mm256_cvtps_epi32(row), weights = _mm256_or_si256(_mm256_sub_epi32(_mm256_set1_epi32(1024), fx), _mm256_slli_epi32(fx, 16));
  const auto across = [&](I pairs) { return _mm256_cvtepi32_ps(_mm256_madd_epi16(pairs, weights)); };
  Fours fours;
  fours.find(i, j, _mm256_set1_epi32(static_cast<int>(p.pitch)), 2);
  F v;
  if (fours.rows != Fours::kFar) {
    const auto line = [&](int k) { return across(_mm256_shuffle_epi8(fours.load(p.at + k * p.pitch), fours.pairs)); };
    F a = line(0), b = line(1);
    if (fours.rows == Fours::kTwo) {
      const F lower = _mm256_castsi256_ps(fours.lower);
      a = _mm256_blendv_ps(a, b, lower), b = _mm256_blendv_ps(b, line(2), lower);
    }
    v = lerp(a, b, part);
  } else {
    const I at = _mm256_load_si256(reinterpret_cast<const I*>(fours.at));
    v = lerp(across(gathered(p.at, at)), across(gathered(p.at + p.pitch, at)), part);
  }
  return _mm256_mul_ps(v, all(1.f / 1024));
}

void warp(const Plane frame[2], const Motion& m, int row, float* o, int n) {
  Way w;
  const F down = all(static_cast<float>(row));
  for (int from = 0; from < n; from += kRun) {
    const int count = least(kRun, n - from);
    way(m, row, from, count, false, w);
    const auto sample = [&](int k, int i) {
      const F v = sampled(frame[k], _mm256_add_ps(next(from + i), _mm256_load_ps(w.to[2 * k] + i)), _mm256_add_ps(down, _mm256_load_ps(w.to[2 * k + 1] + i)));
      return _mm256_fmadd_ps(v, all(1 / kUnit), all(kMiddle));
    };
    for (int i = 0; i < count; i += 8) {
      const F s = sample(0, i), t = sample(1, i), low = _mm256_unpacklo_ps(s, t), high = _mm256_unpackhi_ps(s, t);
      float* const to = o + 2 * static_cast<ptrdiff_t>(from + i);
      _mm256_storeu_ps(to, _mm256_permute2f128_ps(low, high, 0x20)), _mm256_storeu_ps(to + 8, _mm256_permute2f128_ps(low, high, 0x31));
    }
  }
}

void fit(const Fit& f, int x0, int x1, int y0, int y1) {
  constexpr int kRow = 4 * (kFitW + 1) + 2 + 14, kRows = 4 * (kFitH + 1) + 2;
  alignas(32) float seen[kRows][kRow], difference[kRows][kRow];
  const int nx = x1 - x0 + 1, ny = y1 - y0 + 1, across = 4 * nx + 2, rows = 4 * ny + 2, left = 4 * x0 - 3;
  const F t = all(f.time), scale = all(1 / f.scale), low = all(0.5f), right = all(f.size[0] - 0.5f), bottom = all(f.size[1] - 0.5f);
  Way w;
  static_assert(kRow <= kRun);
  for (int j = 0; j < rows; ++j) {
    const int y = 4 * y0 - 3 + j;
    if (!j || f.y[y] != f.y[y - 1]) way(f.motion, y, left, across, false, w);  // at full resolution two rows share it
    const F own_y = all(f.own_y[y]), place_y = all(f.y[y]);
    const auto flow = [&](int k, int i) { return _mm256_load_ps(w.to[k] + i); };
    for (int n = 0; n < 2; ++n)
      for (int i = 0; i < across; i += 8) {
        const F v = sampled(f.frame[n], _mm256_fmsub_ps(_mm256_add_ps(_mm256_loadu_ps(f.own_x + left + i), flow(2 * n, i)), scale, low),
                            _mm256_fmsub_ps(_mm256_add_ps(own_y, flow(2 * n + 1, i)), scale, low));
        _mm256_storeu_ps((n ? seen : difference)[j] + i, _mm256_mul_ps(v, all(1 / kUnit)));
      }
    for (int i = 0; i < across; i += 8) {
      // where a frame is sampled outside of its edges they need not show the same: there is no difference to remove
      const auto inside = [&](F p, F last) { return _mm256_and_ps(_mm256_cmp_ps(p, low, _CMP_GE_OQ), _mm256_cmp_ps(p, last, _CMP_LE_OQ)); };
      const F place_x = _mm256_loadu_ps(f.x + left + i);
      const F in = _mm256_and_ps(_mm256_and_ps(inside(_mm256_add_ps(place_x, flow(0, i)), right), inside(_mm256_add_ps(place_x, flow(2, i)), right)),
                                 _mm256_and_ps(inside(_mm256_add_ps(place_y, flow(1, i)), bottom), inside(_mm256_add_ps(place_y, flow(3, i)), bottom)));
      const F q = _mm256_loadu_ps(seen[j] + i), d = _mm256_sub_ps(_mm256_loadu_ps(difference[j] + i), q);
      _mm256_storeu_ps(seen[j] + i, _mm256_fmadd_ps(d, t, q)), _mm256_storeu_ps(difference[j] + i, _mm256_and_ps(d, in));
    }
  }
  // Sums over 4 x 4 pixels, 8 of them side by side: gx, gy, r, gx gx, gx gy, gy gy, gx r, gy r, r r
  constexpr int kProducts = 9;
  alignas(32) float sums[kFitH + 1][kProducts][kFitW + 8];
  for (int j = 0; j < ny; ++j)
    for (int i = 0; i < nx; i += 8) {
      F s[kProducts][4];  // of 8 pixels each
      for (int c = 0; c < 4; ++c) {
        F a[kProducts];
        for (F& v : a) v = _mm256_setzero_ps();
        for (int k = 1; k <= 4 && i + 2 * c < nx; ++k) {
          const int at = 4 * (i + 2 * c) + 1;
          const float *const p = seen[4 * j + k] + at, *const d = difference[4 * j + k] + at;
          const F gx = _mm256_sub_ps(_mm256_loadu_ps(p + 1), _mm256_loadu_ps(p - 1)), gy = _mm256_sub_ps(_mm256_loadu_ps(p + kRow), _mm256_loadu_ps(p - kRow)),
                  r = _mm256_loadu_ps(d);
          a[0] = _mm256_add_ps(a[0], gx), a[1] = _mm256_add_ps(a[1], gy), a[2] = _mm256_add_ps(a[2], r), a[3] = _mm256_fmadd_ps(gx, gx, a[3]);
          a[4] = _mm256_fmadd_ps(gx, gy, a[4]), a[5] = _mm256_fmadd_ps(gy, gy, a[5]), a[6] = _mm256_fmadd_ps(gx, r, a[6]);
          a[7] = _mm256_fmadd_ps(gy, r, a[7]), a[8] = _mm256_fmadd_ps(r, r, a[8]);
        }
        for (int k = 0; k < kProducts; ++k) s[k][c] = a[k];
      }
      for (int k = 0; k < kProducts; ++k) {
        const F v = _mm256_hadd_ps(_mm256_hadd_ps(s[k][0], s[k][1]), _mm256_hadd_ps(s[k][2], s[k][3]));
        _mm256_store_ps(sums[j][k] + i, _mm256_permutevar8x32_ps(v, _mm256_setr_epi32(0, 4, 1, 5, 2, 6, 3, 7)));
      }
    }
  const F damping = all(f.damping), limit = all(f.limit), one = all(1), two = all(2);
  for (int j = y0; j < y1; ++j)
    for (int i = x0; i < x1; i += 8) {
      const auto mean = [&](int k) {
        const float *const a = sums[j - y0][k] + i - x0, *const b = sums[j - y0 + 1][k] + i - x0;
        return _mm256_mul_ps(
            _mm256_add_ps(_mm256_add_ps(_mm256_loadu_ps(a), _mm256_loadu_ps(a + 1)), _mm256_add_ps(_mm256_loadu_ps(b), _mm256_loadu_ps(b + 1))), all(1.f / 64));
      };
      const F x = mean(0), y = mean(1), r = mean(2);
      const auto without = [&](int k, F p, F q) { return _mm256_fnmadd_ps(p, q, mean(k)); };
      const F gxx = without(3, x, x), xy = without(4, x, y), gyy = without(5, y, y), xr = without(6, x, r), yr = without(7, y, r);
      const F xx = _mm256_add_ps(gxx, damping), yy = _mm256_add_ps(gyy, damping);
      const F whole = _mm256_div_ps(one, _mm256_fmsub_ps(xx, yy, _mm256_mul_ps(xy, xy)));
      F u = _mm256_mul_ps(_mm256_fmsub_ps(xy, yr, _mm256_mul_ps(yy, xr)), whole), v = _mm256_mul_ps(_mm256_fmsub_ps(xy, xr, _mm256_mul_ps(xx, yr)), whole);
      const F length = _mm256_sqrt_ps(_mm256_fmadd_ps(u, u, _mm256_mul_ps(v, v)));
      const F less = _mm256_blendv_ps(one, _mm256_div_ps(limit, length), _mm256_cmp_ps(length, limit, _CMP_GT_OQ));
      u = _mm256_mul_ps(u, less), v = _mm256_mul_ps(v, less);
      const I mine = _mm256_cmpgt_epi32(_mm256_set1_epi32(x1 - i), _mm256_setr_epi32(0, 1, 2, 3, 4, 5, 6, 7));  // what lies behind belongs to others
      float* const o = f.u.at + j * f.u.pitch + i;
      _mm256_maskstore_ps(o, mine, _mm256_mul_ps(u, all(f.scale))), _mm256_maskstore_ps(o + f.u.apart, mine, _mm256_mul_ps(v, all(f.scale)));
      if (!f.left) continue;
      F rest = _mm256_fmadd_ps(two, _mm256_fmadd_ps(u, xr, _mm256_mul_ps(v, yr)), without(8, r, r));
      rest = _mm256_fmadd_ps(_mm256_mul_ps(u, u), gxx,
                             _mm256_fmadd_ps(_mm256_mul_ps(v, v), gyy, _mm256_fmadd_ps(_mm256_mul_ps(two, _mm256_mul_ps(u, v)), xy, rest)));
      _mm256_maskstore_ps(f.left + static_cast<ptrdiff_t>(j) * f.u.w + i, mine, _mm256_sqrt_ps(_mm256_max_ps(rest, _mm256_setzero_ps())));
    }
}

// ------------------------------------------------------------------------------------------------ the output

// The weights of 4 samples for a fraction f of 15 bits: from their polynomials in s = f - 1 / 2, whose even and odd parts are for samples 2 and 1 what they are
// for -1 and 0, but for the sign of the odd one
class Cubic {
 public:
  explicit Cubic(const int16_t c[4][2]) {
    for (int k = 0; k < 4; ++k) c_[k] = _mm256_set1_epi32((c[k][0] & 0xffff) | c[k][1] * 65536);
  }
  // f: of 8 pixels, the lower 15 bits of 32. o: for every pixel the weights of samples -1 and 0, and of 2 and 1, times kOne
  void operator()(I f, I o[2]) const {
    const I both = _mm256_shuffle_epi8(f, _mm256_set_epi32(0x0d0c0d0c, 0x09080908, 0x05040504, 0x01000100, 0x0d0c0d0c, 0x09080908, 0x05040504, 0x01000100));
    const I s = _mm256_sub_epi16(_mm256_and_si256(both, _mm256_set1_epi16(0x7fff)), _mm256_set1_epi16(1 << 14)), square = _mm256_mulhrs_epi16(s, s);
    const I even = _mm256_add_epi16(_mm256_mulhrs_epi16(c_[2], square), c_[0]);
    const I odd = _mm256_mulhrs_epi16(_mm256_add_epi16(_mm256_mulhrs_epi16(c_[3], square), c_[1]), s);
    o[0] = _mm256_add_epi16(even, odd), o[1] = _mm256_sub_epi16(even, odd);
  }

 private:
  I c_[4];
};

struct Taps {  // the 4 x 4 samples of 8 pixels and their weights, as Cubic gives them
  I across[2], down[2];
  Fours fours;
};
constexpr int kFraction = 15;  // bits
// Written part by part where it stays: copied it would be read before the parts have arrived there
inline void find(I x, I y, I pitch, const Cubic& cubic, Taps& t) {
  t.fours.find(_mm256_srai_epi32(x, kFraction), _mm256_srai_epi32(y, kFraction), pitch, 4);
  cubic(x, t.across), cubic(y, t.down);
}
inline I samples_of_fours(const Taps& t, const int16_t* c, ptrdiff_t pitch) {
  const I first = t.fours.pairs, last = _mm256_add_epi8(first, _mm256_set1_epi32(0x02020606));  // samples 2 and 1
  const auto line = [&](int k) {
    const I s = t.fours.load(c + k * pitch);
    return _mm256_add_epi32(_mm256_madd_epi16(_mm256_shuffle_epi8(s, first), t.across[0]), _mm256_madd_epi16(_mm256_shuffle_epi8(s, last), t.across[1]));
  };
  // Two sums in the place of one, without their last 14 bits
  const auto both = [](I a, I b) { return _mm256_blend_epi16(_mm256_srli_epi32(a, 14), _mm256_slli_epi32(b, 2), 0xaa); };
  I row[4] = {line(0), line(1), line(2), line(3)};
  if (t.fours.rows == Fours::kTwo) {
    const I below = line(4);
    for (int k = 0; k < 4; ++k) row[k] = _mm256_blendv_epi8(row[k], k < 3 ? row[k + 1] : below, t.fours.lower);
  }
  return _mm256_add_epi32(_mm256_madd_epi16(both(row[0], row[1]), t.down[0]), _mm256_madd_epi16(both(row[3], row[2]), t.down[1]));
}
inline I samples_of_each(const Taps& t, const int16_t* c, ptrdiff_t pitch) {
  const auto turned = [](I pairs) { return _mm256_shufflehi_epi16(_mm256_shufflelo_epi16(pairs, 0xb1), 0xb1); };
  const I last = turned(t.across[1]), last_down = turned(t.down[1]);
  alignas(32) int64_t across[8];
  const I low = _mm256_unpacklo_epi32(t.across[0], last), high = _mm256_unpackhi_epi32(t.across[0], last);
  _mm256_store_si256(reinterpret_cast<I*>(across), _mm256_permute2x128_si256(low, high, 0x20));
  _mm256_store_si256(reinterpret_cast<I*>(across + 4), _mm256_permute2x128_si256(low, high, 0x31));
  const auto rows = [&](int k) {  // sums along the four rows, two values each
    const int16_t* const p = c + t.fours.at[k];
    const auto two = [pitch](const int16_t* a) {  // rows 0 and 2, or 1 and 3
      return _mm256_inserti128_si256(_mm256_castsi128_si256(_mm_loadl_epi64(reinterpret_cast<const __m128i*>(a))),
                                     _mm_loadl_epi64(reinterpret_cast<const __m128i*>(a + 2 * pitch)), 1);
    };
    return _mm256_madd_epi16(_mm256_unpacklo_epi64(two(p), two(p + pitch)), _mm256_set1_epi64x(across[k]));
  };
  const auto four = [&](int k, I down) {
    const I a = _mm256_srai_epi32(_mm256_hadd_epi32(rows(k), rows(k + 1)), 14), b = _mm256_srai_epi32(_mm256_hadd_epi32(rows(k + 2), rows(k + 3)), 14);
    const I s = _mm256_madd_epi16(_mm256_packs_epi32(a, b), down);
    return _mm_add_epi32(_mm256_castsi256_si128(s), _mm256_extracti128_si256(s, 1));
  };
  return _mm256_inserti128_si256(_mm256_castsi128_si256(four(0, _mm256_permute2x128_si256(t.down[0], last_down, 0x20))),
                                 four(4, _mm256_permute2x128_si256(t.down[0], last_down, 0x31)), 1);
}

// The steps of a run of pixels, functions of their own so that the numbers that stay the same stay in registers
APART void find_run(const Plane& p, const Cubic& given, const float* x, const float* y, const float* scale, int from, float row, int n, Taps* t) {
  const Cubic cubic = given;
  const I pitch = _mm256_set1_epi32(static_cast<int>(p.pitch));
  constexpr float kUnits = 1 << kFraction;
  const F sx = all(scale[0] * kUnits), sy = all(scale[1] * kUnits), down = all(row * kUnits), zero = _mm256_setzero_ps(),
          right = all(static_cast<float>(p.w - 1) * kUnits), bottom = all(static_cast<float>(p.h - 1) * kUnits);
  F at = _mm256_mul_ps(next(from), all(kUnits));
  for (int i = 0; i < n; i += 8, ++t, at = _mm256_add_ps(at, all(8 * kUnits)))
    find(_mm256_cvtps_epi32(clamped(_mm256_fmadd_ps(_mm256_load_ps(x + i), sx, at), zero, right)),
         _mm256_cvtps_epi32(clamped(_mm256_fmadd_ps(_mm256_load_ps(y + i), sy, down), zero, bottom)), pitch, cubic, *t);
}
APART void sample_run(const Plane& p, const Taps* t, int n, float* o) {  // from 0 to 1
  const ptrdiff_t pitch = p.pitch;
  const int16_t* const first = p.at - pitch - 1;
  for (int i = 0; i < n; i += 8, ++t) {
    const I v = t->fours.rows == Fours::kFar ? samples_of_each(*t, first, pitch) : samples_of_fours(*t, first, pitch);
    _mm256_store_ps(o + i, clamped(_mm256_fmadd_ps(_mm256_cvtepi32_ps(v), all(1 / (kUnit * kOne)), all(kMiddle)), _mm256_setzero_ps(), all(1)));
  }
}
APART void write_run(const float* first, const float* second, const float* mask, float codes, int bytes, int n, uint8_t* to) {
  for (int i = 0; i < n; i += 8, to += static_cast<ptrdiff_t>(8) * bytes) {
    const F v = lerp(_mm256_load_ps(second + i), _mm256_load_ps(first + i), _mm256_load_ps(mask + i));
    const I c = _mm256_cvttps_epi32(_mm256_fmadd_ps(v, all(codes), all(0.5f)));
    __m128i two = _mm_packus_epi32(_mm256_castsi256_si128(c), _mm256_extracti128_si256(c, 1));
    if (bytes == 1) two = _mm_packus_epi16(two, two);
    if (n - i < 8) {  // the caller's memory ends with the row
      alignas(16) uint8_t last[16];
      _mm_store_si128(reinterpret_cast<__m128i*>(last), two);
      for (int k = 0; k < (n - i) * bytes; ++k) to[k] = last[k];
    } else if (bytes == 1) {
      _mm_storel_epi64(reinterpret_cast<__m128i*>(to), two);
    } else {
      _mm_storeu_si128(reinterpret_cast<__m128i*>(to), two);
    }
  }
}

void output(const Output& o, int row) {
  Way w;
  Taps read[2][kRun / 8];
  alignas(32) float made[2][kRun];
  const Cubic cubic(o.filter);
  for (int from = 0; from < o.w; from += kRun) {
    const int n = least(kRun, o.w - from);
    const bool shared = o.share[0] != 0 || o.share[1] != 0;
    if (shared) {
      float* const three[] = {w.to[0], w.to[1], w.mask};
      along<3, false>(o.motion.field, o.motion.x, o.motion.y, row, from, n, kWhole, three);
    } else {
      way(o.motion, row, from, n, true, w);
      for (int i = 0; i < n; i += 8) _mm256_store_ps(w.mask + i, sigmoid(_mm256_load_ps(w.mask + i)));
    }
    for (int k = 0; k < 2; ++k) {
      const float *const x = w.to[shared ? 0 : 2 * k], *const y = w.to[shared ? 1 : 2 * k + 1], share = shared ? o.share[k] : 1;
      const float scale[2] = {o.per_pixel[0] * share, o.per_pixel[1] * share};
      find_run(o.frame[k][0], cubic, x, y, scale, from, static_cast<float>(row), n, read[k]);
    }
    for (int p = 0; p < o.planes; ++p) {
      for (int k = 0; k < 2; ++k) sample_run(o.frame[k][p], read[k], n, made[k]);
      write_run(made[0], made[1], w.mask, o.codes, o.bytes, n, static_cast<uint8_t*>(o.out[p]) + row * o.stride[p] + static_cast<ptrdiff_t>(from) * o.bytes);
    }
  }
}

}  // namespace

const Kernels& avx2() {
  static constexpr Kernels all = {conv, to_sums, multiply, from_sums, luma, coefficients, halve, reduce, read, warp, field, fit, add, move, output};
  return all;
}

}  // namespace cpu
