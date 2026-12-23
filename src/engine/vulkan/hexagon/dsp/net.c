// The network on the DSP: one HMX thread, HVX threads, two DMA threads. Each works through its own list, built once by net_load; a row of a feature map
// has flags that say what was done with it, and a thread waits for the flags its next item needs. Nothing else synchronises them.
//
// Feature map: rows of the grid are rows in memory. A row of w pixels is cut into 32 segments of `cols` pixels; tile c of the row holds pixel c of every
// segment (lane s: pixel c + s cols). So the neighbours of a tile's pixels are in the tiles next to it, and a tap of a convolution is an aligned tile; only
// beyond the segments' ends a lane has to move, which is what the halo columns hold. Tiles of one position follow each other by channel, so the three
// taps of a row are one HMX product.
#include "net.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "rt.h"

typedef volatile uint16_t Flag;  // equals `gen` when done for this run
static uint16_t gen;             // of the network that runs

typedef struct {
  uint8_t* base;
  int rows, cols, tiles, ring, halo;  // ring: rows that have memory
  int width;                          // pixels; lanes behind it are zero
  int pitch;
  Flag *raw, *ready, *used;  // per row: written by HMX; complete; no longer needed
} Map;

typedef struct {
  Map *in, *out;
  int row0, nrows, col0, ncols;  // taps: rows istride y + row0 + i dilation, columns icol c + col0 + i dilation
  int istride, icol, dilation;
  int orows, oy, ocols, ox;  // output: row orows y + oy, column ocols c + ox
  int variants;              // > 1: output column c reads input column c / variants with filter c % variants
  uint32_t bytes;
  const uint8_t* w;  // filter in VTCM
  const HVX_Vector* bias;
  Flag *loaded, *done;
} Conv;
typedef struct {  // one row on the HMX unit
  const Conv* k;
  Flag* need[6];     // what no earlier task has waited for
  int y, convs;      // convs: this many of k, k + 1, ... write the row together
  int used0, used1;  // rows of the input that are not needed after it
  bool last;         // of its layer
} Task;
typedef struct Work Work;
struct Work {                                // one row on an HVX thread
  void (*f)(const Work*, uint8_t* scratch);  // scratch: SCRATCH bytes of VTCM
  Map *in, *out;
  const HVX_Vector* bias;
  int y;
};
enum { IN, OUT, WEIGHTS };  // lists of transfers, a DMA thread each
typedef struct {            // a DMA transfer
  void* dst;
  const void* src;
  uint32_t row, rows, dst_pitch, src_pitch;
  uint32_t dst_slot, src_slot;  // bytes further for the frame in the next slot
  int gate, tell;               // value of the GPU's word before it may start, of the DSP's word when it is done; 0: none
  Flag* need[2];
  Flag* set[2];
} Move;

enum { SCRATCH = 16 << 10 };  // a full-resolution block needs 8 bytes per column of the picture, the encoder 2 and two vectors
enum { MAX_CONVS = 80, MAX_MAPS = 120, QUEUE = 32 };
enum { TASKS = 11, WORKS = 21, MOVES = 6, FLAGS = 70 };  // at most, per row of the picture
typedef struct {
  Task* task;
  Work* work;
  Move* move[3];
  int tasks, works, moves[3];
  int conv;    // first one
  Flag* done;  // a coarse block: its output is in memory
} Stage;
typedef struct {
  uint8_t *shared, *words;  // words: the description in the shared buffer, WORD_... count from there
  NetDesc d;
  Conv conv[MAX_CONVS];
  Map map[MAX_MAPS];
  Flag* flag;  // these four with the room that `rows` need
  Task* task;
  Work* work;
  Move* move[3];
  int rows;
  Stage stage[MAX_BLOCKS + 1];  // encoder, blocks
  uint16_t gen;                 // number of the last run
  int convs, maps, flags, tasks, works, moves[3];
  uint8_t *zero, *scale, *scratch, *ring, *arena;                          // ring: of filters; arena: of maps
  uint32_t ring_size, arena_size, arena_at, arena_most, ring_at, largest;  // largest: filter of a layer
  bool from_end;
  uint32_t first_part;  // of the memory of the block before: what its first and last phases use
  uint32_t weight_at;
} Net;
static Net *all[MAX_NETS], *net;  // the one that is built or runs
static struct {
  int first, last, slot;
  atomic_int next[MAX_BLOCKS + 1];
  uint64_t start, from[MAX_BLOCKS + 1], until[MAX_BLOCKS + 1], waited[MAX_BLOCKS + 1];  // ticks, cycles
} job;

static inline void set(Flag* f) { __atomic_store_n(f, gen, __ATOMIC_RELEASE); }
static inline bool is_set(const Flag* f) { return __atomic_load_n(f, __ATOMIC_ACQUIRE) == gen; }
static __attribute__((noinline)) void wait_long(const Flag* f) {
  const uint64_t t = ticks();
  while (!is_set(f)) {
    relax();
    if (ticks() - t > 19200000ull * 3) {  // an error in the lists; the process on the DSP ends and the call returns
      FARF(ERROR, "flag %d never set", (int)(f - net->flag));
      abort();
    }
  }
}
static inline void wait_for(const Flag* f) {
  if (!is_set(f)) wait_long(f);
}
static inline uint8_t* cell(const Map* m, int y, int c) {
  return (y < 0 || y >= m->rows ? net->zero : m->base + (y % m->ring) * m->pitch) + (c + m->halo) * m->tiles * TILE;
}

