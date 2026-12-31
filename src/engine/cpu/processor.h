// What the processor of this computer is and can do.
#pragma once
#include <cstdint>
#include <string>

#include "kernels.h"

namespace cpu {

struct Processor {
  std::string name;  // "AMD Ryzen 7 8845HS"
  bool x86 = false;
  bool avx2 = false;  // with FMA and F16C, and the system keeps their registers
  bool neon = false;
  uint64_t memory = 0;  // bytes
};
const Processor& processor();
int cores();               // physical cores the calling thread can use now
const Kernels* kernels();  // null: there are none for this processor

}  // namespace cpu
