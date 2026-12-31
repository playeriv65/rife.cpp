// What the convolutions of a conv map share: the numbers of MODE in kernels.txt, which conv.slang and plain.slang explain, and for conv.slang and conv8.slang where a tap
// and an output pixel are. Included behind the constants of a kernel
#define LRELU 0
#define RES 1
#define LAST 2
#define FLOW 3
#define CELL 4
#define FEATURES 5

#ifdef M
[[vk::constant_id(4)]] const int TARGET = 0;   // the output map: 0 one map, 1 split by parity, 2 three copies, 3 one map with the rows of the input map
[[vk::constant_id(6)]] const int SPLIT = 1;    // waves that share the steps of a tile

int off(int t) { return a.off[t >> 2][t & 3]; }
#ifdef MATRIX_LEVEL
#define INPUT_CS a.level.cs
#else
#define INPUT_CS a.map.cs
#endif
int row_of(int p) { return int((float(p) + 0.5) * a.inv_pitch); }  // p / pitch, exact for p < 2^20
#if MODE < LAST
int output_pixel(int px, int py) {
  if (TARGET == 1) return a.map.obase + ((py & 1) * 2 + (px & 1)) * a.map.oplane + (py >> 1) * a.map.opitch + (px >> 1);
  return a.map.obase + py * a.map.opitch + px;
}
#endif
#if MODE == FLOW  // first tap of a tile of output channels: every parity of a `last` has 2 x 2 of its own
#define FIRST_TAP(tile) ((tile) * N / 32 * 4)
#else
#define FIRST_TAP(tile) (a.taps == 4 ? (tile) * N / 64 * 4 : 0)
#endif
#endif
