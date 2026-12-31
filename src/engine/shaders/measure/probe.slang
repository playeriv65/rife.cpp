// What the device can do: launch cost, memory bandwidth, arithmetic, matrix and sampler rates. One kernel per value of PROBE (kernels.txt), run by
// src/engine/vulkan/rates.cpp and bench/probe.cpp.
#include "common.slang"
struct ProbeArgs { int n, m, w, h; float dx, dy; };
ARGS(ProbeArgs, 3);
#define EMPTY 0
#define READ_BUFFER 1
#define WRITE_BUFFER 2
#define COPY 3
#define SAMPLE 4
#define STRIDE 5
#define TEXELS 6
#define MAD16 10
#define MAD32 11
#define READ_SHARED 12
#define MM 20
#define MM_B 21
#define MM_AB 22
#define MM8 23
#ifndef LOCAL
#if defined(WEB) || PROBE == MAD32
#define LOCAL 256
#else
GROUP_CONSTANT(0, LOCAL, 128);
#endif
#endif
#if PROBE == SAMPLE || PROBE == STRIDE
BIND(0) Map img;
#elif PROBE == TEXELS
BIND(0) Packed img;
#else
BIND(0) StructuredBuffer<uint4> x;
#endif
BIND(1) RWStructuredBuffer<uint4> o;
#if PROBE == MAD16 || PROBE == MAD32
struct Constants { float4 k[32]; };
BIND(2) UNIFORM(Constants) c;
#elif PROBE == READ_SHARED
groupshared uint4 g[1024];
#elif PROBE >= MM
static const int PLACES = 0;
#include "matrix.slang"
BIND(2) StructuredBuffer<half> f;  // the same buffer as x
#endif