// ------------------------------------------------------------------------------------------------------------------------- HMX
// MNN: after a pause the unit may lose its first instructions, and the scales right behind them
static void hmx_wake(void) {
  hmx_clear(), hmx_clear();
  hmx_bias(net->scale), hmx_bias(net->scale);
}
static void conv_row(const Conv* k, int y) {
  const Map *in = k->in, *out = k->out;
  const uint8_t* row[3];
  for (int r = 0; r < k->nrows; ++r) row[r] = cell(in, k->istride * y + k->row0 + r * k->dilation, k->col0);
  uint8_t* o = cell(out, k->orows * y + k->oy, k->ox);
  if (k->variants > 1) {  // the first layer: one tile per row of the filter
    const uint8_t *a0 = row[0], *a1 = row[1], *a2 = row[2];
    for (int c = 0; c < out->cols; c += k->variants, a0 += TILE, a1 += TILE, a2 += TILE) {
      const uint8_t* w = k->w;
      for (int i = out->cols - c < k->variants ? out->cols - c : k->variants; i; --i, w += 3 * TILE, o += TILE) {
        hmx_mul(a0, w, TILE - 1), hmx_mul(a1, w + TILE, TILE - 1), hmx_mul(a2, w + 2 * TILE, TILE - 1);
        hmx_store(o);
      }
    }
    return;
  }
  const int tiles = out->tiles, cells = out->cols / k->ocols, in_step = k->icol * in->tiles * TILE, skip = (k->ocols - 1) * tiles * TILE;
  if (k->dilation == 1) {  // the taps of a row are one product
    const int n = k->ncols * in->tiles * TILE;
    const uint8_t *a0 = row[0], *a1 = row[1], *a2 = row[k->nrows - 1];
    const bool three = k->nrows == 3;
    for (int c = cells; c; --c, a0 += in_step, a1 += in_step, a2 += in_step, o += skip) {
      const uint8_t* w = k->w;
      if (three)
        for (int t = tiles; t; --t, w += 3 * n, o += TILE) hmx_mul(a0, w, n - 1), hmx_mul(a1, w + n, n - 1), hmx_mul(a2, w + 2 * n, n - 1), hmx_store(o);
      else
        for (int t = tiles; t; --t, w += 2 * n, o += TILE) hmx_mul(a0, w, n - 1), hmx_mul(a1, w + n, n - 1), hmx_store(o);
    }
    return;
  }
  const int n = in->tiles * TILE, apart = k->dilation * n;
  for (int c = 0; c < cells; ++c, o += skip) {
    const uint8_t* w = k->w;
    for (int t = tiles; t; --t, o += TILE) {
      for (int r = 0; r < k->nrows; ++r)
        for (int i = 0; i < k->ncols; ++i, w += n) hmx_mul(row[r] + c * in_step + i * apart, w, n - 1);
      hmx_store(o);
    }
  }
}
// The unit works behind the thread. The flags of rows that it has been told to read and write are set once a load of the last one has returned. That load stops
// the thread for 0.2 us, so it is done for several rows together, and before the thread would wait for another one.
enum { UNCONFIRMED = 8 };
static struct {
  Flag* flag[8 * UNCONFIRMED];
  const uint8_t* last;
  int flags, rows;
} written;
static void confirm(void) {
  if (written.last) *(const volatile uint32_t*)written.last;
  asm_sync();
  for (int i = 0; i < written.flags; ++i) set(written.flag[i]);
  written.last = 0, written.flags = written.rows = 0;
}
static inline uint32_t wait_hmx(const Flag* f) {  // cycles
  if (is_set(f)) return 0;
  const uint64_t t = cycles();
  confirm();
  wait_for(f);
  hmx_wake();
  return cycles() - t;
}
static void run_tasks(int stage) {
  const Stage* s = &net->stage[stage];
  uint64_t waited = 0;
  for (const Task *t = s->task, *end = t + s->tasks; t < end; ++t) {
    const Conv* k = t->k;
    const Map *in = k->in, *out = k->out;
    for (int i = 0; i < 6 && t->need[i]; ++i) waited += wait_hmx(t->need[i]);
    if (t == s->task) job.from[stage] = ticks(), waited = 0;
    for (int c = 0; c < t->convs; ++c) conv_row(k + c, t->y);
    for (int y = t->used0; y < t->used1; ++y) written.flag[written.flags++] = &in->used[y];
    const int yo = k->orows * t->y + k->oy;
    written.last = cell(out, yo, out->cols) - 4;
    written.flag[written.flags++] = &out->raw[yo];
    if (t->last)
      for (int c = 0; c < t->convs; ++c) written.flag[written.flags++] = k[c].done;
    if (++written.rows == UNCONFIRMED) confirm();
  }
  confirm();
  job.waited[stage] = waited;
}

// ------------------------------------------------------------------------------------------------------------------------- HVX
// Lanes of a tile: vector p holds pixel 2 p in the even and 2 p + 1 in the odd halfwords. Mask for vector p when the first n lanes are valid
// HVX instructions have latencies of several cycles. The compiler fills them in straight code, and only if no store that may alias stands between: so
// loops over the 16 vectors of a tile are written out, and take four vectors from the loads to the stores when they go from one map to another.
#define TILE_VECTORS(p) _Pragma("clang loop unroll(full)") for (int p = 0; p < 16; ++p)
#define BY4(p) _Pragma("clang loop unroll(full)") for (int p = 0; p < 16; p += 4)
#define EACH(i) _Pragma("clang loop unroll(full)") for (int i = 0; i < 4; ++i)
typedef struct {
  HVX_Vector v[4];
} V4;
static inline V4 load4(const HVX_Vector* p) { return (V4){{p[0], p[1], p[2], p[3]}}; }
static inline void store4(HVX_Vector* p, V4 x) { p[0] = x.v[0], p[1] = x.v[1], p[2] = x.v[2], p[3] = x.v[3]; }
static inline HVX_Vector biased(HVX_Vector v, HVX_Vector b) { return Q6_Vhf_equals_Vqf16(Q6_Vqf16_vadd_VhfVhf(v, b)); }
static inline HVX_Vector leaky(HVX_Vector x) { return Q6_Vhf_vmax_VhfVhf(x, Q6_Vhf_equals_Vqf16(Q6_Vqf16_vmpy_VhfVhf(x, Q6_Vh_vsplat_R(0x3266)))); }  // 0.2
static inline V4 activated4(const HVX_Vector* p, HVX_Vector b) {
  V4 x = load4(p);
  EACH(i) x.v[i] = leaky(biased(x.v[i], b));
  return x;
}
// Tile of two rows of 32 fp16 per vector: lane s holds the 32 values at from + s step
static inline void take_tile(HVX_Vector* o, const uint8_t* from, int step) {
  BY4(p) {
    V4 a, b;
    EACH(i) a.v[i] = *(const HVX_UVector*)(from + 2 * (p + i) * step), b.v[i] = *(const HVX_UVector*)(from + (2 * (p + i) + 1) * step);
    EACH(i) a.v[i] = Q6_V_lo_W(Q6_W_vshuff_VVR(b.v[i], a.v[i], -2));
    store4(o + p, a);
  }
}
static inline HVX_Vector lanes(int n, int p) { return Q6_V_vsplat_R(2 * p + 1 < n ? 0xffffffff : 2 * p < n ? 0xffff : 0); }
static inline int valid_lanes(const Map* m, int c) { return c >= m->width ? 0 : (m->width - c - 1) / m->cols + 1; }

// dst[lane s] = src[lane s - by], zero where there is none
static void shift_lanes(HVX_Vector* dst, const HVX_Vector* src, int tiles, int by) {
  const HVX_Vector zero = Q6_V_vzero();
  if (by == 1 || by == -1) {  // the usual case
    for (int t = 0; t < tiles; ++t, dst += 16, src += 16) {
      HVX_Vector before = zero;
      BY4(p) {
        const V4 x = load4(src + p);
        const HVX_Vector after = p < 12 ? src[p + 4] : zero;
        V4 r;
        EACH(i) {
          const HVX_Vector u = by > 0 ? (i ? x.v[i - 1] : before) : x.v[i], w = by > 0 ? x.v[i] : (i < 3 ? x.v[i + 1] : after);
          r.v[i] = Q6_Vw_vaslacc_VwVwR(Q6_Vuw_vlsr_VuwR(u, 16), w, 16);
        }
        before = x.v[3];
        store4(dst + p, r);
      }
    }
    return;
  }
  for (int t = 0; t < tiles; ++t, dst += 16, src += 16)
    for (int p = 0; p < 16; ++p) {
      const int a = 2 * p - by, q = a >> 1;  // lane that arrives in lane 2 p
      const HVX_Vector u = q >= 0 && q < 16 ? src[q] : zero, v = q + 1 >= 0 && q + 1 < 16 ? src[q + 1] : zero;
      dst[p] = a & 1 ? Q6_V_vor_VV(Q6_Vuw_vlsr_VuwR(u, 16), Q6_Vw_vasl_VwR(v, 16)) : u;
    }
}
static void fill_halo(const Map* m, int y) {
  const int C = m->cols;
  for (int h = 1; h <= m->halo; ++h) {
    const int q = (h + C - 1) / C;  // segments between the halo column and its pixels
    shift_lanes((HVX_Vector*)cell(m, y, -h), (HVX_Vector*)cell(m, y, q * C - h), m->tiles, q);
    shift_lanes((HVX_Vector*)cell(m, y, C - 1 + h), (HVX_Vector*)cell(m, y, C - 1 + h - q * C), m->tiles, -q);
  }
}
static void finish(const Work* j) {
  asm_sync();
  set(&j->out->ready[j->y]);
}

