// Luma picture -> features, all four layers of the Encoder in one launch, as in ../shaders/encoder.slang: a group owns TILE_H x TILE_W pixels of the half-resolution
// grid and computes them with their halo; the maps in between stay in shared memory.
#include "kernel_args.h"
#include "matrix.h"

namespace features {

constexpr int TILE_H = kEncoderTile[0], TILE_W = kEncoderTile[1], WAVES = kEncoderWaves, C = 16;
constexpr int H0 = TILE_H + 6, W0 = TILE_W + 6, H1 = TILE_H + 4, W1 = TILE_W + 4, H2 = TILE_H + 2, W2 = TILE_W + 2;
// Tiles of 16 pixels per layer, and the pixels of the maps including what the last tile reads behind them
constexpr int T1 = ((H1 - 1) * W0 + W1 + 15) / 16, T2 = ((H2 - 1) * W1 + W2 + 15) / 16, T3 = ((TILE_H - 1) * W2 + TILE_W + 15) / 16;
constexpr int P0 = T1 * 16 + 2 * W0 + 2, P1 = T2 * 16 + 2 * W1 + 2, P2 = T3 * 16 + 2 * W2 + 2, PA = P0 > P2 ? P0 : P2;

FN uint4 held(const __half* p) { return *reinterpret_cast<const uint4*>(p); }

// 3x3 convolution from the map at `from` (rows of WIDE pixels) to `to`: H x W = WIDE - 2 pixels, whose first one is pixel (y0, x0) of the half-resolution grid
template <int LAYER, int H, int WIDE, int TILES>
FN void layer(const CudaEncoderArgs& a, const __half* from, __half* to, bool edge, int y0, int x0) {
  constexpr int W = WIDE - 2, PARTS = 5;  // 10 taps x 16 inputs in 32s
  const int lane = threadIdx.x & 31, part = lane & 3, row = lane >> 2, tap0 = part >> 1, group = (part & 1) * 8;
  const __half* const filter = reinterpret_cast<const __half*>(a.filter) + (LAYER - 1) * 2 * PARTS * 256 + row * 32 + part * 8;
  uint4 F[PARTS][2];
  EACH for (int p = 0; p < PARTS; ++p) EACH for (int j = 0; j < 2; ++j) F[p][j] = load(filter + (j * PARTS + p) * 256);
  for (int tile = threadIdx.x >> 5; tile < TILES; tile += WAVES) {
    const int first = tile * 16;
    float2 c[2][2];
    EACH for (int j = 0; j < 2; ++j) EACH for (int i = 0; i < 2; ++i) c[j][i] = make_float2(a.bias[LAYER][8 * j + 2 * part], a.bias[LAYER][8 * j + 2 * part + 1]);
    EACH for (int p = 0; p < PARTS; ++p) {
      // The tenth tap has zeros in its filter and reads what the ninth one does
      const int t0 = 2 * p, t1 = p < 4 ? 2 * p + 1 : 8;
      const __half* const x = from + (first + row + (tap0 ? t1 / 3 * WIDE + t1 % 3 : t0 / 3 * WIDE + t0 % 3)) * C + group;
      const uint4 A = held(x), B = held(x + 8 * C);
      EACH for (int j = 0; j < 2; ++j) matrix_step(c[j], A, B, F[p][j]);
    }
    const int ty = first / WIDE, tx = first - ty * WIDE;
    EACH for (int i = 0; i < 2; ++i) {
      const int at = tx + row + 8 * i;
      const bool next = at >= WIDE;  // a tile is shorter than a row
      const int y = ty + next, x = next ? at - WIDE : at;
      if (x >= W || y >= H) continue;
      const bool inside = !edge || (y0 + y >= 0 && x0 + x >= 0 && y0 + y < a.h && x0 + x < a.w);
      EACH for (int j = 0; j < 2; ++j) {
        const int channel = 8 * j + 2 * part;
        if (LAYER < 3) {
          put(to + (y * W + x) * C + channel, inside ? lrelu(c[j][i]) : make_float2(0, 0));
        } else if (inside) {
          __half* const out = reinterpret_cast<__half*>(a.out);
          if (a.stride == 1)
            put(out + (2 * (y0 + y) + j) * a.pitch + (2 * (x0 + x) + (part >> 1)) * 4 + (channel & 3), c[j][i]);
          else if (channel < 4)
            put(out + (y0 + y) * a.pitch + (x0 + x) * 4 + channel, c[j][i]);
        }
      }
    }
  }
}

}  // namespace features

namespace features {

FN void see(const CudaEncoderArgs& a, float x, float y, int t, float* s) {
  const float v = tex2D<float>(a.luma, x, y);
  EACH for (int c = 0; c < C; ++c) s[c] += v * a.cnn0[t][c];
}
FN void see(const CudaRgbEncoderArgs& a, float x, float y, int t, float* s) {
  const float4 v = tex2D<float4>(a.luma, x, y);
  EACH for (int c = 0; c < C; ++c) s[c] += v.x * a.cnn0[t][c] + v.y * a.green[t][c] + v.z * a.blue[t][c];
}

template <class Args>
FN void encode(const Args& a) {
  __shared__ __align__(16) __half map[(PA + P1) * C];  // [pixel][channel]: the outputs of cnn0 and cnn2 in turn, that of cnn1 behind them
  const int y0 = blockIdx.y * TILE_H, x0 = blockIdx.x * TILE_W;
  const bool edge = y0 < 3 || x0 < 3 || y0 + TILE_H + 3 > a.h || x0 + TILE_W + 3 > a.w;
  for (int i = threadIdx.x; i < H0 * W0; i += 32 * WAVES) {
    const int y = i / W0, gy = y0 - 3 + y, gx = x0 - 3 + i - y * W0;
    float s[C];
    const bool inside = !edge || (gy >= 0 && gx >= 0 && gy < a.h && gx < a.w);
    EACH for (int c = 0; c < C; ++c) s[c] = a.bias[0][c];
    EACH for (int t = 0; t < 9; ++t) see(a, 2 * gx + t % 3 - 0.5f, 2 * gy + t / 3 - 0.5f, t, s);
    EACH for (int c = 0; c < C; c += 2) put(map + i * C + c, inside ? lrelu(make_float2(s[c], s[c + 1])) : make_float2(0, 0));
  }
  __syncthreads();
  layer<1, H1, W0, T1>(a, map, map + PA * C, edge, y0 - 2, x0 - 2);
  __syncthreads();
  layer<2, H2, W1, T2>(a, map + PA * C, map, edge, y0 - 1, x0 - 1);
  __syncthreads();
  layer<3, TILE_H, W2, T3>(a, map, nullptr, edge, y0, x0);
}

}  // namespace features

extern "C" __global__ void encoder(const __grid_constant__ CudaEncoderArgs a) { features::encode(a); }
extern "C" __global__ void rgb_encoder(const __grid_constant__ CudaRgbEncoderArgs a) { features::encode(a); }
