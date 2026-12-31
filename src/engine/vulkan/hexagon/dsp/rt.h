// What every program on the DSP needs: threads, the HMX lock, VTCM, DMA, clock votes, buffers shared with the CPU and the GPU.
#pragma once
#include <hexagon_protos.h>
#include <hexagon_types.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "AEEStdErr.h"
#include "HAP_farf.h"

#define VLEN 128
#define TILE 2048  // bytes of an HMX tile: 32 pixels x 32 channels fp16
#define MAX_HVX 8
#define HELPERS 3  // threads without HVX
#define ALIGNED(n) __attribute__((aligned(n)))

typedef void (*Job)(void* arg, int thread, int threads);  // thread: 0 .. rt.threads - 1 have an HVX unit each, the helpers follow

typedef struct {
  uint8_t* vtcm;
  uint32_t vtcm_size;
  unsigned ctx;  // of the on-chip memory and the matrix unit
  unsigned ticks_ms;
  int threads;  // with HVX
} Runtime;
extern Runtime rt;

int rt_start(int corner, unsigned most);  // bytes of on-chip memory, 0: all
void rt_stop(void);                       // also ends the mappings
// Starts job(arg, i, n) on the first n threads; the caller goes on. Threads poll for 100 us after their last job, then they sleep.
void rt_start_job(Job job, void* arg, int n);
void rt_wait(void);                 // until all are done
int rt_map(int fd, uint32_t size);  // a buffer of rpcmem
void* rt_ptr(int fd);               // cached mapping; 0 if there is none
bool rt_hmx_lock(void);             // for the calling thread
void rt_hmx_unlock(void);
bool rt_matrix_works(
    void);  // whether there is one, for fp16, and it computes right; without it the instructions end this process. Writes to the on-chip memory

static inline uint64_t ticks(void) {  // QTimer
  uint64_t c;
  asm volatile("%0 = c31:30" : "=r"(c));
  return c;
}
static inline double us_of(uint64_t t) { return (double)t * 1000 / rt.ticks_ms; }
bool waiting(uint64_t since);
static inline void relax(void) { asm volatile("pause(#8)"); }
static inline void asm_sync(void) { asm volatile("syncht" : : : "memory"); }

// ---------------------------------------------------------------------------------------------------------------------------------- DMA
// Every hardware thread has its own engine; descriptors of one thread run in order.
// Older generations count rows and strides with 16 bits
#if __HVX_ARCH__ < 75
typedef struct Dma {
  struct Dma* next;
  uint32_t reserved0 : 24, desc_size : 2, dst_comp : 1, src_comp : 1, dst_bypass : 1, src_bypass : 1, order : 1, done : 1;
  uint32_t src, dst;
  uint32_t type : 8, reserved1 : 24;
  uint32_t row : 16, rows : 16;
  uint32_t src_stride : 16, dst_stride : 16;
  uint32_t src_offset : 16, dst_offset : 16;
} ALIGNED(64) Dma;
#define DMA_MAX UINT16_MAX
#define DMA_ROWS(n) .type = 0, .rows = (n)
#else
typedef struct Dma {
  struct Dma* next;
  uint32_t dst_stride : 24, desc_size : 2, dst_comp : 1, src_comp : 1, dst_bypass : 1, src_bypass : 1, order : 1, done : 1;
  uint32_t src, dst;
  uint32_t type : 8, src_upper : 8, dst_upper : 8, allocation : 2, reserved0 : 2, transform : 4;
  uint32_t row : 24, rows_lo : 8;
  uint32_t rows_hi : 8, src_stride : 24;
  uint32_t offset : 24, reserved1 : 8;
} ALIGNED(64) Dma;
#define DMA_MAX 0xffffffu
#define DMA_ROWS(n) .type = 9, .rows_lo = (n) & 255, .rows_hi = (n) >> 8
#endif