// Bias and leaky ReLU behind a convolution, in place
static void activate(const Work* j, uint8_t* scratch) {
  const Map* m = j->out;
  wait_for(&m->raw[j->y]);
  HVX_Vector* v = (HVX_Vector*)cell(m, j->y, 0);
  for (int c = 0; c < m->cols; ++c) {
    const int n = valid_lanes(m, c);
    for (int t = 0; t < m->tiles; ++t, v += 16) {
      const HVX_Vector b = j->bias[t];
      TILE_VECTORS(p) v[p] = leaky(biased(v[p], b));
      if (n < 32)
        for (int p = n / 2; p < 16; ++p) v[p] = Q6_V_vand_VV(v[p], lanes(n, p));
    }
  }
  fill_halo(m, j->y);
  finish(j);
}

// A row of a block's input from the planes of the shared buffer (net.h), which the DMA has brought to `in`: [parity][ring / 2 rows][pixels][32]
static void take_input(const Work* j, uint8_t* scratch) {
  const Map *m = j->out, *in = j->in;
  const int y = j->y;
  wait_for(&in->ready[y / 4]);
  if (y >= m->ring) wait_for(&m->used[y - m->ring]);
  const uint32_t step = m->cols / 2 * 64, plane = in->pitch * in->ring;
  const uint8_t* src = in->base + ((y & 1) * 2) * plane + (y / 2) % in->ring * in->pitch;
  HVX_Vector* v = (HVX_Vector*)cell(m, y, 0);
  for (int c = 0; c < m->cols; ++c, v += 16) {
    const uint8_t* s = src + (c & 1) * plane + (c >> 1) * 64;
    const int n = valid_lanes(m, c);
    if (n == 32) {
      take_tile(v, s, step);
      continue;
    }
    for (int p = 0; p < (n + 1) / 2; ++p, s += 2 * step) v[p] = Q6_V_lo_W(Q6_W_vshuff_VVR(*(const HVX_UVector*)(s + step), *(const HVX_UVector*)s, -2));
    for (int p = n / 2; p < 16; ++p) v[p] = Q6_V_vand_VV(v[p], lanes(n, p));
  }
  fill_halo(m, y);
  finish(j);
  if (y % 4 == 3) {  // the other three rows of these planes may still be read
    for (int i = 1; i < 4; ++i) wait_for(&m->ready[y - i]);
    set(&in->used[y / 4]);
  }
}

// Two rows of the level behind last: a tile holds the values of one of them, 16 per pixel, two neighbouring pixels per lane. They go to the
// planes of flow, mask and features in one row buffer of `out`.
static const uint8_t PLANE[8] = {0, 0, 1, 1, 2, 2, 3, 3};  // of every word of a pixel; words 2 and 3: mask and nothing
static const uint8_t BYTES[4] = {8, 4, 8, 8};              // per pixel in the row buffer; in memory the mask has only 2
static void give_level(const Work* j, uint8_t* scratch) {
  const Map *m = j->in, *out = j->out;
  const int y = j->y, w = out->width, region = out->pitch;
  wait_for(&m->raw[y]);
  if (2 * y >= out->ring) wait_for(&out->used[2 * y - out->ring]);
  int32_t offset[32] ALIGNED(128), step[32] ALIGNED(128), along[32] ALIGNED(128), lane[32] ALIGNED(128), pixel[32] ALIGNED(128);
  const int plane_at[4] = {0, 24 * w, 8 * w, 16 * w};
  for (int i = 0; i < 32; ++i) {
    const int word = i & 7, jx = i >> 3 & 1, l = i >> 4, b = BYTES[PLANE[word]];
    lane[i] = 2 * m->cols * b;        // bytes from one lane to the next
    pixel[i] = l * 2 * m->cols + jx;  // of the first column
    offset[i] = plane_at[PLANE[word]] + pixel[i] * b + (word & 1) * 4;
    step[i] = 2 * lane[i], along[i] = 2 * b;
    if (word == 3) pixel[i] = 1 << 20;  // the unused word behind the mask
  }
  const HVX_Vector next = *(HVX_Vector*)step, column = *(HVX_Vector*)along, width = Q6_V_vsplat_R(w), four_cols = Q6_V_vsplat_R(4 * m->cols);
  HVX_Vector first = *(HVX_Vector*)offset, first_x = *(HVX_Vector*)pixel;
  const HVX_Vector* v = (const HVX_Vector*)cell(m, y, 0);
  for (int c = 0; c < m->cols; ++c) {
    for (int t = 0; t < 2; ++t, v += 16) {
      uint8_t* row = cell(out, 2 * y + t, 0);
      HVX_Vector at = first, x = first_x;
      TILE_VECTORS(p) {
        const HVX_Vector u = biased(v[p], j->bias[t]);
        Q6_vscatter_QRMVwV(Q6_Q_vcmp_gt_VwVw(width, x), (uint32_t)row, region - 1, at, Q6_Vh_vdeal_Vh(u));
        at = Q6_Vw_vadd_VwVw(at, next), x = Q6_Vw_vadd_VwVw(x, four_cols);
      }
    }
    first = Q6_Vw_vadd_VwVw(first, column), first_x = Q6_Vw_vadd_VwVw(first_x, Q6_V_vsplat_R(2));
  }
  for (int t = 0; t < 2; ++t) {
    uint8_t* row = cell(out, 2 * y + t, 0);
    asm volatile("vmem(%0 + #0):scatter_release" : : "r"(row) : "memory");
    *(volatile HVX_Vector*)row;
    HVX_UVector* masks = (HVX_UVector*)(row + plane_at[1]);
    for (int i = 0; i < (w + 63) / 64; ++i) masks[i] = Q6_V_lo_W(Q6_W_vdeal_VVR(masks[2 * i + 1], masks[2 * i], -2));
  }
  asm_sync();
  set(&m->used[y]);
  for (int t = 0; t < 2; ++t) set(&out->ready[2 * y + t]);
}

