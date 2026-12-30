// Frames of the caller in any memory of CUDA (cuMemAlloc, tensors of PyTorch), for the Vulkan engine. CUDA copies them inside of the GPU to memory of Vulkan
// that it can address too, and outputs back. Its driver is only asked if the program has loaded it: nobody else can have such an address.
#pragma once
#include <memory>
#include <mutex>

#include "network.h"

class CudaMemory {
 public:
  static constexpr int kJobs = 3;
  explicit CudaMemory(const Vulkan& vk);  // which outlives it
  ~CudaMemory();
  // Whether this is an address of CUDA. Throws if the engine cannot take it: on another GPU, or rows from bottom to top
  bool has(const void* memory, ptrdiff_t stride);
  const Buf& buffer(int job, int which, size_t bytes);  // for the frames 0 and 1 and the output of a job
  struct Rows {
    const void* memory;  // of the caller
    ptrdiff_t stride;
    size_t at, pitch;  // in the buffer
    size_t bytes;      // of a row
    int rows;
  };
  void copy(const Buf& buffer, const Rows& r, bool in);  // in: to the buffer
  void finish();                                         // waits for all copies so far

 private:
  struct State;
  const Vulkan& vk_;
  std::mutex mutex_;  // of the next
  std::unique_ptr<State> state_;
};
