// The matrix step C[M][N] += A[M][K] B[K][N] on fp16, held by one wave of LANES lanes. Shapes M x N, by the defines M, N (default: M) and K (default: 16):
//   64 x 64  C in fp16, 64 lanes, a lane holds a row of C: all N channels of its pixel (Adreno)
//   16 x 16  C in fp32, 32 lanes. Which of the sums a lane holds is the driver's choice. The host asks once (places.slang): bit i of `lane + LANES e` is
//            bit (PLACES >> 4 i & 15) of `row N + column`; true for AMD and NVIDIA.
//   8 x 8, 8 x 16  the same with N lanes (Intel: Arc A; Xe2 and Xe3)
// ROWS: 16 x 8 with K 16 and 8 in one kernel (STEP_OF), as NVIDIA's lanes hold them (places.slang asks whether they do): neighbours in the rows of A and C, those of `place`. B is held by
//   rows on Turing, by columns from Ampere on. A lane loads its part of a matrix in few pieces if they are neighbours in memory too, so with FILTER_ROWS a
//   filter is [K][N], the outputs of an input side by side, else [N][K]. 16 x 16 x 16 only as Turing holds it (encoder.slang)
// EMULATE: the step written out, lane by lane, on GPUs without it (tests). Mesa before 25.1 leaves the loops of a kernel after 65535 rounds in all, without a word:
//          64 lanes, 128 channels and 9 taps have more of them if the inner loop is one.
#ifndef M
#define M 16
#endif
#ifndef N
#define N M
#endif
#ifndef K
#define K 16
#endif
static const int LANES = M == 64 ? 64 : M == 16 ? 32 : N, HELD = M * N / LANES;
#if M == 64
typedef half Sum;
int place(int lane, int e) { return lane * N + e; }
#else
typedef float Sum;
#ifdef ROWS
int place(int lane, int e) { return ((lane >> 2) + (e >> 1 & 1) * 8) * N + (lane & 3) * 2 + (e & 1) + (e >> 2) * 8; }
#else
#define PLACE_BIT(i) ((held >> (i) & 1) << (PLACES >> 4 * (i) & 15))
int place(int lane, int e) {
  const int held = lane + LANES * e;
  return PLACE_BIT(0) | PLACE_BIT(1) | PLACE_BIT(2) | PLACE_BIT(3) | PLACE_BIT(4) | PLACE_BIT(5) | PLACE_BIT(6) | PLACE_BIT(7);
}
#endif
#endif
#ifdef ROWS
#define IN_B(inputs, k, n) (FILTER_ROWS != 0 ? (k) * N + (n) : (n) * (inputs) + (k))
#else
#define IN_B(inputs, k, n) ((n) * (inputs) + (k))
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
#define STEP(c, from_a, at_a, stride, from_b, at_b) STEP_OF(K, c, from_a, at_a, stride, from_b, at_b)
#define STEP_OF(inputs, c, from_a, at_a, stride, from_b, at_b)                                                                                            \
  {                                                                                                                                                       \
    const int a_ = (at_a), b_ = (at_b);                                                                                                                   \
    [loop] for (int e_ = 0; e_ < HELD; ++e_) {                                                                                                            \
      const int q_ = place(lane, e_);                                                                                                                     \
      float s_ = 0;                                                                                                                                       \
      [ForceUnroll] for (int k_ = 0; k_ < inputs; ++k_) s_ += float(from_a[a_ + q_ / N * (stride) + k_]) * float(from_b[b_ + IN_B(inputs, k_, q_ % N)]);          \
      c.v[e_] += Sum(s_);                                                                                                                                 \
    }                                                                                                                                                     \
  }
#else
using linalg;
typealias FactorA = CoopMat<half, MemoryScope.Subgroup, M, K, CoopMatMatrixUse.MatrixA>;
typealias FactorB = CoopMat<half, MemoryScope.Subgroup, K, N, CoopMatMatrixUse.MatrixB>;
typealias Sums = CoopMat<Sum, MemoryScope.Subgroup, M, N, CoopMatMatrixUse.MatrixAccumulator>;
// A constant: the compiler of a driver with steps of 64 x 64 crashes when a loop adds to zeros that are made at run time
#define ZEROS(Matrix) spirv_asm { result:$$Matrix = OpConstantNull }
Sums no_sums() { return ZEROS(Sums); }
// Loads say that they are aligned to 16 bytes, so that a row comes in two pieces instead of sixteen
#define LOAD_A(from, at, stride) FactorA.Load<CoopMatMatrixLayout.RowMajor>(from, uint(at), uint(stride))
#ifdef ROWS
typealias InputsA<let inputs : int> = CoopMat<half, MemoryScope.Subgroup, M, inputs, CoopMatMatrixUse.MatrixA>;
typealias InputsB<let inputs : int> = CoopMat<half, MemoryScope.Subgroup, inputs, N, CoopMatMatrixUse.MatrixB>;
InputsB<inputs> load_b<let inputs : int>(StructuredBuffer<half> from, int at) {
  if (FILTER_ROWS != 0) return InputsB<inputs>.Load<CoopMatMatrixLayout.RowMajor>(from, uint(at), uint(N));
  return InputsB<inputs>.Load<CoopMatMatrixLayout.ColumnMajor>(from, uint(at), uint(inputs));
}
#define LOAD_B(from, at) load_b<K>(from, at)
#else
#define LOAD_B(from, at) FactorB.Load<CoopMatMatrixLayout.ColumnMajor>(from, uint(at), uint(K))
#endif
#define MULTIPLY_ADD(a_, b_, c_) coopMatMulAdd<Sum, false>(a_, b_, c_)
#define STEP(c, from_a, at_a, stride, from_b, at_b) c = MULTIPLY_ADD(LOAD_A(from_a, at_a, stride), LOAD_B(from_b, at_b), c);
#endif
