// Writes which sums of a matrix step the lanes of a wave hold: o[lane + LANES e] = row N + column. The host turns it into PLACES (matrix.slang).
// ROWS: whether the lanes hold A and the sums as the kernels with that define want it, for every lane: 0 no, 1 with FILTER_ROWS, 2 without. Behind that the four
// places of every lane in the filter of a step 16 x 8 x 16, input * 8 + output (shared_filter in weights.cpp), and which of its values in A is the first of its
// second pixel (SECOND in conv_shared.slang), 0: another order.
#include "common.slang"
static const int PLACES = 0, FILTER_ROWS = 1;
#include "matrix.slang"
BIND(0) StructuredBuffer<Sum> numbers;
BIND(1) RWStructuredBuffer<int> o;
#ifdef ROWS
BIND(2) StructuredBuffer<half> numbers16;  // the same numbers
#endif

[shader("compute")]
[numthreads(LANES, 1, 1)]
void main(uint index : SV_GroupIndex) {
#ifdef ROWS
  typealias Sums8 = CoopMat<Sum, MemoryScope.Subgroup, M, 8, CoopMatMatrixUse.MatrixAccumulator>;
  const Sums c = Sums.Load<CoopMatMatrixLayout.RowMajor>(numbers, 0u, 16u);
  const Sums8 d = Sums8.Load<CoopMatMatrixLayout.RowMajor>(numbers, 0u, 8u);
  const FactorA p = FactorA.Load<CoopMatMatrixLayout.RowMajor>(numbers16, 0u, 16u);
  const FactorB q = LOAD_B(numbers16, 0);
  const int lane = int(WaveGetLaneIndex());
  typealias Filter = CoopMat<half, MemoryScope.Subgroup, 16, 8, CoopMatMatrixUse.MatrixB>;
  const Filter f = Filter.Load<CoopMatMatrixLayout.RowMajor>(numbers16, 0u, 8u);
  if (c.GetLength() != 8 || d.GetLength() != 4 || p.GetLength() != 8 || q.GetLength() != 8 || f.GetLength() != 4) {
    o[lane] = 0;
    return;
  }
  // Extract every matrix element before any lane-dependent condition.
  bool rows = true, columns = int(q[1]) == int(q[0]) + 16, second = true, fourth = true;
  UNROLL for (int e = 0; e < 8; ++e) {
    const int a = int(p[e]), b = int(q[e]), sum = int(c[e]), expected = place(lane, e);
    rows = rows && sum == expected && a == expected && b == expected;
    second = second && a == expected;
    fourth = fourth && a == place(lane, (e & 1) + (e >> 2) * 2 + (e >> 1 & 1) * 4);
  }
  UNROLL for (int e = 0; e < 4; ++e) {
    const bool right = int(d[e]) == ((lane >> 2) + (e >> 1) * 8) * 8 + (lane & 3) * 2 + (e & 1);
    rows = rows && right;
    columns = columns && right;
    o[LANES + lane * 4 + e] = int(f[e]);
  }
  o[lane] = rows ? 1 : columns ? 2 : 0;
  o[LANES * 5 + lane] = second ? 2 : fourth ? 4 : 0;
#else
  const Sums c = Sums.Load<CoopMatMatrixLayout.RowMajor>(numbers, 0u, uint(N));
#ifdef CHECK_INT8
  typealias Totals = CoopMat<int, MemoryScope.Subgroup, M, N, CoopMatMatrixUse.MatrixAccumulator>;
  const Totals totals = Totals(c);
  if (totals.GetLength() != HELD) {
    o[index] = -1;
    return;
  }
#endif
  if (c.GetLength() != HELD) {
    o[index] = -1;
    return;
  }
  [loop] for (int e = 0; e < HELD; ++e) {
    int value = int(c[e]);
#ifdef CHECK_INT8
    const int sum = totals[e];
    if (sum != value) value = -1;
#endif
#if M == 64
    o[int(index) * N + e] = value;
#else
    o[int(WaveGetLaneIndex()) + LANES * e] = value;
#endif
  }
#endif
}