// Luma of a row of the picture; tile c holds columns 28 c - 1 .. 28 c + 30 of every segment of the row as channels
static void take_luma(const Work* j, uint8_t* scratch) {
  const Map *in = j->in, *m = j->out;
  const int y = j->y, w = in->width, n = w / 64;
  wait_for(&in->ready[y]);
  if (y >= m->ring) wait_for(&m->used[y - m->ring]);
  const HVX_Vector* v = (const HVX_Vector*)(in->base + y % in->ring * in->pitch);
  HVX_Vector* line = (HVX_Vector*)scratch;
  line[0] = line[n + 1] = Q6_V_vzero();
  for (int i = 0; i < n; ++i) line[i + 1] = v[i];
  HVX_Vector* o = (HVX_Vector*)cell(m, y, 0);
  for (int c = 0; c < m->cols; ++c, o += 16) take_tile(o, (const uint8_t*)&line[1] + (28 * c - 1) * 2, w / 32 * 2);
  finish(j);
  set(&in->used[y]);
}
// Bias and leaky ReLU; the pairs (x, x + 1) become (x - 1, x)
static void activate_pairs(const Work* j, uint8_t* scratch) {
  const Map *raw = j->in, *m = j->out;
  const int y = j->y, C = raw->cols;
  wait_for(&raw->raw[y]);
  if (y >= m->ring) wait_for(&m->used[y - m->ring]);
  const HVX_Vector b = j->bias[0], *v = (const HVX_Vector*)cell(raw, y, 0);
  HVX_Vector *o = (HVX_Vector*)cell(m, y, 0), *left = (HVX_Vector*)scratch, *now = left + 16;
  // Left of column 0 are the pixels of the last column, one lane further; right of the last one those of column 0
  HVX_Vector* const wrapped = now + 16;
  BY4(p) store4(wrapped + p, activated4(v + 16 * (C - 1) + p, b));
  shift_lanes(left, wrapped, 1, 1);
  for (int c = 0; c < C; ++c, v += 16, o += 16) {
    BY4(p) {
      const V4 x = activated4(v + p, b);
      V4 l = load4(left + p);
      EACH(i) l.v[i] = Q6_V_valign_VVR(x.v[i], l.v[i], 64);
      store4(now + p, x), store4(o + p, l);
    }
    HVX_Vector* const t = left;
    left = now, now = t;
  }
  BY4(p) store4(now + p, activated4(v - 16 * C + p, b));
  shift_lanes(wrapped, now, 1, -1);
  BY4(p) {
    V4 r = load4(wrapped + p), l = load4(left + p);
    EACH(i) l.v[i] = Q6_V_valign_VVR(r.v[i], l.v[i], 64);
    store4(o + p, l);
  }
  finish(j);
  set(&raw->used[y]);
}
// A lane's channels 0-15 and 16-31 are 32 consecutive bytes each of the output rows a and b. From four tiles at a time come whole vectors
static inline __attribute__((always_inline)) void untile(const HVX_Vector* restrict v, int cols, HVX_Vector bias, uint8_t* restrict a, uint8_t* restrict b) {
  for (int c0 = 0; c0 < cols; c0 += 4) {
    const int c = c0 + 4 <= cols ? c0 : cols - 4;
    const HVX_Vector* t = v + 16 * c;
    TILE_VECTORS(p) {
#define ROW(i) Q6_Vh_vdeal_Vh(biased(t[p + 16 * (i)], bias))
      const HVX_VectorPair l = Q6_W_vshuff_VVR(ROW(1), ROW(0), -32), r = Q6_W_vshuff_VVR(ROW(3), ROW(2), -32);
#undef ROW
      const HVX_VectorPair even = Q6_W_vshuff_VVR(Q6_V_lo_W(r), Q6_V_lo_W(l), -64), odd = Q6_W_vshuff_VVR(Q6_V_hi_W(r), Q6_V_hi_W(l), -64);
      const int at = (c + 2 * p * cols) * 32, next = at + cols * 32;
      *(HVX_UVector*)(a + at) = Q6_V_lo_W(even), *(HVX_UVector*)(a + next) = Q6_V_lo_W(odd);
      if (b) *(HVX_UVector*)(b + at) = Q6_V_hi_W(even), *(HVX_UVector*)(b + next) = Q6_V_hi_W(odd);
    }
  }
}
// Rows 2 y and 2 y + 1 of the features or the flow of the frame's pixels
static void give_pixels(const Work* j, uint8_t* scratch) {
  const Map *m = j->in, *out = j->out;
  const int y = j->y;
  wait_for(&m->raw[y]);
  for (int i = 0; i < 2 && 2 * y >= out->ring; ++i) wait_for(&out->used[2 * y + i - out->ring]);
  untile((HVX_Vector*)cell(m, y, 0), m->cols, j->bias[0], cell(out, 2 * y, 0), cell(out, 2 * y + 1, 0));
  asm_sync();
  set(&m->used[y]);
  for (int i = 0; i < 2; ++i) set(&out->ready[2 * y + i]);
}
// The masks of the frame's pixels: a cell has 4 rows of 4
static void give_masks(const Work* j, uint8_t* scratch) {
  const Map *m = j->in, *out = j->out;
  const int y = j->y;
  wait_for(&m->raw[y]);
  for (int i = 0; i < 4 && 4 * y >= out->ring; ++i) wait_for(&out->used[4 * y + i - out->ring]);
  untile((HVX_Vector*)cell(m, y, 0), m->cols, j->bias[0], scratch, 0);
  const HVX_Vector* v = (const HVX_Vector*)scratch;
  HVX_Vector* row[4];
  for (int i = 0; i < 4; ++i) row[i] = (HVX_Vector*)cell(out, 4 * y + i, 0);
  for (int n = out->width / 64; n; --n, v += 4) {  // 16 cells
    const HVX_VectorPair a = Q6_W_vdeal_VVR(v[1], v[0], -8), b = Q6_W_vdeal_VVR(v[3], v[2], -8);
    const HVX_VectorPair even = Q6_W_vdeal_VVR(Q6_V_lo_W(b), Q6_V_lo_W(a), -8), odd = Q6_W_vdeal_VVR(Q6_V_hi_W(b), Q6_V_hi_W(a), -8);
    *row[0]++ = Q6_V_lo_W(even), *row[1]++ = Q6_V_lo_W(odd), *row[2]++ = Q6_V_hi_W(even), *row[3]++ = Q6_V_hi_W(odd);
  }
  asm_sync();
  set(&m->used[y]);
  for (int i = 0; i < 4; ++i) set(&out->ready[4 * y + i]);
}
// The output of entry.0, 16 values per pixel, as the pairs (2 x - 1, 2 x)
static void take_half(const Work* j, uint8_t* scratch) {
  const Map *in = j->in, *m = j->out;
  const int y = j->y, step = (m->cols - 1) * 64;
  wait_for(&in->ready[y]);
  if (y >= m->ring) wait_for(&m->used[y - m->ring]);
  const uint8_t* s = in->base + y % in->ring * in->pitch - 32;
  HVX_Vector* v = (HVX_Vector*)cell(m, y, 0);
  for (int c = 0; c < m->cols; ++c, v += 16, s += 64) {
    take_tile(v, s, step);
  }
  // Beyond the borders are zeros: the first pixel (channels 0-15) of lane 0, and the second one of lane 31 in the last column
  uint32_t left[32] ALIGNED(128), right[32] ALIGNED(128);
  for (int i = 0; i < 32; ++i) left[i] = i < 16 ? 0xffff0000 : 0xffffffff, right[i] = i < 16 ? 0xffffffff : 0xffff;
  v = (HVX_Vector*)cell(m, y, 0);
  v[0] = Q6_V_vand_VV(v[0], *(HVX_Vector*)left);
  v[16 * m->cols - 1] = Q6_V_vand_VV(v[16 * m->cols - 1], *(HVX_Vector*)right);
  finish(j);
  set(&in->used[y]);
}

static void hvx_role(int stage, int me) {
  const Stage* s = &net->stage[stage];
  for (;;) {
    const int i = atomic_fetch_add_explicit(&job.next[stage], 1, memory_order_relaxed);
    if (i >= s->works) return;
    s->work[i].f(&s->work[i], net->scratch + me * SCRATCH);
  }
}

