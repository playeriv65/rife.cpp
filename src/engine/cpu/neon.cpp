// The loops for processors of ARM with 64 bits
#include "neon.h"

#include "loops.h"

const cpu::Kernels& cpu::neon() { return kLoops; }
