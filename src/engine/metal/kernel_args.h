// Arguments of the kernels that are written for Metal (conv.metal, encoder.metal), shared with the host. Members of 4 bytes only: both compilers lay them out
// alike.
#pragma once

// Filters: [8 output channels][step][8 input channels][output channel] fp16; a step is one tap and 8 input channels. A map has all channels of a pixel side by
// side, `channels` fp16 values, and zeros around the pixels. The input of a stride-2 convolution is split into four such maps by the parity of row and column
// (../shaders/args.h)
struct MetalConvArgs {
  int off[16];                           // from the pixel of the output to those that the taps read; a `last` has four taps for each parity
  int h, w;                              // grid of the output
  float per_row;                         // 1 / w
  int pitch, base;                       // of the input map in pixels: from row to row, before the first one
  int channels, groups;                  // of the input, and in 8s
  int steps;                             // of a tile of the output: taps x groups
  int obase, opitch, oplane, ochannels;  // of the output map; oplane, pixels from parity to parity, is 0 if it is not split
  int flow, features[2], mask;           // what a `last` writes: first value of each
  int level_pitch, mask_pitch;           // and values per row
};

// Rows and columns of the half-resolution grid that a group of the encoder computes: its maps fit in 32 KB
enum { ENCODER_ROWS = 12, ENCODER_COLUMNS = 22 };

struct MetalEncoderArgs {
  int h, w;    // half-resolution grid
  int pitch;   // fp16 values per row of the features
  int stride;  // of the features: 2 if they stay on the half-resolution grid
  float bias[4][16];
  float cnn0[9 * 4 * 4 * 4];  // [tap][4 output channels][output channel] of the luma; [tap][4 output channels][colour, the fourth one zero][output channel]
};