// ------------------------------------------------------------------------------------------------------------------------- DMA
static uint32_t read_word(int word) {
  const volatile uint32_t* w = (const uint32_t*)(net->words + word);
  Q6_dcinva_A((void*)w), asm_sync();
  return *w;
}
static void write_word(int word, uint32_t value) {
  volatile uint32_t* w = (uint32_t*)(net->words + word);
  *w = value;
  Q6_dccleana_A((void*)w), asm_sync();
}
static Dma descriptors[HELPERS][QUEUE];
static void dma_role(int me, const Move* m, int n, int slot, int input, int output) {  // the words that open its gates and that it counts up
  Dma* d = descriptors[me];
  static bool begun[HELPERS];
  int pushed = 0, done = 0;
  static int next[HELPERS];
  const int first = next[me];
  int open = 0;  // highest gate that was passed
  uint64_t idle = ticks();
  while (done < n) {
    if (pushed < n && pushed - done < QUEUE - 1) {
      const Move* x = &m[pushed];
      if (x->gate > open && read_word(input) >= (uint32_t)x->gate) open = x->gate;
      if (x->gate <= open && (!x->need[0] || is_set(x->need[0])) && (!x->need[1] || is_set(x->need[1]))) {
        Dma* e = &d[(first + pushed) % QUEUE];
        dma_set(e, (uint8_t*)x->dst + slot * x->dst_slot, (const uint8_t*)x->src + slot * x->src_slot, x->row, x->rows, x->dst_pitch, x->src_pitch);
        if (begun[me])
          dma_link(&d[(first + pushed + QUEUE - 1) % QUEUE], e);
        else
          dma_start(e), begun[me] = true;
        ++pushed;
      }
    }
    if (done < pushed) {
      volatile Dma* e = &d[(first + done) % QUEUE];
      unsigned r;
      asm volatile("%0 = dmpoll" : "=r"(r) : : "memory");
      if (e->done) {
        asm_sync();
        for (int i = 0; i < 2; ++i)
          if (m[done].set[i]) set(m[done].set[i]);
        if (m[done].tell) write_word(output, m[done].tell);
        ++done, idle = ticks();
        continue;
      }
    }
    relax();
    if (ticks() - idle > 19200000ull * 3) {
      FARF(ERROR, "transfer %d of %d in list %d cannot start", done, n, me);
      abort();
    }
  }
  next[me] = (first + n) % QUEUE;
}

static void role(void* arg, int me, int n) {
  for (int i = job.first; i <= job.last; ++i) {
    const Stage* s = &net->stage[i];
    const int list = me - rt.threads;
    if (list < 0) {
      hvx_role(i, me);
      continue;
    }
    const int words = i ? 0 : job.slot * WORD_STEP;
    dma_role(list, s->move[list], s->moves[list], i ? 0 : job.slot, i ? WORD_INPUT : WORD_LUMA + words, i ? WORD_OUTPUT : WORD_FEATURES + words);
    if (list == OUT) job.until[i] = ticks();
  }
}

// ------------------------------------------------------------------------------------------------------------------ building the lists
static bool full;
#define TAKE(what, count, max) (net->count < (max) ? &net->what[net->count++] : (full = true, &net->what[0]))
static Move* new_move(int list) { return net->moves[list] < MOVES * net->rows ? &net->move[list][net->moves[list]++] : (full = true, &net->move[list][0]); }
static Flag* flags(int n) {
  if (net->flags + n > FLAGS * net->rows) return full = true, net->flag;
  return net->flag + (net->flags += n) - n;
}
static void claim(uint32_t bytes) {  // of the arena at a time
  if (bytes > net->arena_most) net->arena_most = bytes;
  if (bytes > net->arena_size) full = true;
}
// Memory for the maps of a stage, from the start of the arena or from its end
static uint8_t* chip(uint32_t bytes) {
  bytes = (bytes + TILE - 1) / TILE * TILE;
  claim(net->arena_at += bytes);
  return net->from_end ? net->arena + net->arena_size - net->arena_at : net->arena + net->arena_at - bytes;
}
enum { ZEROS = 96 << 10 };  // a row outside of the frame, for the widest map: 6 tiles of channels, 1 column and 3 more on each side
static Map* new_map(int rows, int cols, int tiles, int ring, int halo, int width) {
  Map* m = TAKE(map, maps, MAX_MAPS);
  *m = (Map){0, rows, cols, tiles, ring < rows ? ring : rows, halo, width, (cols + 2 * halo) * tiles * TILE};
  if (m->pitch > ZEROS) full = true;
  m->base = chip(m->ring * m->pitch);
  m->raw = flags(rows), m->ready = flags(rows), m->used = flags(rows);
  return m;
}
// The same memory for the output of another layer
static Map* again(const Map* of) {
  Map* m = TAKE(map, maps, MAX_MAPS);
  *m = *of;
  m->raw = flags(m->rows), m->ready = flags(m->rows), m->used = flags(m->rows);
  return m;
}
static Map* new_rows(int rows, int ring, int pitch, int width) {  // plain rows without tiles
  Map* m = TAKE(map, maps, MAX_MAPS);
  *m = (Map){0, rows, 0, 0, ring < rows ? ring : rows, 0, width, pitch};
  m->ready = flags(rows), m->used = flags(rows);
  return m;
}
// A layer; its filter gets the next place in the ring of weights, behind the last layer that was there
static Conv* new_conv(Map* in, Map* out, Conv shape) {
  Conv* k = TAKE(conv, convs, MAX_CONVS);
  *k = shape, k->in = in, k->out = out;
  int* const ones[] = {&k->istride, &k->icol, &k->dilation, &k->orows, &k->ocols, &k->variants};
  for (int i = 0; i < 6; ++i)
    if (!*ones[i]) *ones[i] = 1;
  const uint32_t bytes = k->bytes = k->nrows * k->ncols * in->tiles * out->tiles * k->variants * TILE;
  k->loaded = flags(1), k->done = flags(1);
  if (net->ring_at + bytes > net->ring_size) net->ring_at = 0;
  if (bytes > net->ring_size) full = true;
  if (bytes > net->largest) net->largest = bytes;
  k->w = net->ring + net->ring_at;
  Move* m = new_move(WEIGHTS);
  *m = (Move){(void*)k->w, net->shared + net->d.weights + net->weight_at, TILE, bytes / TILE, TILE, TILE, 0, 0, 0, 0, {0}, {k->loaded}};
  for (const Conv* e = k - 1; e >= net->conv; --e) {
    if (e->w < k->w + bytes && k->w < e->w + e->bytes) {
      m->need[0] = e->done;
      break;
    }
  }
  net->ring_at += bytes;
  net->weight_at += bytes;
  k->bias = (const HVX_Vector*)(net->shared + net->d.weights + net->weight_at);
  net->weight_at += out->tiles * k->variants * VLEN;
  return k;
}
static void new_task(const Conv* k, int y, int rows, int convs, int used0, int used1) {
  Task* t = TAKE(task, tasks, TASKS * net->rows);
  *t = (Task){k, {0}, y, convs, used0, used1, y == rows - 1};
  Flag* need[8];
  int n = 0;
  for (int c = 0; c < convs && !y; ++c) need[n++] = k[c].loaded;
  // Rows are taken in order: only those behind the last one of the task before are new
  const int reach = k->row0 + (k->nrows - 1) * k->dilation;
  for (int r = y ? k->istride * (y - 1) + reach + 1 : 0; r <= k->istride * y + reach; ++r)
    if (r >= 0 && r < k->in->rows && n < 8) need[n++] = &k->in->ready[r];
  const int out = k->orows * y + k->oy;
  if (out >= k->out->ring) need[n++] = &k->out->used[out - k->out->ring];
  if (n > 6) full = true;
  for (int i = 0; i < n && i < 6; ++i) t->need[i] = need[i];
}
static Work* new_work(void (*f)(const Work*, uint8_t*), Map* in, Map* out, const HVX_Vector* bias, int y) {
  Work* j = TAKE(work, works, WORKS * net->rows);
  *j = (Work){f, in, out, bias, y};
  return j;
}

