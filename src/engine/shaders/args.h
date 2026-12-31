// Arguments of the kernels in this directory, shared by Slang and the host program. Vulkan gets them as push constants, WebGPU as
// a uniform buffer: arrays are made of 16-byte vectors and those come first, so that both layouts are the same.
//
//   frame     what is shown, any size: three planes, images with one component of 8 or 16 bits
//   levels    R16F images: the frame's luma, or for RGB made of it, reduced to 1 / 2 and 1 / 4 of its size, for the correction of the flow
//   coefficients  R16F, RG16F and RGBA16F images of the frame's planes, those of the same size together: what a cubic B-spline has to be put on to pass
//             through the pixels, less 0.5
//   luma      R16F image [H, W]: the network's picture, the frame's luma resized to H, W, multiples of 128. INPUT_RGB: RGBA16F, its colours, see reduce.slang
//   features  RGBA16F image [H, W], or [H / 2, W / 2] with FEATURE_STRIDE 2: the Encoder's output
//   means     of a network whose file says `rife.area_inputs`: R16F and RGBA16F images [H / s, W / s] per block above full resolution, luma and features in the
//             mean over a pixel of its grid (average.slang)
//   level     three RGBA16F images [H / s, W / s] a block hands on: flow 0-3 in units of the block's pixels; features 0-3 and 4-7. And one R16F: mask. Of the
//             full-resolution block only flow and mask, [H, W] or, if they come on the grid of its layers, [H / 4, W / 4]
//   before    with `rife.area_inputs`: RGBA16F image [H / s, W / s], the flow that a block has read, in units of its pixels. With the block's own it is the whole flow
//   plane map RGBA32UI image: a texel holds 8 channels as fp16 pairs; groups of 8 channels side by side, each [h + 2, w + 2] with a zero border
//             (planes.slang, on Adreno)
//   conv map  buffer of fp16: channels in chunks of 16, `ps` values from pixel to pixel and `cs` from chunk to chunk. Either the chunks of a pixel follow
//             each other (ps = channels, cs = 16; a lane that holds a whole output pixel writes it in one piece), or every chunk is a map of its own (ps = 16; the
//             16 x 16 values of a matrix step are consecutive; the second chunk of a 24-channel map has 8, and what a step reads behind them meets zero
//             weights). `margin` zero rows above and below and `margin` zero columns between two rows, so that a tap of
//             consecutive pixels is one matrix load with a constant stride (matrix kernels). The input of a stride-2 convolution is split into four such
//             maps by the parity of row and column: its taps are consecutive pixels of one of them. A map whose zero columns would cost a tile
//             of pixels has none, but three copies: the last columns are zero in the first one (read by taps to the left), the first columns in
//             the third (taps to the right). Plain arithmetic (plain.slang) has chunks of 8 channels, every one a map of its own; `next`: values from the first
//             8 of a pixel to the next 8.
//
// A network in 8 bit (input8.slang, conv8.slang) keeps luma as R8, features and those of the level as RGBA8 with signs, whose value 1 is the code 127. A conv map
// holds codes: with 8 bits in blocks 2 and 3 behind `entry.1`, in fp16 elsewhere. What a block reads is in two maps: 16 features, and in fp16 luma, time,
// mask and flow.
#ifdef __cplusplus
#pragma once
template <class T, int N>
struct alignas(sizeof(T) * N) Vec {
  T v[N];
  T& operator[](int i) { return v[i]; }
  const T& operator[](int i) const { return v[i]; }
};
typedef Vec<int, 4> int4;
typedef Vec<int, 2> int2;
typedef Vec<float, 4> float4;
typedef Vec<float, 2> float2;
typedef uint64_t Address;  // of a buffer
#elif defined(POINTERS)
typedef Ptr<uint4, Access.Read> Address;
#else
typedef uint2 Address;  // the type of a pointer alone makes a kernel ask for the feature
#endif

