// The kernels for CUDA and where they expect their parameters, written by build.py
#pragma once
#include <cstddef>
#include <cstdint>
#include <map>
#include <string>
#include <vector>

struct CudaKernel {
  int lanes[3];                // of a group
  int lanes_are;               // the specialization constant that says how many instead; -1: none
  int bytes;                   // of all parameters
  int args;                    // byte of the arguments (../shaders/args.h)
  std::vector<int> constants;  // bytes of the specialization constants 0, 1, ...; -1: the kernel has none with this number
  struct Slot {
    int at, bytes;  // at -1: weights, in the constant memory `<name>_weights`
  };
  std::vector<Slot> slots;  // of the bindings 0, 1, ...; no bytes: the kernel has none with this number
};
const std::map<std::string, CudaKernel>& cuda_kernels();  // those that are written in Slang
extern const uint64_t cuda_code[];                        // machine code of all kernels for several generations of GPUs, as nvcc packs it
