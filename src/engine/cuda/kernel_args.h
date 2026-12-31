// Arguments of the kernels that are written for CUDA (conv.cu, encoder.cu), shared with the host. Addresses are 64 bits wide.
#pragma once
#include <cstdint>

constexpr int kTile = 16;                  // pixels that a wave computes together
constexpr int kEncoderTile[2] = {12, 22};  // rows and columns of the half-resolution grid that a group of the encoder computes
constexpr int kEncoderWaves = 8;

// Filters: [8 output channels][part][output channel][4 steps][8 input channels] fp16; a step is one tap and 8 input channels (tensor_filter in
// ../vulkan/weights.h). A map has all channels of a pixel side by side, `channels` fp16 values, and zeros around the pixels. The input of a stride-2
// convolution is split into four such maps by the parity of row and column (../shaders/args.h)
struct CudaConvArgs {
  uint64_t x, filter, bias, out;
  int h, w;                // grid of the output
  float per_row;           // 1 / w
  int pitch, base, plane;  // of the input map in pixels: from row to row, before the first one, from parity to parity
  int channels, groups;    // of the input, and in 8s
  int steps, rounds;       // of a tile of the output; and how often a wave loads, 4 steps each
  int dilation;
  int obase, opitch, oplane, ochannels;  // of the output map; oplane 0: it is not split
  int flow, features[2], mask;           // what a `last` writes: first value of each in `out`
  int level_pitch, mask_pitch;           // and values per row
};

// Input and first convolution of a block, for a picture with three colours (warped.slang in ../shaders)
struct CudaHeadArgs {
  uint64_t luma[2], features[2], mask, previous[2], flow[4];  // textures
  CudaConvArgs conv;                                          // without x
  float scales[4];                                            // of the flows, `flows` of them; the last one is that of mask and features too
  int flows, stride;                                          // of the features: 2 if they have half the width and height
  int s;                                                      // scale of the block; 1: full resolution
  float tstep;
};

struct CudaEncoderArgs {
  uint64_t luma;    // texture
  uint64_t filter;  // of cnn1, cnn2, cnn3, each with 10 taps (the last one zero) and 16 input and output channels
  uint64_t out;
  int h, w;    // half-resolution grid
  int pitch;   // fp16 values per row of the features
  int stride;  // of the features: 2 if they stay on the half-resolution grid
  float bias[4][16];
  float cnn0[9][16];  // [tap][output channel]
};
struct CudaRgbEncoderArgs : CudaEncoderArgs {  // its picture has three colours; cnn0 is that of red
  float green[9][16], blue[9][16];
};