// Numbers that the host and the kernels share. What a group computes:
static const int SMALL_H = 6, SMALL_W = 14;                 // encoder.slang: two maps in 16 KB
static const int ENCODER_H = 12, ENCODER_W = 22;             // encoder.slang: pixels of the half-resolution grid; fits in 32 KB with both maps
static const int COEFFICIENTS_H = 32, COEFFICIENTS_W = 56;   // coefficients.slang: pixels
static const int CORRECT_H = 28, CORRECT_W = 60;             // correct.slang: pixels of its resolution
static const int CORRECT_SHARED = 14016;                     //   bytes that the lanes of a group share, where they lie in a buffer
static const int MOTIONS_H = 36, MOTIONS_W = 64;             // motion.slang, all groups together: places of the frame
static const int BILINEAR = 0;                               // FILTER of sampling.slang
static const int CATMULL_ROM = 1;                            //   from nine bilinear samples
static const int CATMULL_ROM_SAMPLER = 2;                    //   the sampler's own (Adreno)
static const int BSPLINE = 3;                                //   from four bilinear samples of the coefficients (coefficients.slang)
static const int FILTER_TEXELS = 256;                        // plain.slang with TEXELS: a row of the filter's image
static const int MOST_TILES = 8;                             // conv.slang with ROWS: tiles of output channels per wave
static const int MOST_ROWS = 4;                              // conv_shared.slang: rows of 16 pixels per wave

// Where the filter of encoder.slang with ROWS has the value of a tap, an input and an output channel, 16 each. Two taps are two matrix steps; every lane loads 8
// inputs of one tap at once and puts four into its registers of each step, so the steps do not see the inputs in their order. The filter has 16 bytes per step and
// lane, in the order of its registers (`place` in matrix.slang)
inline int lane_order(int tap, int input, int output) {
  const int row = ((tap & 1) * 16 + input) / 8 * 2 + (input & 1), lane = row * 4 + ((output & 7) >> 1);
  return (((tap & ~1) | (input >> 2 & 1)) * 32 + lane) * 8 + (output & 1) + (input & 2) + (output >> 3) * 4;
}

