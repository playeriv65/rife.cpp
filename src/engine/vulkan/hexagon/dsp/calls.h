// The calls of hexagon.cpp to the program on the DSP, answered in main.c. FastRPC carries at most one block of bytes there and one back per call.
#pragma once
#include <stdint.h>

// 0 and 1 are FastRPC's own: open and close
enum {
  CALL_START = 2,  // StartCall. Clocks, on-chip memory, threads
  CALL_MATRIX,     // back: int32_t, whether a product with the matrix unit in fp16 is right. Some chips lack it; then the call fails
  CALL_MAP,        // MapCall. A buffer of rpcmem
  CALL_FITS,       // a NetDesc (net.h) without addresses; back: int32_t, whether it has room
  CALL_LOAD,       // LoadCall; back: int32_t, the number of the network
  CALL_RUN         // RunCall; back: net_run's 3 doubles per stage
};
typedef struct {
  uint32_t corner;  // voltage level of the bus: 1 the lowest, 2 SVS, 4 nominal, 6 turbo; the core gets two more. 0: the highest
  uint32_t most;    // bytes of the on-chip memory that it takes, 0: all
} StartCall;
typedef struct {
  uint32_t fd, size;
} MapCall;
typedef struct {
  uint32_t fd, desc;  // the NetDesc is at this byte of the mapped buffer
} LoadCall;
typedef struct {
  int32_t index;
  uint32_t first, last, slot;
} RunCall;
