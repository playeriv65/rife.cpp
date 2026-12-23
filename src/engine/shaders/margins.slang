// Zeroes the margins of a conv map in on-chip memory, whose content is undefined at the start of a frame.
#include "common.slang"
ARGS(MarginArgs, 1);
BIND(0) RWStructuredBuffer<uint4> o;

[shader("compute")]
[numthreads(256, 1, 1)]
void main(uint3 id : SV_DispatchThreadID) {
  const int i = int(id.x), cells = a.plane * a.planes;
  if (i >= cells) return;
  const int p = i % a.plane - a.base, y = p / a.pitch, x = p - y * a.pitch;
  if (p >= 0 && y < a.h && x < a.w) return;
  [loop] for (int c = 0; c < a.channels / 8; ++c) o[(i * a.ps + c * a.next) / 8] = uint4(0);
}