struct ReduceArgs {
  float2 step, size;       // frame pixels per picture pixel, and in the frame: x, y
  float2 reach;            // half the width of the filter, in frame pixels
  float2 range;            // luma = sample * x + y
  int h, w, pitch;         // of the picture; fp16 values per row
  int pairs;               // filtered samples along an axis
};
struct ReduceRgbArgs {
  float4 red, green, blue;  // each = what these make of the samples of the three planes and 1
  float2 step, size;       // as above
  float2 reach;
  float2 per_colour, shift;  // samples of planes 1 and 2 per frame pixel, and where they sit relative to the middle of their pixels
  int h, w, pitch;
  int pairs;
};
struct AverageArgs {
  int4 pitch;              // texels per row of the means, the finest first
  int h, w, side;          // the finest grid; pixels of the source along a side of one of its pixels
};
struct PyramidArgs {
  int4 pitch;              // fp16 values per row of the luma at 1 / 1, 1 / 2, 1 / 4
  int h, w;                // of the frame
  float gain;              // sample * gain is 1 for the largest code
};
struct CoefficientArgs {
  int h, w;                // of the planes
  int pitch;               // pieces of memory per row
  float gain;
};
struct InputArgs {
  float4 sj;               // scales of the previous blocks; with AREA the first is that of the block before
  int s;                   // scale of the block
  int h, w;                // its grid
  int pitch, plane, base;  // conv map per parity: pixels per row, per parity, before the first one
  int ps, cs, ps1, next;
  float tstep;
  int before_pitch;        // AREA: texels per row
};
struct ConvArgs {
  int4 off[1];             // offsets in pixels to the left, right, top and bottom
  int4 level_at;           // lastconv: first fp16 value of the flow, both feature maps and the mask
  int2 level_pitch;        // values per row of the first three, of the mask
  int h, w;                // grid of the output
  int pitch, base;         // pixels per row of the input map, first pixel behind its margin
  int cs, cout;            // stride between chunks of the input map, channels of the output
  int taps, chunks;
  int obase, opitch, oplane, ocs;  // output map: first pixel, row, parity and chunk strides
  Address x_at, f_at;      // input map and filter of plain.slang and conv_shared.slang
};
// The matrix kernels index all taps directly. Their output is either a map or a level.
// With M = 64 the chunks of a pixel are consecutive and the level goes to images.
struct MatrixMap {
  int obase, opitch, oplane, ocopies;
  int stride;              // M = 64: values per pixel; else values per chunk
  int cs;                  // input values per chunk
  int parts, cout;         // M = 64: waves per tile, channels of the output
};
struct MatrixLevel {
  int4 level_at;
  int2 level_pitch;
  int feature_pitch, cs;
};
struct MatrixArgs {
  int4 off[4];             // offsets in pixels; lastconv: [parity][2 x 2 taps]
  int h, w, pitch;
  float inv_pitch;
  int base, taps, mtiles, ps1;
#ifdef __cplusplus
  union {
    MatrixMap map;
    MatrixLevel level;
  };
#elif defined(MATRIX_LEVEL)
  MatrixLevel level;
#else
  MatrixMap map;
#endif
};
struct KeepArgs {
  int h, w, pitch;         // of the image; values per row of the copy
};
struct EncoderArgs {
  int h, w;                // half-resolution grid
  int pitch;               // fp16 values per row of the features
};
struct FlowArgs {          // flow.slang
  float4 sj;               // scales of the blocks 0-3
  float2 to_net, from_net;  // network pixels per frame pixel: x, y; and the reverse
  float t;                 // of the output frame
  float cells;             // values of the correction per frame pixel
  float last;              // network pixels per value of the mask
  float unused;
};
struct CorrectArgs {
  FlowArgs flow;
  float2 size;             // of the frame
  int h, w;                // the frame at the resolution of this step
  int pitch;               // values per row of the correction
  float s, per_pixel;      // frame pixels per pixel of this resolution, and the reverse
  float gain;              // sample * gain is 1 for the largest code
  float damping, limit;    // of the least squares: added to the squares; largest step in pixels of this resolution
  int across;              // groups of the full-resolution step per row, in `left`
  float enough;            // a group of that step does nothing where no more than this is left
};
struct MotionArgs {
  FlowArgs flow;
  float2 size;             // of the frame
};
struct OutputArgs {
  FlowArgs flow;
  int4 at;                 // first 32-bit word of each plane in the output buffer
  float2 sub, shift;       // frame pixels per pixel of these planes, and where their samples sit relative to its centre: x, y
  float2 inv;              // 1 / size of the planes
  float2 size;             // of the frame
  int h, w, pitch;         // of the planes; words per row
  int y0;                  // first row of this launch
  float gain, codes;       // sample * gain is 1 for the largest code, which is `codes`: 255, 1023, ...
};
struct CellsArgs {
  int h, w, size;          // cells, pixels per side of one
  int at;                  // first value in the output
  float unit;              // 8-bit steps per sample of 1
};
struct PackArgs {
  int4 at;                 // first 32-bit word of each plane
  int h, w, plane_pitch;   // pixels; words per row of a plane
  int pitch, samples;      // of the packed ones: words per row, samples per pixel
  int red;                 // which of them is red: 0 or 2
  int full;                // codes of the fourth one, a 32-bit word of them
};
struct ScaleArgs {
  float2 step, shift;      // pixels of the whole plane per pixel of the result, x and y; where that one's grid begins
  int h, w, taps;          // of the result; per axis
  int last_x, last_y;      // pixel of the whole plane
};
struct TextureArgs {
  int4 at, pitch;          // of the planes of an output: first 32-bit word and words per row
  int h, w, planes;        // of the frame; of the texture: 1, or 2 with the colour apart
  float scale;             // what the texture gives for the largest code, times this, is 1
  float codes, one;        // the largest code of the planes; the one that they give as 1
};
struct SystemFrameArgs {
  float2 inv;              // 1 / size of the buffer
  int h, w;
  float gain;              // of a sample from 0 to 1 for the planes, whose 16 bits hold smaller codes
};
struct SystemOutputArgs {
  int4 at, pitch;          // of the planes: first 32-bit word and words per row
  float2 shift;            // as in OutputArgs, of the colour planes
  int h, w;
};
struct PlaneArgs {
  int h, w, y0;            // grid of the output; first row of this launch
  int ipitch, opitch, ogroup;  // columns per channel group of both plane maps, first channel group written
  int obase, next;         // a conv map as output: its first pixel, and from the first 8 channels of a pixel to the others
};
struct HeadArgs {
  float4 sj;
  int h, w, opitch;        // half-resolution grid
  float tstep;
  int plane, base;         // a conv map per parity instead of a plane map: pixels per parity, before the first one
  int next;                // the same: from the first 8 values of a pixel to the others
  int y0;                  // first row of this launch, a multiple of 15
  int s, ocs;              // conv_shared.slang above full resolution: the block's scale; from a chunk of 16 output channels to the next
};
struct LastArgs {
  int h, w;                // cells
  int ipitch;              // columns per channel group of the input
  int parity;
};
struct MarginArgs {
  int h, w, pitch, base, plane, planes, channels, ps, next;  // a conv map; planes: 4 when it is split by parity
};
