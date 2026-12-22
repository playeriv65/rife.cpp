// Writes which sums of a matrix step the lanes of a wave hold: o[lane + LANES e] = row N + column. The host turns it into PLACES (matrix.slang).
#include "common.slang"
static const int PLACES = 0;
#include "matrix.slang"
BIND(0) StructuredBuffer<float> numbers;
BIND(1) RWStructuredBuffer<int> o;

[shader("compute")]
[numthreads(LANES, 1, 1)]
void main() {
  const Sums c = Sums.Load<CoopMatMatrixLayout.RowMajor>(numbers, 0u, uint(N));
  [loop] for (int e = 0; e < HELD; ++e) o[int(WaveGetLaneIndex()) + LANES * e] = int(c.GetLength()) == HELD ? int(c[e]) : -1;
}
