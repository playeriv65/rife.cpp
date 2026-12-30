// The loops of the engine on the processor, written once (loops.h) and compiled for every instruction set (avx2.cpp, neon.cpp). Only plain data crosses this
// border: a file that is compiled for newer processors must not hold functions of the C++ library, which the linker could take for the whole program.
//
// A place of a map is the middle of a square, as in PyTorch with align_corners=False: place i of a map with squares of g pixels is at (i + 0.5) g.
#pragma once
#include <cstddef>
#include <cstdint>

namespace cpu {

struct Map {  // h x w places of c values each, all values of a place side by side
  float* at;
  ptrdiff_t pitch;  // values from row to row
  int h, w, c;
};

// Samples of a frame from 0 to 1 as (v - kMiddle) kUnit. The last ones of every side are repeated behind it, kEdge times
constexpr float kUnit = 7000, kMiddle = 0.5f;  // coefficients of the B-spline go up to 4.5 beside the middle
constexpr int kEdge = 8;
struct Plane {
  int16_t* at;
  ptrdiff_t pitch;
  int h, w;
};

// One layer for places in a row: every output is the sum over taps and inputs. A panel is 16 outputs, or 8, or 4 where the inputs are a multiple of 8
constexpr int kPanel = 16, kPlaces = 6;  // outputs; places that are best computed in multiples of this number
struct Conv {
  const float* x;
  ptrdiff_t x_step;  // from place to place
  const ptrdiff_t* taps;
  int tap_count, inputs;
  const float *filter, *bias;  // filter: [tap][input][output of the panel], for 4 outputs [tap][8 inputs][output][input]
  const float* add;            // added to the sum, or null
  ptrdiff_t add_step;
  float* out;
  ptrdiff_t out_step;
  ptrdiff_t second;  // from output 0 to output 8, in `add` and `out`
  int n, outputs;
  bool leaky;  // leaky ReLU with 0.2
};

// Winograd's way to filters of 3 x 3 (Lavin and Gray, arXiv 1509.09308): squares of 4 x 4 places, each with the places around it, become 6 x 6 sums, in which
// the filter is one multiplication each instead of 9 per place
constexpr int kSquare = 4, kSums = 36;
struct Squares {
  int n;  // squares in a row
  const float* x;
  ptrdiff_t x_pitch;  // from row to row; from place to place there are `channels` values, a multiple of 8, in x, add and out
  float* sums;        // [kSums][square][channel], `sum_step` values from sum to sum
  ptrdiff_t sum_step;
  int channels;
  // For the way back
  const float *bias, *add;  // add: or null
  ptrdiff_t add_pitch;
  float* out;
  ptrdiff_t out_pitch;
  int h, w;  // places that exist, from the first one of the first square
  bool leaky;
};

// Rows of samples to luma or to the coefficients of the filter
struct Samples {
  const void* rows[3];  // of a plane, or of R, G and B
  int bytes;            // of a sample
  float scale[3];       // to values from 0 to 1
};

// Values between which everything is linear: place i is at (i + first) step pixels, along x and y. Every row has its values one behind the other, `apart`
// numbers each: 5 of them, flow (x, y to the first frame, x, y to the second one) and mask, or 2, the correction. Whole vectors may be read and written behind
// the end
struct Field {
  float* at;
  ptrdiff_t pitch, apart;
  int h, w;
  float step[2], first;
};
// Where values in a row, or a column, lie between the places of a field
struct Axis {
  const int* place;   // the one before
  const float* part;  // how far to the next one
  bool wide;          // 8 in a row may reach over more than 8 places
};
// The flow of pixels: that of a field, and what others add, if they are there: that of a block at full resolution, whose mask then counts, and the correction:
// `share` of it is the way to the first and to the second frame
struct Motion {
  Field field;
  Axis x, y;
  Field fine;
  Axis fine_x, fine_y;
  Field u;
  Axis ux, uy;
  float share[2];
};
// The way to another time than that of the flow. Along a straight motion the point that is seen at p in the middle is at p + (1 - t) f0 + t f1 at t: one step
// to find it for a pixel. The fields of the Motion hold, of the flows f0 and f1: (t - 1) f0 - t f1, which is that step back, f1 - f0, and the mask; `share` is
// what the correction adds to the step and to f1 - f0
struct Time {
  Motion motion;  // at the places of `to`
  float t, odds;  // added to the mask
  float size[2];  // of the frame, w and h
  Field to;       // 3 values: f1 - f0, x and y, and the share of the first frame
};

// What a block adds to flow and mask: 16 values per place, flow, mask, 3 unused, 8 for the next block
struct Level {
  Map map;
  float grid, scale;  // pixels per place; pixels per value
};
struct Flows {
  Level level[8];  // the last one also has the mask
  int count;
};

struct Read {  // what a block reads
  Map luma[2], features[2];
  bool rgb;             // luma has red, green, blue and 0: red goes where the luma would, green and blue of both pictures behind all other values
  float feature_scale;  // places of the features per pixel
  Flows flows;          // none for the first block
  float step, shift;    // the middle of place i is at i step + shift
  bool four;            // it is the mean of four pixels around its middle
  float time, flow_scale;
};

struct Fit {  // a step of least squares
  Plane frame[2];
  Motion motion;               // of the pixels, from -kEdge on
  const float *x, *y;          // where their flow is taken
  const float *own_x, *own_y;  // where they are; not the same where some share the flow of a place between them
  float size[2];               // of the frame, w and h
  float scale;                 // pixels of the frame per pixel
  float time, damping, limit;
  Field u;      // per 4 x 4 pixels, in pixels of the frame
  float* left;  // per place of u the difference that remains; or null
};

struct Output {
  Motion motion;
  float share[2];  // not both zero: the field is that of Time, and the ways to the two frames are these shares of f1 - f0
  Plane frame[2][3];
  int planes;  // of the same size
  int w, h;
  int16_t filter[4][2];  // of the samples -1 and 0: what 1, s, s^2 and s^3 count for at s + 1 / 2 behind sample 0, times kOne
  float per_pixel[2];    // samples per pixel of the frame, along x and y
  void* out[3];
  ptrdiff_t stride[3];
  int bytes;
  float codes;
};
constexpr int kOne = 1 << 14;

struct Kernels {
  void (*conv)(const Conv& c);
  void (*to_sums)(const Squares& s);
  // One of the sums of n squares: x [square][input], `filter` with kPanel values per input, an even number of them, and o with `o_step` values from square to
  // square
  void (*multiply)(const float* x, int inputs, const float* filter, float* o, int o_step, int n);
  void (*from_sums)(const Squares& s);
  // o: n values (v - kMiddle) kUnit of the weighted sum of the rows
  void (*luma)(const Samples& s, int16_t* o, int n);
  // The coefficients of a B-spline: rows of 9 lines, which are repeated at the edges; `line` has room for n + 32 values
  void (*coefficients)(const void* const rows[9], int bytes, float scale, float* line, int16_t* o, int n);
  void (*halve)(const int16_t* upper, const int16_t* lower, int16_t* o, int n);  // means of 2 x 2
  // Rows with these weights, then columns: x from first[x] on, `taps` weights each, a multiple of 8, and the tables are read up to a multiple of 8. o =
  // clamp(sum gain + offset); o2: the same as a Plane has it
  void (*reduce)(const int16_t* const* rows, const float* weights, int count, float* line, int n, const int* first, const float* across, int taps, float gain,
                 float offset, float* o, int16_t* o2, int m);
  void (*read)(const Read& r, float* o, int y, int n);
  void (*warp)(const Plane frame[2], const Motion& m, int row, float* o, int n);  // both, a pixel each, side by side
  void (*field)(const Flows& l, const Field& f, const float to_net[2], int row);
  void (*fit)(const Fit& f, int x0, int x1, int y0, int y1);  // places of u, up to kFitW x kFitH
  void (*add)(const Field& f, const Field& u, const float share[2], int row);
  void (*move)(const Time& t, int row);  // a row of `to`
  void (*output)(const Output& o, int row);
};
constexpr int kFitW = 16, kFitH = 8;

const Kernels& avx2();
const Kernels& neon();

}  // namespace cpu
