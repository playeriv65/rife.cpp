// Pictures between the memory of the caller and that of the engine. One thread copies 5 to 10 GB/s, less into memory that is new to the process; several
// come close to what the memory can do.
#pragma once
#include <algorithm>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <functional>
#include <mutex>
#include <thread>
#include <vector>
#if defined(__SSE2__) || defined(_M_X64)
#include <immintrin.h>
#define RIFE_SSE2
#endif

// Samples from 0 to 1 as codes of 16 bits, the nearest one, and back. What is outside becomes the closest code, what is no number 0. The kernels `unpack_32`
// and `pack_32` do the same for memory of the GPU
inline void to_codes(uint16_t* to, const float* from, size_t n) {
  size_t i = 0;
#ifdef RIFE_SSE2  // not every compiler finds this by itself
  const __m128 most = _mm_set1_ps(65535), one = _mm_set1_ps(1), half = _mm_set1_ps(0.5f);
  const __m128i middle = _mm_set1_epi32(32768);
  const auto four = [&](const float* f) {
    const __m128 v = _mm_min_ps(_mm_max_ps(_mm_loadu_ps(f), _mm_setzero_ps()), one);
    return _mm_sub_epi32(_mm_cvttps_epi32(_mm_add_ps(_mm_mul_ps(v, most), half)), middle);  // SSE2 packs numbers with a sign only
  };
  for (; i + 8 <= n; i += 8)
    _mm_storeu_si128(reinterpret_cast<__m128i*>(to + i), _mm_xor_si128(_mm_packs_epi32(four(from + i), four(from + i + 4)), _mm_set1_epi16(-32768)));
#endif
  for (; i < n; ++i) {
    const float v = from[i] > 0 ? from[i] < 1 ? from[i] : 1 : 0;
    to[i] = static_cast<uint16_t>(v * 65535 + 0.5f);  // NOLINT(bugprone-incorrect-roundings): the same as above, also where the sum is rounded
  }
}
inline void from_codes(float* to, const uint16_t* from, size_t n) {
  constexpr float kStep = 1.f / 65535;
  size_t i = 0;
#ifdef RIFE_SSE2
  const __m128 step = _mm_set1_ps(kStep);
  const __m128i zero = _mm_setzero_si128();
  for (; i + 8 <= n; i += 8) {
    const __m128i v = _mm_loadu_si128(reinterpret_cast<const __m128i*>(from + i));
    _mm_storeu_ps(to + i, _mm_mul_ps(_mm_cvtepi32_ps(_mm_unpacklo_epi16(v, zero)), step));
    _mm_storeu_ps(to + i + 4, _mm_mul_ps(_mm_cvtepi32_ps(_mm_unpackhi_epi16(v, zero)), step));
  }
#endif
  for (; i < n; ++i) to[i] = static_cast<float>(from[i]) * kStep;
}

// Threads that share the rows of a picture with whoever asks, one copy after the other: each has the whole memory. They start with the first large one
class Copies {
 public:
  Copies() = default;
  ~Copies() {
    {
      const std::lock_guard<std::mutex> lock(mutex_);
      ended_ = true;
    }
    wake_.notify_all();
    for (std::thread& t : threads_) t.join();
  }
  Copies(const Copies&) = delete;
  Copies& operator=(const Copies&) = delete;

  // f(first, last) for pieces of about 1 MB, where a row has so many bytes. f does not throw
  void share(int rows, size_t bytes, const std::function<void(int, int)>& f) {
    const int step = static_cast<int>(std::max<size_t>(1, (size_t{1} << 20) / std::max<size_t>(1, bytes)));
    if (rows <= step) return f(0, rows);
    const std::lock_guard<std::mutex> turn(turn_);
    std::unique_lock<std::mutex> lock(mutex_);
    // More than 8 do not get more out of the memory
    while (static_cast<int>(threads_.size()) + 1 < std::clamp(static_cast<int>(std::thread::hardware_concurrency()) / 2, 1, 8))
      threads_.emplace_back([this] {
        std::unique_lock<std::mutex> l(mutex_);
        for (;;) {
          wake_.wait(l, [&] { return ended_ || next_ < rows_; });
          if (ended_) return;
          help(l);
        }
      });
    f_ = &f, rows_ = rows, step_ = step, next_ = 0;
    wake_.notify_all();
    help(lock);
    done_.wait(lock, [&] { return !busy_; });
  }

  void copy(char* to, ptrdiff_t to_stride, const char* from, ptrdiff_t from_stride, size_t bytes, int rows) {
    share(rows, bytes, [=](int first, int last) {
      if (to_stride == from_stride && to_stride == static_cast<ptrdiff_t>(bytes))
        std::memcpy(to + first * to_stride, from + first * from_stride, bytes * (last - first));
      else
        for (int y = first; y < last; ++y) std::memcpy(to + y * to_stride, from + y * from_stride, bytes);
    });
  }

 private:
  void help(std::unique_lock<std::mutex>& lock) {
    for (++busy_; next_ < rows_;) {
      const int first = next_, last = next_ = std::min(first + step_, rows_);
      lock.unlock();
      (*f_)(first, last);
      lock.lock();
    }
    if (!--busy_) done_.notify_all();
  }

  std::mutex turn_, mutex_;
  std::condition_variable wake_, done_;
  const std::function<void(int, int)>* f_ = nullptr;
  int rows_ = 0, step_ = 1, next_ = 0, busy_ = 0;  // of the present copy; how many threads are at it
  std::vector<std::thread> threads_;
  bool ended_ = false;
};
