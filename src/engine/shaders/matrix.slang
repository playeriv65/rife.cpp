// The matrix step C[M][N] += A[M][16] B[16][N] on fp16, held by one wave of LANES lanes. Shapes M x N, by the defines M and N (default: M):
//   64 x 64  C in fp16, 64 lanes, a lane holds a row of C: all N channels of its pixel (Adreno)
//   16 x 16  C in fp32, 32 lanes. Which of the sums a lane holds is the driver's choice. The host asks once (places.slang): bit i of `lane + LANES e` is
//            bit (PLACES >> 4 i & 15) of `row N + column`; true for AMD and NVIDIA.
//   8 x 8, 8 x 16  the same with N lanes (Intel: Arc A; Xe2 and Xe3)
// EMULATE: the step written out, lane by lane, on GPUs without it (tests).
#ifndef M
#define M 16
#endif
#ifndef N
#define N M
#endif
static const int LANES = M == 64 ? 64 : M == 16 ? 32 : N, HELD = M * N / LANES;
#if M == 64
typedef half Sum;
int place(int lane, int e) { return lane * N + e; }
#else
typedef float Sum;
#define PLACE_BIT(i) ((held >> (i) & 1) << (PLACES >> 4 * (i) & 15))
int place(int lane, int e) {
  const int held = lane + LANES * e;
  return PLACE_BIT(0) | PLACE_BIT(1) | PLACE_BIT(2) | PLACE_BIT(3) | PLACE_BIT(4) | PLACE_BIT(5) | PLACE_BIT(6) | PLACE_BIT(7);
}
#endif

#ifdef EMULATE
struct Sums {
  Sum v[HELD];
  __subscript(int e) -> Sum { get { return v[e]; } }
};
Sums no_sums() {
  Sums c;
  [loop] for (int e = 0; e < HELD; ++e) c.v[e] = Sum(0);
  return c;
}
#define STEP(c, from_a, at_a, stride, from_b, at_b)                                                                                                       \
  {                                                                                                                                                       \
    const int a_ = (at_a), b_ = (at_b);                                                                                                                   \
    [loop] for (int e_ = 0; e_ < HELD; ++e_) {                                                                                                            \
      const int q_ = place(lane, e_);                                                                                                                     \
      float s_ = 0;                                                                                                                                       \
      [loop] for (int k_ = 0; k_ < 16; ++k_) s_ += float(from_a[a_ + q_ / N * (stride) + k_]) * float(from_b[b_ + q_ % N * 16 + k_]);                     \
      c.v[e_] += Sum(s_);                                                                                                                                 \
    }                                                                                                                                                     \
  }
#else
using linalg;
typealias FactorA = CoopMat<half, MemoryScope.Subgroup, M, 16, CoopMatMatrixUse.MatrixA>;
typealias FactorB = CoopMat<half, MemoryScope.Subgroup, 16, N, CoopMatMatrixUse.MatrixB>;
typealias Sums = CoopMat<Sum, MemoryScope.Subgroup, M, N, CoopMatMatrixUse.MatrixAccumulator>;
Sums no_sums() { return Sums(Sum(0)); }
// Loads say that they are aligned to 16 bytes, so that a row comes in two pieces instead of sixteen
#define LOAD_A(from, at, stride) FactorA.Load<CoopMatMatrixLayout.RowMajor>(from, uint(at), uint(stride))
#define LOAD_B(from, at) FactorB.Load<CoopMatMatrixLayout.ColumnMajor>(from, uint(at), 16u)
#define MULTIPLY_ADD(a_, b_, c_) coopMatMulAdd<Sum, false>(a_, b_, c_)
#define STEP(c, from_a, at_a, stride, from_b, at_b) c = MULTIPLY_ADD(LOAD_A(from_a, at_a, stride), LOAD_B(from_b, at_b), c);
#endif
