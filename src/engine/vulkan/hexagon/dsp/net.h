// The network on the DSP. The host fills a NetDesc in memory that both share (../network.cpp).
#pragma once
#include <stdbool.h>
#include <stdint.h>

enum { MAX_BLOCKS = 5, MAX_RES = 8, SLOTS = 3, MAX_NETS = 6 };
typedef struct {
  uint32_t at, pitch;  // byte offset in the shared buffer, bytes per row
} Plane;
typedef struct NetDesc {
  int32_t H, W;  // the network's picture with its padding
  int32_t blocks;
  int32_t scale[MAX_BLOCKS], mid[MAX_BLOCKS], width[MAX_BLOCKS], res[MAX_BLOCKS], dilation[MAX_BLOCKS][MAX_RES];
  Plane luma, features;               // of the frame in slot 0: 1 fp16 per pixel, and 4 for every second one of both directions
  uint32_t luma_slot, features_slot;  // bytes from a slot to the next one
  uint32_t weights, weight_bytes;     // ../filters.h
  // Input of a block: [parity of row and column: 4][h / 2][w / 2][32] fp16, pitch of a row, cat_plane bytes per parity. The full-resolution block starts behind
  // entry.0, its input `half` is [H / 2][W / 2][16] fp16
  Plane cat[MAX_BLOCKS], half;
  uint32_t cat_plane[MAX_BLOCKS];
  // Output: flow (4 fp16 per pixel of the block's grid), mask (1), features (2 planes of 4). The full-resolution block has no features, and the rest on a
  // quarter of its grid
  Plane flow[MAX_BLOCKS], mask[MAX_BLOCKS], g[MAX_BLOCKS][2];
} NetDesc;

// Words of the shared buffer behind NetDesc by which GPU and DSP wait for each other; each has a cache line of its own. The host clears them before the GPU
// starts: WORD_LUMA + slot and WORD_FEATURES + slot of a new frame, WORD_INPUT and WORD_OUTPUT.
enum {
  WORD_STEP = 256,
  WORDS = 1024,
  WORD_INPUT = WORDS,
  WORD_OUTPUT = WORDS + WORD_STEP,
  WORD_LUMA = WORDS + 2 * WORD_STEP,
  WORD_FEATURES = WORDS + (2 + SLOTS) * WORD_STEP,
  SHARED_START = 4096
};
// WORD_LUMA, from the GPU, and WORD_FEATURES, from the DSP: 1 when they are there.
// WORD_OUTPUT, from the DSP: k + 1 when the output of block k is there.
// WORD_INPUT, from the GPU: k + 1 when the input of the coarse block k is there. That of a full-resolution block comes in strips of HEAD_ROWS rows, a multiple
// of the 15 of a group of head.slang, and each counts one more, so that the DSP can work behind the GPU
enum { HEAD_ROWS = 45 };
static inline int input_word(const NetDesc* d, int k, int row) { return k + 1 + (d->scale[k] == 1 ? row / HEAD_ROWS : 0); }

#ifdef __hexagon__
bool net_fits(const NetDesc* d);                  // whether the picture (all fields up to `luma`) has room in the on-chip memory
int net_load(uint8_t* shared, const NetDesc* d);  // its number, -1: it does not fit
void net_free(void);                              // all of them
// Stages first .. last: 0 is the encoder of the frame in `slot`, k + 1 block k. us, for every stage: when its first row went to the HMX unit, when its output
// was in memory (0 is the call), and how long the HMX thread waited.
int net_run(int index, int first, int last, int slot, double* us);
#endif
