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
  unsigned ctx;  // HAP_compute_res
  int threads;   // with HVX
  int rest;      // between two calls of the host: 0 clocks and units stay on, 1 no votes for clocks, 2 HMX is off too, and with it the content of the VTCM
} Runtime;
extern Runtime rt;

int rt_start(int threads, int corner, int rest, uint32_t* info);
int rt_awake(bool on);  // around every call that computes; does what `rest` says
void rt_stop(void);
// Starts job(arg, i, n) on the first n threads; the caller goes on. Threads poll for 100 us after their last job, then they sleep.
void rt_start_job(Job job, void* arg, int n);
void rt_wait(void);                 // until all are done
int rt_map(int fd, uint32_t size);  // a buffer of rpcmem
int rt_unmap(int fd);
void* rt_ptr(int fd);    // cached mapping; 0 if there is none
bool rt_hmx_lock(void);  // for the calling thread
void rt_hmx_unlock(void);

static inline uint64_t cycles(void) {
  uint64_t c;
  asm volatile("%0 = c15:14" : "=r"(c));
  return c;
}
static inline uint64_t ticks(void) {  // 19.2 MHz
  uint64_t c;
  asm volatile("%0 = c31:30" : "=r"(c));
  return c;
}
#define US(t) ((double)(t) / 19.2)
static inline void relax(void) { asm volatile("pause(#8)"); }
static inline void asm_sync(void) { asm volatile("syncht" : : : "memory"); }

// ---------------------------------------------------------------------------------------------------------------------------------- DMA
// Every hardware thread has its own engine; descriptors of one thread run in order.
typedef struct Dma {
  struct Dma* next;
  uint32_t dst_stride : 24, desc_size : 2, dst_comp : 1, src_comp : 1, dst_bypass : 1, src_bypass : 1, order : 1, done : 1;
  uint32_t src, dst;
  uint32_t type : 8, src_upper : 8, dst_upper : 8, allocation : 2, reserved0 : 2, transform : 4;
  uint32_t row : 24, rows_lo : 8;
  uint32_t rows_hi : 8, src_stride : 24;
  uint32_t offset : 24, reserved1 : 8;
} ALIGNED(64) Dma;

static inline void dma_set(volatile Dma* d, void* dst, const void* src, uint32_t row, uint32_t rows, uint32_t dst_stride, uint32_t src_stride) {
  *(Dma*)d = (Dma){.next = 0,
                   .dst_stride = dst_stride,
                   .desc_size = 1,
                   .dst_bypass = 1,
                   .src_bypass = 1,
                   .src = (uint32_t)src,
                   .dst = (uint32_t)dst,
                   .type = 9,
                   .row = row,
                   .rows_lo = rows & 255,
                   .rows_hi = rows >> 8,
                   .src_stride = src_stride};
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
static inline void dma_wait(volatile Dma* d) {
  while (!d->done) {
    unsigned r;
    asm volatile("%0 = dmpoll" : "=r"(r) : : "memory");
  }
}
static inline void dma_drain(void) {
  unsigned r;
  asm volatile("%0 = dmwait" : "=r"(r) : : "memory");
}

// Transfers of one thread, which run in their order while it goes on. The descriptor that dma_push returns says when one is done; it is used again
// DMA_QUEUE transfers later.
enum { DMA_QUEUE = 64 };
typedef struct {
  Dma d[DMA_QUEUE];
  unsigned pushed;
} DmaQueue;
typedef struct {
  void* dst;
  const void* src;
  uint32_t row, rows, dst_stride, src_stride;
} Copy;
static inline volatile Dma* dma_push(DmaQueue* q, const Copy* c, int n) {  // together: every start costs the thread some hundred cycles
  volatile Dma *before = &q->d[(q->pushed + DMA_QUEUE - 1) % DMA_QUEUE], *first = &q->d[q->pushed % DMA_QUEUE], *d = first;
  for (int i = 0; i < n; ++i) {
    volatile Dma* last = d;
    d = &q->d[(q->pushed + i) % DMA_QUEUE];
    if (q->pushed + i >= DMA_QUEUE) dma_wait(d);
    dma_set(d, c[i].dst, c[i].src, c[i].row, c[i].rows, c[i].dst_stride, c[i].src_stride);
    if (i) last->next = (Dma*)d;
  }
  if (q->pushed)
    dma_link(before, first);
  else
    dma_start(first);
  q->pushed += n;
  return d;
}

// ---------------------------------------------------------------------------------------------------------------------------------- HMX
// Tile: [pixel pair: 16][channel: 32][pixel of the pair: 2] fp16; weights [input channel pair: 16][output channel: 32][input channel of the pair: 2].
static inline void hmx_bias(const void* p) { asm volatile("bias = mxmem2(%0)" : : "r"(p) : "memory"); }
static inline void hmx_clear(void) { asm volatile("mxclracc.hf"); }
// Adds the product of n (at most 32) tiles of 32 input channels each, behind each other; bytes = n TILE - 1. The thread waits for the unit: scalar code
// between two of these costs its full time.
static inline void hmx_mul(const void* act, const void* w, int bytes) {
  asm volatile("{ activation.hf = mxmem(%0, %2):deep\n weight.hf = mxmem(%1, %2) }" : : "r"(act), "r"(w), "r"(bytes));
}
// Writes the sums and clears them (the form with :retain would keep them)
static inline void hmx_store(void* out) { asm volatile("mxmem(%0, %1):after.hf = acc" : : "r"(out), "r"(0) : "memory"); }
