// Convolution of a conv map in plain arithmetic, for GPUs and browsers without a matrix step; same maps and modes as conv.slang, the channels in chunks of 8. A
// lane computes P pixels times CO output channels: a value of the map serves CO sums, one of the filter P sums, and nearly every instruction is a multiply-add.
// The sums of a layer with few outputs would keep only a few lanes busy: PARTS lanes share the inputs of the same outputs and add up in group memory.
// Lanes that follow each other have pixels that follow each other, and the same filter: what a wave loads at a time lies in few lines of the cache.
//   LRELU, RES  3x3, bias, leaky ReLU, residual      LAST  the 16 values of a level pixel in two tiles      FLOW  only flow and mask, one tile
//   WIDE  a define: the sums in fp32
//   TEXELS  a define: map and filter are read through images over their buffers, for the Mali: per clock a core loads 16 bytes of a buffer for one lane, or
//           several texels of 16 bytes
//   CELL  flow and mask from a plain 3x3 convolution, on the grid of the map
//   FEATURES  the Encoder's output, 4 channels: 3x3 (taps = 9), or transposed 4x4 stride 2, a tile for each of the four pixels of a cell from its 2 x 2 taps
#include "common.slang"
#ifdef IN_BUFFER
ARGS(ConvArgs, 8);
#else
ARGS(ConvArgs, 7);
#endif
#include "conv_map.slang"
#if MODE == FEATURES
#define CO 4
#define WHOLE (a.taps == 9)  // 3 x 3 taps, not 2 x 2
#else
#define CO 8
#define WHOLE (MODE != LAST && MODE != FLOW)
#endif
[[vk::constant_id(0)]] const int CHUNKS = 1;  // 8 input channels each
GROUP_CONSTANT(1, GROUP, 128);                // TILES * PARTS * OUTS
[[vk::constant_id(2)]] const int TILES = 32;  // pixels in a row per group; P rows
[[vk::constant_id(3)]] const int PARTS = 1;
[[vk::constant_id(4)]] const int OUTS = 1;    // tiles of CO output channels per group: they read the same pixels
[[vk::constant_id(5)]] const int ROWS = 0;    // 1: a 3x3 filter whose taps are neighbours
// f: [CO output channels][tap][chunk][4 input channels][4 output channels][input channel][output channel] fp16
#ifdef TEXELS
BIND(0) Packed x;
BIND(1) Packed f;
#else
BIND(0) StructuredBuffer<uint4> x;
BIND(1) StructuredBuffer<uint4> f;
#endif
BIND(2) StructuredBuffer<float4> b;
#if MODE < LAST
BIND(3) RWStructuredBuffer<uint4> o;
#elif MODE != FEATURES && !defined(WEB) && !defined(CUDA) && !defined(METAL)
// The four images share one allocation. Bind it once to stay within four storage buffers.
#define LEVEL_BUFFER
PICTURE(3, half, float, "r32f", level);
PICTURE(3, half4, float4, "rgba16f", vectors);
void put4(int base, int2 pos, half4 value) {
  vectors[(base >> 2) + pos.y * (a.level_pitch.x >> 2) + pos.x] = value;
}
#else
PICTURE(3, half4, float4, "rgba16f", flow);  // FEATURES: the Encoder's output
#if MODE >= LAST && MODE != FEATURES
PICTURE(4, half, float, "r32f", mask_map);
#endif
#if MODE == LAST
PICTURE(5, half4, float4, "rgba16f", g0);
PICTURE(6, half4, float4, "rgba16f", g1);
#endif
#endif
static const int P = 4, G = CO / 4;
// Its length comes from outside and is not computed here from the others: Adreno's driver 114a4db556 then reserves too little, and the sums of the lanes mix
GROUP_CONSTANT(6, SUMS, 1024);
#ifdef WIDE
typealias Acc = float4;
#else
typealias Acc = half4;
#endif
// [tile of outputs][part][row][4 channels][lane]
#ifdef IN_BUFFER
BIND(7) RWStructuredBuffer<Acc> places;
static int place;
#define SHARED_SUM(i) places[place + (i)]
#else
groupshared Acc shared_sums[SUMS];
#define SHARED_SUM(i) shared_sums[i]
#endif
// Through pointers a load is one instruction; from a bound buffer NVIDIA's driver puts ten before it that check the bounds
#ifdef POINTERS
#define X_AT(i) loadAligned<16>(a.x_at + (i))
#define F_AT(i) loadAligned<16>(a.f_at + (i))
#elif defined(TEXELS)
// Places in the map are row * 65536 + column here, which can be added up as those in a buffer
#define X_AT(i) x.Load(int3((i) & 0xffff, (i) >> 16, 0))
#define F_AT(i) f.Load(int3((i) % FILTER_TEXELS, (i) / FILTER_TEXELS, 0))
#else
#define X_AT(i) x[i]
#define F_AT(i) f[i]
#endif