static int cols32(int w) { return (w + 31) / 32; }
static Stage* begin_stage(int i) {
  Stage* s = &net->stage[i];
  *s = (Stage){&net->task[net->tasks], &net->work[net->works], {0}, net->tasks, net->works, {0}, net->convs};
  for (int j = 0; j < 3; ++j) s->move[j] = &net->move[j][net->moves[j]], s->moves[j] = net->moves[j];
  net->arena_at = 0, net->from_end = false;
  return s;
}
static void end_stage(Stage* s) {
  s->tasks = net->tasks - s->tasks, s->works = net->works - s->works;
  for (int j = 0; j < 3; ++j) s->moves[j] = net->moves[j] - s->moves[j];
}

// A block up to its output at the grid of its input. Layer after layer, on whole maps, as long as these have few rows; with MOVING rows or more all layers
// advance together, each a few rows behind the one before, like in the encoder: less memory, and closer behind the GPU.
enum { MOVING = 48 };
static void build_block(int k) {
  const NetDesc* d = &net->d;
  Stage* s = begin_stage(k + 1);
  const int h = d->H / d->scale[k], w = d->W / d->scale[k], G = h / 4, C = cols32(w / 4), n = d->res[k];
  const int mid = (d->mid[k] + 31) / 32, c = (d->width[k] + 31) / 32;
  const bool moving = G >= MOVING;
  const int32_t* t = d->dilation[k];
  int halo = 1, behind[MAX_RES + 2];  // behind[j]: rows that layer j lags the input: entry.1, the ResConvs, last
  for (int j = 0; j < n; ++j) halo = t[j] > halo ? t[j] : halo;
  enum { SLACK = 3, AHEAD = 2, DELAY = 2 };
  behind[0] = SLACK;
  for (int j = 0; j <= n; ++j) behind[j + 1] = behind[j] + (j < n ? t[j] : 1) + SLACK;

  enum { CAT = 16, MID = 24, RAW = 20, LAG = 12 };
  // Whole maps: the first rows of a block come while the last of the block before still writes its last ones. So the memory of that phase (x[n], raw,
  // level) must not be that of the first phase here (planes, cat, m, x[0]): blocks take theirs from the two ends of the arena in turn. The other map of the
  // ResConvs and the own last phase come later and may be anywhere. A moving block waits until the one before is done, and has everything in use at a time.
  net->from_end = !moving && (k & 1);
  if (!moving && (n & 1)) full = true;
  Map* planes = new_rows(G, 4, w / 2 * 64, w);  // a row: 4 rows of the input, 2 per parity
  planes->base = chip(4 * 8 * planes->pitch);
  planes->ring *= 2;  // rows per parity
  Map *cat = new_map(h, 4 * C, 1, moving ? 20 : CAT, 1, w), *m = new_map(2 * G, 2 * C, mid, moving ? 16 : MID, 1, w / 2);
  const uint32_t first_phase = net->arena_at;
  if (!moving) net->arena_at = 0;
  Map *raw = new_map(2 * G, 2 * C, 2, moving ? 16 : RAW, 0, w / 2), *level = new_rows(h, moving ? 32 : 2 * RAW, (28 * w + VLEN - 1) / VLEN * VLEN, w);
  level->base = chip(level->ring * level->pitch);
  if (net->arena_at < first_phase) net->arena_at = first_phase;
  Map* x[MAX_RES + 1];
  if (moving) {
    for (int j = 0; j <= n; ++j) {
      const int reach = j < n ? t[j] : 1;  // of the layer that reads it
      x[j] = new_map(G, C, c, 2 * reach + SLACK + 5, reach, w / 4);
    }
    net->first_part = net->arena_size;
  } else {
    x[0] = new_map(G, C, c, G, halo, w / 4);
    if (k) claim(net->arena_at + net->first_part);
    net->first_part = net->arena_at;
    x[1] = new_map(G, C, c, G, halo, w / 4);  // two in turn for the ResConvs
    for (int j = 2; j <= n; ++j) x[j] = again(x[j - 2]);
  }

  for (int i = 0; i < G; ++i)
    for (int par = 0; par < 4; ++par) {
      Move* v = new_move(IN);
      const int slot = (2 * i) % planes->ring;
      *v = (Move){planes->base + (par * planes->ring + slot) * planes->pitch,
                  net->shared + d->cat[k].at + par * d->cat_plane[k] + 2 * i * d->cat[k].pitch,
                  planes->pitch,
                  2,
                  planes->pitch,
                  d->cat[k].pitch};
      if (2 * i >= planes->ring) v->need[0] = &planes->used[i - planes->ring / 2];
      if (par == 3) v->set[0] = &planes->ready[i];
      if (moving && k && i < planes->ring / 2) v->need[1] = s[-1].done;
      v->gate = input_word(d, k, 4 * i + 3);
    }

  const Conv shape = {.row0 = -1, .nrows = 3, .col0 = -1, .ncols = 3, .istride = 2, .icol = 2}, *c0 = new_conv(cat, m, shape), *c1 = new_conv(m, x[0], shape),
             *res[MAX_RES], *last[4];
  for (int j = 0; j < n; ++j) res[j] = new_conv(x[j], x[j + 1], (Conv){.row0 = -t[j], .nrows = 3, .col0 = -t[j], .ncols = 3, .dilation = t[j]});
  for (int p = 0; p < 4; ++p)
    last[p] = new_conv(x[n], raw, (Conv){.row0 = (p >> 1) - 1, .nrows = 2, .col0 = (p & 1) - 1, .ncols = 2, .orows = 2, .oy = p >> 1, .ocols = 2, .ox = p & 1});
#define CONV00(y) new_task(c0, y, 2 * G, 1, (y) ? 2 * (y) - 1 : 0, (y) == 2 * G - 1 ? h : 2 * (y) + 1)
#define CONV01(z) new_task(c1, z, G, 1, (z) ? 2 * (z) - 1 : 0, (z) == G - 1 ? 2 * G : 2 * (z) + 1)
  if (moving) {
    for (int i = 0; i < G + behind[n + 1]; ++i) {
      for (int p = 0; p < 2 && i < G; ++p) CONV00(2 * i + p);
      if (i >= behind[0] && i - behind[0] < G) CONV01(i - behind[0]);
      for (int j = 0; j < n; ++j) {
        const int y = i - behind[j + 1], end = y == G - 1;  // the rows up to y - reach are not needed any more
        if (y >= 0 && y < G) new_task(res[j], y, G, 1, y > t[j] ? y - t[j] : 0, end ? G : y - t[j] + 1);
      }
      const int y = i - behind[n + 1];
      for (int p = 0; p < 2 && y >= 0 && y < G; ++p) new_task(last[2 * p], y, G, 2, y ? y - 1 : 0, !p ? 0 : y == G - 1 ? G : y);
    }
    for (int i = -AHEAD; i < G + behind[n + 1] + DELAY; ++i) {
      for (int p = 0; p < 4 && i + AHEAD < G; ++p) new_work(take_input, planes, cat, 0, 4 * (i + AHEAD) + p);
      const int now = i - DELAY;
      for (int p = 0; p < 2 && now >= 0 && now < G; ++p) new_work(activate, m, m, c0->bias, 2 * now + p);
      for (int j = 0; j <= n; ++j) {
        const int y = now - behind[j];
        if (y >= 0 && y < G) new_work(activate, x[j], x[j], j ? res[j - 1]->bias : c1->bias, y);
      }
      const int y = now - behind[n + 1];
      for (int p = 0; p < 2 && y >= 0 && y < G; ++p) new_work(give_level, raw, level, last[2 * p]->bias, 2 * y + p);
    }
  } else {
    int taken = 0;
    for (; taken < cat->ring; ++taken) new_work(take_input, planes, cat, 0, taken);
    for (int y = 0, z = 0; z < G; ++y) {  // the two strided layers together
      if (y < 2 * G) {
        CONV00(y);
        new_work(activate, m, m, c0->bias, y);
        for (; taken < h && taken - cat->ring < 2 * y + 1; ++taken) new_work(take_input, planes, cat, 0, taken);
      }
      if (y >= 2 * z + 1 + LAG || y >= 2 * G) {
        CONV01(z);
        new_work(activate, x[0], x[0], c1->bias, z);
        ++z;
      }
    }
    for (int j = 0; j < n; ++j)
      for (int y = 0; y < G; ++y) new_task(res[j], y, G, 1, 0, 0), new_work(activate, x[j + 1], x[j + 1], res[j]->bias, y);
    for (int y = 0; y < G; ++y)
      for (int p = 0; p < 2; ++p) new_task(last[2 * p], y, G, 2, 0, 0), new_work(give_level, raw, level, last[2 * p]->bias, 2 * y + p);
  }
#undef CONV00
#undef CONV01
  const Plane out[4] = {d->flow[k], d->mask[k], d->g[k][0], d->g[k][1]};
  const int at[4] = {0, 24 * w, 8 * w, 16 * w};
  for (int y = 0; y < h; y += 2)
    for (int i = 0; i < 4; ++i) {
      Move* v = new_move(OUT);
      *v = (Move){net->shared + out[i].at + y * out[i].pitch,
                  level->base + y % level->ring * level->pitch + at[i],
                  (i == 1 ? 2 : 8) * w,
                  2,
                  out[i].pitch,
                  level->pitch,
                  0,
                  0,
                  0,
                  0,
                  {&level->ready[y], &level->ready[y + 1]}};
      if (i == 3) v->set[0] = &level->used[y], v->set[1] = &level->used[y + 1];
      if (i == 3 && y == h - 2) v->tell = k + 1;
    }
  s->done = &level->used[h - 1];
  end_stage(s);
}

