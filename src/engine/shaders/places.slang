// Writes which sums of a matrix step the lanes of a wave hold: o[lane + LANES e] = row N + column. The host turns it into PLACES (matrix.slang).
// ROWS: whether the lanes hold A and the sums as the kernels with that define want it, for every lane: 0 no, 1 with FILTER_ROWS, 2 without. Behind that the four
// places of every lane in the filter of a step 16 x 8 x 16, input * 8 + output (shared_filter in weights.cpp), and which of its values in A is the first of its
// second pixel (SECOND in conv_shared.slang), 0: another order.
#include "common.slang"
static const int PLACES = 0, FILTER_ROWS = 1;
#include "matrix.slang"
BIND(0) StructuredBuffer<float> numbers;
BIND(1) RWStructuredBuffer<int> o;
#ifdef ROWS
BIND(2) StructuredBuffer<half> numbers16;  // the same numbers
#endif

[shader("compute")]
[numthreads(LANES, 1, 1)]
void main() {
#ifdef ROWS
  typealias Sums8 = CoopMat<Sum, MemoryScope.Subgroup, M, 8, CoopMatMatrixUse.MatrixAccumulator>;
  const Sums c = Sums.Load<CoopMatMatrixLayout.RowMajor>(numbers, 0u, 16u);
  const Sums8 d = Sums8.Load<CoopMatMatrixLayout.RowMajor>(numbers, 0u, 8u);
  const FactorA p = FactorA.Load<CoopMatMatrixLayout.RowMajor>(numbers16, 0u, 16u);
  const FactorB q = LOAD_B(numbers16, 0);
  const int lane = int(WaveGetLaneIndex());
  // By columns: the kernels leave B to the driver; that a lane has two inputs of one output is what tells how to store the filter
  bool rows = int(c.GetLength()) == 8, columns = int(d.GetLength()) == 4 && int(q[1]) == int(q[0]) + 16;
  if (rows)
    UNROLL for (int e = 0; e < 8; ++e) rows = rows && int(c[e]) == place(lane, e) && int(p[e]) == place(lane, e) && int(q[e]) == place(lane, e);
  if (int(d.GetLength()) == 4)
    UNROLL for (int e = 0; e < 4; ++e) {
      const bool right = int(d[e]) == ((lane >> 2) + (e >> 1) * 8) * 8 + (lane & 3) * 2 + (e & 1);
      rows = rows && right;
      columns = columns && right;
    }
  o[lane] = rows ? 1 : columns ? 2 : 0;
  typealias Filter = CoopMat<half, MemoryScope.Subgroup, 16, 8, CoopMatMatrixUse.MatrixB>;
  const Filter f = Filter.Load<CoopMatMatrixLayout.RowMajor>(numbers16, 0u, 8u);
  UNROLL for (int e = 0; e < 4; ++e) o[LANES + lane * 4 + e] = int(f[e]);
  bool second = true, fourth = true;
  UNROLL for (int e = 0; e < 8; ++e) {
    second = second && int(p[e]) == place(lane, e);
    fourth = fourth && int(p[e]) == place(lane, (e & 1) + (e >> 2) * 2 + (e >> 1 & 1) * 4);
  }
  o[LANES * 5 + lane] = second ? 2 : fourth ? 4 : 0;
#else
  const Sums c = Sums.Load<CoopMatMatrixLayout.RowMajor>(numbers, 0u, uint(N));
  [loop] for (int e = 0; e < HELD; ++e) o[int(WaveGetLaneIndex()) + LANES * e] = int(c.GetLength()) == HELD ? int(c[e]) : -1;
#endif
}
