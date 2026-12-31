// One group per output, before another output overwrites it. Repeated command buffers
// share a cursor so every repetition leaves its own samples until the fence.
#include "common.slang"
BIND(0) StructuredBuffer<uint> picture;
BIND(1) StructuredBuffer<uint> positions;
BIND(2) RWStructuredBuffer<uint> samples;
groupshared uint frame;
[shader("compute")]
[numthreads(128, 1, 1)]
void main(uint lane : SV_GroupIndex) {
  if (lane == 0) {
    frame = samples[0];
    samples[0] = frame + 1;
  }
  GroupMemoryBarrierWithGroupSync();
  if (frame < 40)
    for (uint i = lane; i < 384; i += 128)
      samples[1 + frame * 384 + i] = picture[positions[i]];
}