// Rows that a DMA transfer each brings from or takes to the shared buffer. slot: what the address in it moves by for the frame in the next slot
static void rows_in(Map* m, Plane from, uint32_t bytes, uint32_t slot) {
  for (int y = 0; y < m->rows; ++y) {
    Move* v = new_move(IN);
    *v = (Move){m->base + y % m->ring * m->pitch,
                net->shared + from.at + y * from.pitch,
                bytes,
                1,
                m->pitch,
                from.pitch,
                0,
                slot,
                0,
                0,
                {y >= m->ring ? &m->used[y - m->ring] : 0},
                {&m->ready[y]}};
  }
}
static Move* rows_out(Map* m, int y, Plane to, uint32_t bytes, uint32_t slot) {
  Move* v = new_move(OUT);
  *v = (Move){net->shared + to.at + y * to.pitch, m->base + y % m->ring * m->pitch, bytes, 1, to.pitch, m->pitch, slot, 0, 0, 0, {&m->ready[y]}, {&m->used[y]}};
  return v;
}

// Encoder: four layers of 16 channels at half resolution, in pairs of pixels (../filters.h). All layers advance together, each LAG rows
// behind the one before, so a map needs the memory of a few rows. The HVX threads take their work in the order of the list and would sit in front of a
// row that the HMX unit has not written yet: so its input is listed AHEAD rows early and what follows a layer DELAY rows late.
static void build_encoder(void) {
  const NetDesc* d = &net->d;
  Stage* s = begin_stage(0);
  enum { RING = 16, LAG = 7, AHEAD = 5, DELAY = 3 };
  const int H = d->H, W = d->W, G = H / 2, C = W / 128;
  if (C < 4 || W * 2 + 2 * VLEN > SCRATCH) full = true;
  Map* luma = new_rows(H, RING, W * 2, W);
  luma->base = chip(luma->ring * luma->pitch);
  Map *in[4], *raw[4], *out = new_rows(H, 2 * RING, W * 8, W);
  Conv* k[4];
  for (int i = 0; i < 4; ++i) {
    in[i] = i ? new_map(G, C + 1, 1, RING, 0, 32 * C) : new_map(H, (C + 6) / 7, 1, 2 * RING, 0, 32 * C);
    raw[i] = new_map(G, C, 1, RING, 0, 32 * C);
    k[i] = new_conv(in[i], raw[i], i ? (Conv){.row0 = -1, .nrows = 3, .ncols = 2} : (Conv){.row0 = -1, .nrows = 3, .ncols = 1, .istride = 2, .variants = 7});
  }
  out->base = chip(out->ring * out->pitch);
  Move* first = &net->move[IN][net->moves[IN]];
  rows_in(luma, d->luma, W * 2, d->luma_slot);
  for (int y = 0; y < H; ++y) first[y].gate = 1;
  for (int t = 0; t < G + 3 * LAG; ++t)
    for (int i = 0; i < 4; ++i) {
      const int y = t - i * LAG;
      if (y < 0 || y >= G) continue;
      if (i)
        new_task(k[i], y, G, 1, y ? y - 1 : 0, y == G - 1 ? G : y);
      else
        new_task(k[0], y, G, 1, y ? 2 * y - 1 : 0, y == G - 1 ? H : 2 * y + 1);
    }
  for (int t = -AHEAD; t < G + 3 * LAG + DELAY; ++t) {
    for (int i = 0; i < 2 && t + AHEAD < G; ++i) new_work(take_luma, luma, in[0], 0, 2 * (t + AHEAD) + i);
    for (int i = 0; i < 4; ++i) {
      const int y = t - DELAY - i * LAG;
      if (y < 0 || y >= G) continue;
      if (i < 3)
        new_work(activate_pairs, raw[i], in[i + 1], k[i]->bias, y);
      else
        new_work(give_pixels, raw[3], out, k[3]->bias, y);
    }
  }
  for (int y = 0; y < H; ++y) rows_out(out, y, d->features, W * 8, d->features_slot)->tell = y == H - 1;
  end_stage(s);
}

