// Arguments of the kernels in this directory, as ../args.h. Grey levels go from 0 to 255 whatever the bits and the range of the video: luma = sample * x + y.
//
//   field     buffer, a 32-bit word per block (vectors.slang): the vector in quarter pixels of the frame, and whether both frames show the block
//   flow      RG16F image: pixels of its own resolution, x and y
static const int PATCH = 8, PATCH_STEP = 3;   // DIS: pixels of a patch, and from patch to patch, as in OpenCV's preset "medium"
static const int REFINED = 40, SMALL_REFINED = 24, BORDER = 4;  // pixels of a group of dis_refine.slang, and around them
static const int BLOCK = 8;                   // MEMC: pixels of the frame per block and side
static const int LONGEST = 16, LIST = 32;     // vectors at most for a block of the new frame; words per block: the vectors, sorted, and how well each fits
struct HalfArgs {
  int h, w, pitch;         // of the result; fp16 values per row
};
struct DisArgs {
  int2 begin, end;         // what is computed, in the units of a kernel: patches or pixels. The rest is of other frames, so nobody reads it
  float2 range;
  int h, w;                // of the level
  int rows, columns;       // patches
  int pitch;               // vectors per row of a flow
  int first;               // 1: there is no level before
  int reach;               // search: how far away the neighbours are whose vectors are tried; 0: the first round
  int steps;               // of the descent, and how much longer each is than in OpenCV
  float stride;
};
struct MemcArgs {
  int2 begin, end;         // blocks of the field that are computed, the first ones a multiple of 8
  float2 range;
  float t;
  int h, w;                // of the frame
  int rows, columns;       // blocks of the whole field
  int coarse_rows, coarse_columns;  // of the field before
  int round;               // of the search
  int before;              // whether there is a field of the frames before
  int back;                // the field goes from the later frame to the earlier one
};
struct BesideArgs {
  int4 at;                 // as in OutputArgs
  int4 area;               // pixels of the planes that are written: first and last column, first and last row, the last ones not included
  float4 known;            // the part of the flows that is computed: places of its first and last pixels
  float2 range;            // of the flows: pixels of the frame per value, places of the map per pixel
  float2 sub, shift, inv, size;
  float t;
  float gain, codes;
  int pitch;
  int rows, columns;       // blocks
};