// 8 values of a pixel; of a filter for 8 input channels; what they add to CO sums
#define LOAD_MAP(v, at)            \
  {                                \
    const uint4 r_ = X_AT(at);     \
    v[0] = unpack4(r_.xy);         \
    v[1] = unpack4(r_.zw);         \
  }
#define LOAD_FILTER(w, at)                                     \
  UNROLL for (int i = 0; i < 2; ++i)                           \
    UNROLL for (int g = 0; g < G; ++g)                         \
      UNROLL for (int k = 0; k < 4; k += 2) {                  \
        const uint4 r_ = F_AT((at) + (i * G + g) * 2 + k / 2); \
        w[i][g][k] = unpack4(r_.xy);                           \
        w[i][g][k + 1] = unpack4(r_.zw);                       \
      }
#define ADD_UP(s, map_of_row, w)       \
  UNROLL for (int i = 0; i < 2; ++i)   \
    UNROLL for (int k = 0; k < 4; ++k) \
      UNROLL for (int p = 0; p < P; ++p) \
        UNROLL for (int g = 0; g < G; ++g) s[p][g] = fma(Acc(map_of_row(p)[i][k]), Acc(w[i][g][k]), s[p][g]);

// From a pixel to the one that a tap sees, 0 to 2 in x and y. Not from a table: lanes of a wave are at different taps, and the arguments may only be indexed with
// what is the same for all of them
int tap_at(int2 t) { return (t.x == 0 ? a.off[0].x : t.x == 2 ? a.off[0].y : 0) + (t.y == 0 ? a.off[0].z : t.y == 2 ? a.off[0].w : 0); }

[ForceInline]  // Arm's compiler for the Mali-G57, G68, G77 and G78 crashes when a function gets an array and changes it
void store(int px, int py, int tile, float4 v[2]) {
  if (py >= a.h) return;
#if !defined(NO_FP16) && !defined(WIDE)
  UNROLL for (int g = 0; g < G; ++g) v[g] *= 0.25f;  // plain_filter scaled the weights by four
#endif
  UNROLL for (int g = 0; g < G; ++g) v[g] += b[tile * G + g];
#if MODE == LAST || MODE == FLOW
#if MODE == LAST
  const int g = tile >> 1;  // [parity][pixel of the 2 x 2]
#else
  const int g = tile;
#endif
  const int2 to = int2(4 * px + 2 * (g >> 2 & 1) + (g & 1), 4 * py + 2 * (g >> 3) + (g >> 1 & 1));
#if MODE == LAST
  if ((tile & 1) != 0) {
#ifdef LEVEL_BUFFER
    put4(a.level_at.y, to, half4(v[0]));
    put4(a.level_at.z, to, half4(v[1]));
#else
    PUT(g0, to, a.level_pitch.x >> 2, half4(v[0]));
    PUT(g1, to, a.level_pitch.x >> 2, half4(v[1]));
#endif
    return;
  }
#endif
#elif MODE == CELL
  const int2 to = int2(px, py);
#endif
#if MODE == LAST || MODE == FLOW || MODE == CELL
#ifdef LEVEL_BUFFER
  put4(a.level_at.x, to, half4(v[0]));
  level[a.level_at.w + to.y * a.level_pitch.y + to.x] = half(v[1].x);
#else
  PUT(flow, to, a.level_pitch.x >> 2, half4(v[0]));
  PUT(mask_map, to, a.level_pitch.y, half(v[1].x));
#endif
#elif MODE == FEATURES
  const int2 to = WHOLE ? int2(px, py) : int2(2 * px + (tile & 1), 2 * py + (tile >> 1));
  PUT(flow, to, a.level_pitch.x >> 2, half4(v[0]));
#else
#if MODE == RES
  const uint4 r = X_AT(a.base + py * a.pitch + px + tile * a.cs);
  v[0] += float4(unpack4(r.xy));
  v[1] += float4(unpack4(r.zw));
#endif
  const int to = a.oplane > 0 ? a.obase + ((py & 1) * 2 + (px & 1)) * a.oplane + (py >> 1) * a.opitch + (px >> 1) : a.obase + py * a.opitch + px;
  o[to + tile * a.ocs] = pack8(half4(lrelu(v[0])), half4(lrelu(v[1])));
#endif
}

