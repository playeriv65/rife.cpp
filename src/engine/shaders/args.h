// Arguments of the kernels in this directory, shared by Slang and the host program. Vulkan gets them as push constants, WebGPU as
// a uniform buffer: arrays are made of 16-byte vectors and those come first, so that both layouts are the same.
//
//   frame     what is shown, any size: three planes, images with one component of 8 or 16 bits
//   luma      R16F image [H, W]: the network's picture, the frame's luma reduced to any size, zero in the padding (H, W multiples of 128)
//   features  RGBA16F image [H, W]: the Encoder's output
//   level     three RGBA16F images [H / s, W / s] a block hands on: flow 0-3 in units of the block's pixels; features 0-3 and 4-7. And one R16F: mask
//   plane map RGBA32UI image: a texel holds 8 channels as fp16 pairs; groups of 8 channels side by side, each [h + 2, w + 2] with a zero border (plain
//             arithmetic kernels)
//   conv map  buffer of fp16: channels in chunks of 16, `ps` values from pixel to pixel and `cs` from chunk to chunk. Either the chunks of a pixel follow
//             each other (ps = channels, cs = 16; a lane that holds a whole output pixel writes it in one piece), or every chunk is a map of its own (ps = 16; the
//             16 x 16 values of a matrix step are consecutive; the second chunk of a 24-channel map has 8, and what a step reads behind them meets zero
//             weights). `margin` zero rows above and below and `margin` zero columns between two rows, so that a tap of
//             consecutive pixels is one matrix load with a constant stride (matrix kernels). The input of a stride-2 convolution is split into four such
//             maps by the parity of row and column: its taps are consecutive pixels of one of them. A map whose zero columns would cost a tile
//             of pixels has none, but three copies: the last columns are zero in the first one (read by taps to the left), the first columns in
//             the third (taps to the right).
#ifdef __cplusplus
#pragma once
template <class T, int N>
struct alignas(sizeof(T) * N) Vec {
  T v[N];
  T& operator[](int i) { return v[i]; }
};
typedef Vec<int, 4> int4;
typedef Vec<int, 2> int2;
typedef Vec<float, 4> float4;
typedef Vec<float, 2> float2;
#endif

struct ReduceArgs {
  float2 step, size;       // frame pixels per picture pixel, and in the frame: x, y
  float2 range;            // luma = sample * x + y
  int h, w, pitch;         // of the picture without padding; fp16 values per row
  int pairs;               // filtered samples along an axis
};
struct InputArgs {
  float4 sj;               // scales of the previous blocks
  int s;                   // scale of the block
  int h, w;                // its grid
  int pitch, plane, base;  // conv map per parity: pixels per row, per parity, before the first one
  int ps, cs, ps1;
  float tstep;
};
struct ConvArgs {
  int4 off[4];             // offsets of the taps in pixels; lastconv: [parity][2 x 2 taps]
  int4 level_at;           // lastconv into a buffer: first fp16 value of the flow, both feature maps and the mask
  int2 level_pitch;        // values per row of the first three, of the mask
  int h, w;                // grid of the output
  int pitch;               // pixels per row of the input map
  float inv_pitch;
  int base;                // first pixel of the input map behind its margin
  int ps, cs, cout;        // of the input map; channels of the output
  int ps1;                 // values per pixel of the second chunk: 16 or 8
  int taps, chunks;        // matrix steps per output tile: taps x 16 input channels
  int parts, mtiles, ntiles;  // waves that share these steps; tiles of M pixels and of N output channels
  int obase, opitch, oplane;  // the same for the output map; oplane: pixels per parity or per copy
  int ops, ocs;
  int ocopies;             // columns that are zero in a copy: the dilation of the layer that reads the map
};
struct EncoderArgs {
  int h, w;                // half-resolution grid
  int pitch;               // fp16 values per row of the features
};
struct OutputArgs {
  float4 sj;               // scales of the blocks 0-3
  float2 to_net;           // network pixels per pixel of this plane: x, y
  float2 shift;            // where the first pixel of a chroma plane sits, in network pixels
  float2 from_net;         // pixels of this plane per network pixel
  float2 inv;              // 1 / size of the plane
  int h, w, y0;            // plane; first row of this launch
  int pitch, at;           // of the plane in the output buffer: 32-bit words per row, first word
  float gain, codes;       // sample * gain is 1 for the largest code, which is `codes`: 255, 1023, ...
};
struct PlaneArgs {
  int h, w, y0;            // grid of the output; first row of this launch
  int ipitch, opitch, ogroup;  // columns per channel group of both plane maps, first channel group written
};
struct HeadArgs {
  float4 sj;
  int h, w, opitch;        // half-resolution grid
  float tstep;
  int plane, base;         // a conv map per parity instead of a plane map: pixels per parity, before the first one
  int y0;                  // first row of this launch, a multiple of 15
};
struct LastArgs {
  int h, w;                // cells
  int top, y0;             // row of cells at the top of the on-chip maps; first row of this launch from there
  int ipitch;              // columns per channel group of the input
  int parity;
};
struct MarginArgs {
  int h, w, pitch, base, plane, planes, channels;  // a conv map; planes: 4 when it is split by parity
};