static inline void dma_set(volatile Dma* d, void* dst, const void* src, uint32_t row, uint32_t rows, uint32_t dst_stride, uint32_t src_stride) {
  *(Dma*)d = (Dma){.next = 0,
                   .dst_stride = dst_stride,
                   .desc_size = 1,
                   .dst_bypass = __HVX_ARCH__ >= 73,
                   .src_bypass = __HVX_ARCH__ >= 73,
                   .src = (uint32_t)src,
                   .dst = (uint32_t)dst,
                   .row = row,
                   .src_stride = src_stride,
                   DMA_ROWS(rows)};
}
static inline void dma_start(volatile Dma* d) {
  asm volatile("syncht" : : : "memory");  // what it copies may still be on its way to VTCM
  asm volatile("release(%0):at" : : "r"(d) : "memory");
  asm volatile("dmstart(%0)" : : "r"(d));
}
static inline void dma_link(volatile Dma* tail, volatile Dma* d) {
  asm volatile("syncht" : : : "memory");
  asm volatile("release(%0):at" : : "r"(d) : "memory");
  asm volatile("dmlink(%0, %1)" : : "r"(tail), "r"(d));
}

// ---------------------------------------------------------------------------------------------------------------------------------- HMX
// Tile: [pixel pair: 16][channel: 32][pixel of the pair: 2] fp16; weights [input channel pair: 16][output channel: 32][input channel of the pair: 2].
// Written as numbers, because the released LLVM 23 has no names for them; the encodings are those of LLVM's main branch, HexagonDepInstrInfo.td (Apache-2.0).
// HMX_<register> is its number; bits 14 and 15 end the packet, 14 alone goes on.
asm(".irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31\n .set HMX_r\\n, \\n\n .endr");
// v68: bias = mxmem(p), one zero word per column. The conversion control of :after.hf is the last byte of a tile.
#if __HVX_ARCH__ == 68
enum { HMX_UNIT = 0, HMX_STORE = TILE - 1 };
static inline void hmx_bias(const void* p) { asm volatile(".word 0x9200c3ff | HMX_%0 << 16" : : "r"(p) : "memory"); }
#else
enum { HMX_UNIT = 0x3c00, HMX_STORE = 0 };
// v69 already stores with unit scale. Loading the later scale table clips the output.
#if __HVX_ARCH__ == 69
static inline void hmx_bias(const void* p) { (void)p; }
#else
// bias = mxmem2(p)
static inline void hmx_bias(const void* p) { asm volatile(".word 0x9200c3fe | HMX_%0 << 16" : : "r"(p) : "memory"); }
#endif
#endif
// mxclracc.hf
static inline void hmx_clear(void) { asm volatile(".word 0xa6e0c013"); }
// Adds the product of n (at most 32) tiles of 32 input channels each, behind each other; bytes = n TILE - 1. The thread waits for the unit: scalar code
// between two of these costs its full time. { activation.hf = mxmem(act, bytes):deep; weight.hf = mxmem(w, bytes) }
static inline void hmx_product(const void* act, const void* w, int bytes) {
#if __HVX_ARCH__ == 69
  const int control = (bytes + 1) | 0x7c;
#else
  const int control = bytes;
#endif
  asm volatile(".word 0x920040e2 | HMX_%0 << 16 | HMX_%2 << 8, 0x9200e0ef | HMX_%1 << 16 | HMX_%3 << 8" : : "r"(act), "r"(w), "r"(control), "r"(bytes));
}
static inline void hmx_mul(const void* act, const void* w, int bytes) {
#if __HVX_ARCH__ == 69
  // A row of three taps at 192 channels takes 18 tiles. Keep the sums across the two products.
  const int limit = 16 * TILE;
  if (bytes >= limit) {
    hmx_product(act, w, limit - 1);
    act = (const uint8_t*)act + limit;
    w = (const uint8_t*)w + limit;
    bytes -= limit;
  }
#endif
  hmx_product(act, w, bytes);
}
// Store without :retain. On v68 explicitly clear as on the OnePlus 9. mxmem(out, HMX_STORE):after.hf = acc
static inline void hmx_store(void* out) {
  asm volatile(".word 0xa6e0e004 | HMX_%0 << 16 | HMX_%1 << 8" : : "r"(out), "r"(HMX_STORE) : "memory");
#if __HVX_ARCH__ == 68
  hmx_clear();
#endif
}
