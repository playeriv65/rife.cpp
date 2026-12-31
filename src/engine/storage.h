// Large CPU maps and frame copies must leave the process when the engine closes.
// On Android the heap can keep hundreds of MB of freed pages for the next movie.
#pragma once
#include <vector>

#ifdef __ANDROID__
#include <sys/mman.h>

#include <cstdint>
#include <memory>
#include <new>

template <class T>
struct CpuAllocator {
  using value_type = T;
  CpuAllocator() = default;
  template <class U>
  CpuAllocator(const CpuAllocator<U>&) noexcept {}
  template <class U>
  bool operator==(const CpuAllocator<U>&) const noexcept {
    return true;
  }
  template <class U>
  bool operator!=(const CpuAllocator<U>&) const noexcept {
    return false;
  }

  static constexpr size_t kMap = (64 * 1024) / sizeof(T);
  T* allocate(size_t n) {
    if (n < kMap) return std::allocator<T>().allocate(n);
    if (n > SIZE_MAX / sizeof(T)) throw std::bad_alloc();
    void* const p = mmap(nullptr, n * sizeof(T), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (p == MAP_FAILED) throw std::bad_alloc();
    return static_cast<T*>(p);
  }
  void deallocate(T* p, size_t n) noexcept {
    if (n < kMap)
      std::allocator<T>().deallocate(p, n);
    else
      munmap(p, n * sizeof(T));
  }
};
template <class T>
using CpuStorage = std::vector<T, CpuAllocator<T>>;
#else
template <class T>
using CpuStorage = std::vector<T>;
#endif
