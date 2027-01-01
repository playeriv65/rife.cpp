// Private to the program and the second engine it loads. The pair with IDs 1 and 2 has just run at this level.
#pragma once
#include "rife.h"

#ifdef RIFE_BESIDE
extern "C" RIFE_API rife_status rife_benchmark_frame(rife* r, int level);
#else
rife_status rife_benchmark_frame(rife* r, int level);
#endif