[shader("compute")]
[numthreads(LOCAL, 1, 1)]
void main(uint3 id : SV_DispatchThreadID, uint lane : SV_GroupIndex, uint3 group : SV_GroupID) {
#if PROBE == SAMPLE || PROBE == TEXELS || PROBE == STRIDE
  // A vector constant containing LOCAL / 16 gives invalid SPIR-V with Slang.
  const int2 p = int2(int(group.x) * 16, int(group.y) * (LOCAL / 16)) + int2(lane & 15, lane >> 4);
  const int pixel = p.y * a.w + p.x;
#endif
#if PROBE == EMPTY
  if (a.n < 0) o[id.x] = uint4(0);

#elif PROBE == READ_BUFFER  // n: 16-byte items (power of two) of the range, m: rounds; every lane reads 32 items per round, 64 lanes side by side
  uint4 s = uint4(0);
  const uint wave = id.x >> 6, l = id.x & 63;
  [loop] for (int r = 0; r < a.m; ++r)
    UNROLL for (uint k = 0; k < 32; ++k) s ^= x[((((wave + r * 7) * 32 + k) * 64) + l) & uint(a.n - 1)];
  if (s.x == 0x12345678u) o[id.x] = s;

#elif PROBE == WRITE_BUFFER
  o[id.x] = uint4(id.x);
#elif PROBE == COPY
  o[id.x] = x[id.x];

#elif PROBE == SAMPLE  // like a warp: one lane per pixel, 16 filtered samples around it at a fractional offset
  float4 s = 0;
  UNROLL for (int k = 0; k < 16; ++k) {
    float2 u = p + float2(a.dx + float(k & 3), a.dy + float(k >> 2));
    if (a.m == 1) u *= float2(1.0 / a.w, 1.0 / a.h);  // normalized coordinates
    s += img.SampleLevel(u, 0);
  }
  if (s.x == 1234.5) o[pixel] = asuint(s);

#elif PROBE == TEXELS  // one lane per pixel, 16 texels of 16 bytes around it, as convolutions read their maps
  uint4 s = uint4(0);
  UNROLL for (int k = 0; k < 16; ++k) s ^= img.Load(int3(min(p + int2(k & 3, k >> 2), int2(a.w, a.h) - 1), 0));
  if (s.x == 0x12345678u) o[pixel] = s;

#elif PROBE == STRIDE  // one sample per lane, lanes n texels apart
  const float4 s = img.SampleLevel(float2(p) * float(a.n) + float2(a.dx, a.dy), 0);
  if (s.x == 1234.5) o[pixel] = asuint(s);

#elif PROBE == MAD16 || PROBE == MAD32
  // 128 multiply-adds per round. Force constant indices: older Adreno drivers leave the inner loops and arrays in memory.
  // Both inputs are in [0.5, 1), so even 256 x 8 products per component and the final sum of four vectors fit in fp16.
#if PROBE == MAD16
  typedef half4 V;
#else
  typedef float4 V;
#endif
  V u[4], v[4];
  [ForceUnroll] for (int i = 0; i < 4; ++i) {
    const uint4 packed = x[lane + i];
    u[i] = V(float4(unpackHalf2x16ToFloat(packed.x), unpackHalf2x16ToFloat(packed.y)));
    v[i] = V(i);
  }
  V k[8];
  [ForceUnroll] for (int i = 0; i < 8; ++i) k[i] = V(c.k[i]);
  [loop] for (int i = 0; i < a.n; ++i)
    [ForceUnroll] for (int r = 0; r < 8; ++r)
      [ForceUnroll] for (int j = 0; j < 4; ++j) v[j] = fma(V(u[r & 3][j]), k[r], v[j]);
  o[id.x] = asuint(float4(v[0] + v[1] + v[2] + v[3]));

#elif PROBE == READ_SHARED  // n x 16 loads of 16 bytes per lane from group memory
  for (uint i = lane; i < 1024; i += LOCAL) g[i] = x[i];
  GroupMemoryBarrierWithGroupSync();
  uint4 s = uint4(0);
  [loop] for (int i = 0; i < a.n; ++i)
    UNROLL for (int r = 0; r < 16; ++r) s ^= g[(lane + r * 64 + i) & 1023];
  if (s.x == 0x12345678u) o[id.x] = s;

#elif PROBE == MM8  // as MM, on 8-bit integers with sums in 32 bits
  typealias Factor = CoopMat<int8_t, MemoryScope.Subgroup, 16, 16, CoopMatMatrixUse.MatrixA>;
  typealias Other = CoopMat<int8_t, MemoryScope.Subgroup, 16, 16, CoopMatMatrixUse.MatrixB>;
  typealias Total = CoopMat<int, MemoryScope.Subgroup, 16, 16, CoopMatMatrixUse.MatrixAccumulator>;
  const Factor p = Factor(FactorA(LOAD_A(f, 0, 16)) * half(100));
  const Other q = Other(FactorB(LOAD_B(f, M * 16)) * half(100));
  Total s = ZEROS(Total);
  [loop] for (int i = 0; i < a.n; ++i)
    UNROLL for (int r = 0; r < 4; ++r) s = coopMatMulAdd<int, false>(p, q, s);
  if (s[0] == 1234) o[id.x] = uint4(1);

#else  // matrix steps, one wave per group. MM: n x 4 steps on registers; MM_B: the B side (filters) is read for every step, m fragments round robin; MM_AB:
       // the A side too, every wave its own of w fragments
  FactorA p = LOAD_A(f, 0, 16);
  FactorB q = LOAD_B(f, M * 16);
  Sums s = no_sums();
  [loop] for (int i = 0; i < a.n; ++i)
    UNROLL for (int r = 0; r < 4; ++r) {
#if PROBE == MM_AB
      p = LOAD_A(f, ((int(group.x) * 37 + i * 4 + r) % a.w) * M * 16, 16);
#endif
#if PROBE >= MM_B
      q = LOAD_B(f, ((i * 4 + r) % a.m) * N * 16);
#endif
      s = MULTIPLY_ADD(p, q, s);
    }
  if (s[0] == Sum(1234)) o[id.x] = uint4(1);
#endif
}