// The full-resolution block behind entry.0: entry.1, the ResConvs and last, advancing together like the encoder
static void build_full_resolution(int k) {
  const NetDesc* d = &net->d;
  Stage* s = begin_stage(k + 1);
  enum { RING = 9, LAG = 5, TAKE_RING = 18, AHEAD = 4, DELAY = 2 };
  const int H = d->H, W = d->W, G = H / 4, C = W / 128, n = d->res[k];
  if (d->width[k] > 32 || d->mid[k] > 16 || C < 4 || W * 8 > SCRATCH) full = true;
  Map *half = new_rows(H / 2, TAKE_RING, W / 2 * 32, W / 2), *in = new_map(H / 2, C + 1, 1, TAKE_RING, 0, 32 * C + 1);
  half->base = chip(half->ring * half->pitch);
  Map* x[MAX_RES + 1];
  for (int j = 0; j <= n; ++j) x[j] = new_map(G, C, 1, RING, 1, 32 * C);
  Map *flow = new_map(2 * G, C, 1, 2 * RING, 0, 32 * C), *mask = new_map(G, C, 1, RING, 0, 32 * C);
  Map *flow_out = new_rows(H, 4 * RING, W * 8, W), *mask_out = new_rows(H, 4 * RING, W * 2, W);
  flow_out->base = chip(flow_out->ring * flow_out->pitch), mask_out->base = chip(mask_out->ring * mask_out->pitch);
  Conv* layer[MAX_RES + 4];
  layer[0] = new_conv(in, x[0], (Conv){.row0 = -1, .nrows = 3, .ncols = 2, .istride = 2});
  for (int j = 0; j < n; ++j) {
    if (d->dilation[k][j] != 1) full = true;
    layer[j + 1] = new_conv(x[j], x[j + 1], (Conv){.row0 = -1, .nrows = 3, .col0 = -1, .ncols = 3});
  }
  for (int p = 0; p < 2; ++p) layer[n + 1 + p] = new_conv(x[n], flow, (Conv){.row0 = p - 1, .nrows = 2, .col0 = -1, .ncols = 3, .orows = 2, .oy = p});
  layer[n + 3] = new_conv(x[n], mask, (Conv){.row0 = -1, .nrows = 3, .col0 = -1, .ncols = 3});
  Move* first = &net->move[IN][net->moves[IN]];
  rows_in(half, d->half, half->pitch, 0);
  for (int y = 0; y < H / 2; ++y) {
    first[y].gate = input_word(d, k, y);
    if (y < half->ring) first[y].need[1] = s[-1].done;  // this stage uses the whole arena
  }
  for (int t = 0; t < G + (n + 1) * LAG; ++t)
    for (int j = 0; j <= n + 1; ++j) {
      const int y = t - j * LAG, used0 = y ? y - 1 : 0, used1 = y == G - 1 ? G : y;
      if (y < 0 || y >= G) continue;
      if (j == 0)
        new_task(layer[0], y, G, 1, y ? 2 * y - 1 : 0, y == G - 1 ? 2 * G : 2 * y + 1);
      else if (j <= n)
        new_task(layer[j], y, G, 1, used0, used1);
      else {
        for (int p = 0; p < 2; ++p) new_task(layer[n + 1 + p], y, G, 1, 0, 0);
        new_task(layer[n + 3], y, G, 1, used0, used1);
      }
    }
  for (int t = -AHEAD; t < G + (n + 1) * LAG + DELAY; ++t) {
    for (int i = 0; i < 2 && t + AHEAD < G; ++i) new_work(take_half, half, in, 0, 2 * (t + AHEAD) + i);
    for (int j = 0; j <= n + 1; ++j) {
      const int y = t - DELAY - j * LAG;
      if (y < 0 || y >= G) continue;
      if (j <= n)
        new_work(activate, x[j], x[j], layer[j]->bias, y);
      else {
        for (int p = 0; p < 2; ++p) new_work(give_pixels, flow, flow_out, layer[n + 1 + p]->bias, 2 * y + p);
        new_work(give_masks, mask, mask_out, layer[n + 3]->bias, y);
      }
    }
  }
  for (int y = 0; y < H; y += 4) {
    for (int i = 0; i < 4; ++i) rows_out(flow_out, y + i, d->flow[k], W * 8, 0);
    for (int i = 0; i < 4; ++i) rows_out(mask_out, y + i, d->mask[k], W * 2, 0)->tell = y + i == H - 1 ? k + 1 : 0;
  }
  end_stage(s);
}

static void constants(void) {
  memset(net->zero, 0, ZEROS + TILE);
  for (int i = 0; i < 32; ++i) ((uint32_t*)net->scale)[i] = 0x3c00;  // scale 1, bias 0 per output channel
}
static Net* release(Net* n) {
  if (!n) return NULL;
  free((void*)n->flag), free(n->task), free(n->work);
  for (int i = 0; i < 3; ++i) free(n->move[i]);
  free(n);
  return NULL;
}
static void make_lists(uint32_t ring_size, uint32_t arena_size) {
  const NetDesc* d = &net->d;
  net->convs = net->maps = net->flags = net->tasks = net->works = 0;
  for (int i = 0; i < 3; ++i) net->moves[i] = 0;
  net->ring_at = net->weight_at = net->arena_most = net->first_part = net->largest = 0;
  net->ring_size = ring_size, net->arena = net->ring + ring_size, net->arena_size = arena_size;
  full = false;
  build_encoder();
  for (int k = 0; k < d->blocks; ++k) d->scale[k] > 1 ? build_block(k) : build_full_resolution(k);
}
// Makes the lists of a network; NULL: it does not fit
static Net* build(uint8_t* shared, const NetDesc* d) {
  enum { LEAST = 256 };  // rows: what a small picture needs beside that per row
  if (!(net = calloc(1, sizeof(Net)))) return NULL;
  net->rows = d->H + LEAST;
  net->flag = calloc(FLAGS * net->rows, sizeof(Flag)), net->task = calloc(TASKS * net->rows, sizeof(Task)), net->work = calloc(WORKS * net->rows, sizeof(Work));
  bool there = net->flag && net->task && net->work;
  for (int i = 0; i < 3; ++i) there &= (net->move[i] = calloc(MOVES * net->rows, sizeof(Move))) != NULL;
  if (!there) return release(net);
  net->shared = shared, net->words = (uint8_t*)d, net->d = *d;
  // Zero rows above and below every map, one place that is never written
  net->zero = rt.vtcm;
  net->scale = net->zero + ZEROS;
  net->scratch = net->scale + TILE;
  net->ring = net->scratch + MAX_HVX * SCRATCH;
  constants();
  // The first time only tells how much the maps need. The filters get the rest: the more of them are there, the less the HMX unit waits for them
  const uint32_t room = rt.vtcm_size - (net->ring - rt.vtcm) - TILE;  // a vector is read whole, also where only its first half is in the last map
  make_lists(room, room);
  const uint32_t maps = net->arena_most;
  if (maps + net->largest > room) full = true;
  if (!full) make_lists(room - maps, maps);
  if (full) {
    FARF(ERROR, "too large: %d tasks %d works %d %d moves %d flags, maps %u and a filter of %u in %u", net->tasks, net->works, net->moves[IN], net->moves[OUT],
         net->flags, maps, net->largest, room);
    return release(net);
  }
  asm_sync();
  return net;
}
bool net_fits(const NetDesc* d) {
  Net* n = build(NULL, d);
  release(n);
  return n != NULL;
}
int net_load(uint8_t* shared, const NetDesc* d) {
  int index = 0;
  while (index < MAX_NETS && all[index]) ++index;
  if (index == MAX_NETS || !(all[index] = build(shared, d))) return -1;
  if (net->weight_at == d->weight_bytes) return index;
  FARF(ERROR, "weights: %u bytes, expected %u", d->weight_bytes, net->weight_at);
  all[index] = release(net);
  return -1;
}
void net_free(void) {
  for (int i = 0; i < MAX_NETS; ++i) all[i] = release(all[i]);
}
int net_run(int index, int first, int last, int slot, double* us) {
  if (index < 0 || index >= MAX_NETS || !(net = all[index]) || first < 0 || first > last || last > net->d.blocks || slot < 0 || slot >= SLOTS)
    return AEE_EBADPARM;
  if (!++net->gen) memset((void*)net->flag, 0, FLAGS * net->rows * sizeof(Flag)), net->gen = 1;
  gen = net->gen;
  job.first = first, job.last = last, job.slot = slot;
  for (int i = first; i <= last; ++i) atomic_store(&job.next[i], 0);
  for (int i = 0; i < net->stage[first].conv; ++i) set(net->conv[i].done);  // the layers before the first stage are not in the ring of weights
  if (first > 1) set(net->stage[first - 1].done);
  if (!rt_hmx_lock()) return AEE_EFAILED;
  job.start = ticks();
  rt_start_job(role, 0, rt.threads + HELPERS);
  hmx_wake();
  for (int i = first; i <= last; ++i) run_tasks(i);
  rt_wait();
  rt_hmx_unlock();
  for (int i = first; i <= last; ++i, us += 3) us[0] = US(job.from[i] - job.start), us[1] = US(job.until[i] - job.start), us[2] = job.waited[i] / 2035.0;
  return 0;
}