[shader("compute")]
[numthreads(GROUP, 1, 1)]
void main(uint3 group : SV_GroupID, uint index : SV_GroupIndex) {
  // 0 written out where there is one: then AMD's compiler sees that a wave reads one place of the filter, and loads it once for all lanes
  const int lane = int(index) % TILES, part = PARTS == 1 ? 0 : int(index) / TILES % PARTS, out = OUTS == 1 ? 0 : int(index) / (TILES * PARTS), tile = int(group.z) * OUTS + out;
  const int px = int(group.x) * TILES + lane, py = int(group.y) * P, steps = a.taps * CHUNKS, end = (part + 1) * steps / PARTS;
  const int parity = tile * CO / (a.cout / 4), filter_at = tile * steps * 4 * G;
  const int2 corner = int2(parity & 1, parity >> 1);  // of the 2 x 2 taps of a transposed convolution
  const bool inside = px < a.w && tile * CO < a.cout;
#ifdef IN_BUFFER
  place = ((int(group.z) * ((a.h + P - 1) / P) + int(group.y)) * ((a.w + TILES - 1) / TILES) + int(group.x)) * SUMS;
#endif
  Acc s[P][G];
  UNROLL for (int p = 0; p < P; ++p)
    UNROLL for (int g = 0; g < G; ++g) s[p][g] = Acc(0);
  if (inside && ROWS != 0) {
    // The three taps of a column see the same rows of the map, moved by one: P + 2 loads for 3 P uses
    [loop] for (int q = 0; q < CHUNKS * 3; ++q) {
      const int column = q % 3, chunk = q / 3, at = a.base + (py - 1) * a.pitch + px + column - 1 + chunk * a.cs;
      half4 v[P + 2][2];
      UNROLL for (int r = 0; r < P + 2; ++r) LOAD_MAP(v[r], at + min(r, a.h + 1 - py) * a.pitch)
      UNROLL for (int row = 0; row < 3; ++row) {
        half4 w[2][G][4];
        LOAD_FILTER(w, filter_at + ((row * 3 + column) * CHUNKS + chunk) * 4 * G)
#define BELOW(p) v[(p) + row]
        ADD_UP(s, BELOW, w)
      }
    }
  } else if (inside) {
    int from[P];
    UNROLL for (int p = 0; p < P; ++p) from[p] = a.base + min(py + p, a.h - 1) * a.pitch + px;
    [loop] for (int q = part * steps / PARTS; q < end; ++q) {
      const int tap = q / CHUNKS, at = tap_at(WHOLE ? int2(tap % 3, tap / 3) : corner + int2(tap & 1, tap >> 1)) + q % CHUNKS * a.cs;
      half4 v[P][2], w[2][G][4];
      UNROLL for (int p = 0; p < P; ++p) LOAD_MAP(v[p], from[p] + at)
      LOAD_FILTER(w, filter_at + q * 4 * G)
#define OWN(p) v[p]
      ADD_UP(s, OWN, w)
    }
  }
  if (PARTS > 1) {
    UNROLL for (int p = 0; p < P; ++p)
      UNROLL for (int g = 0; g < G; ++g) SHARED_SUM((((out * PARTS + part) * P + p) * G + g) * TILES + lane) = s[p][g];
    wait_for_group();
  }
  if (!inside) return;
  if (PARTS == 1) {
    UNROLL for (int p = 0; p < P; ++p) {
      float4 v[2] = {float4(0), float4(0)};
      UNROLL for (int g = 0; g < G; ++g) v[g] = float4(s[p][g]);
      store(px, py + p, tile, v);
    }
    return;
  }
  [loop] for (int p = part; p < P; p += PARTS) {
    float4 v[2] = {float4(0), float4(0)};
    [loop] for (int q = 0; q < PARTS; ++q)
      UNROLL for (int g = 0; g < G; ++g) v[g] += float4(SHARED_SUM((((out * PARTS + q) * P + p) * G + g) * TILES + lane));
    store(px, py + p, tile, v);
  }
}
