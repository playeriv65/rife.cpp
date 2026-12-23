// A block of a field in 32 bits: the vector in quarter pixels of the frame, 12 bits each, and what shows the block: 0 both frames, 1 only the earlier one,
// 2 only the later one
static const int B = 8;  // pixels of the frame per block and side

uint packed(float2 v, int kind = 0) {
  const int2 q = int2(round(clamp(v, float2(-511), float2(511)) * 4.0));
  return uint(q.x & 4095) | uint(q.y & 4095) << 12 | uint(kind) << 24;
}
float2 vector(uint p) { return float2(int(p << 20) >> 20, int(p << 8) >> 20) * 0.25; }
int kind(uint p) { return int(p >> 24); }
float l1(float2 v) { return abs(v.x) + abs(v.y); }
// Smoothness: 0.1 grey levels per pixel of difference to a neighbour, which counts for 32 at most
float apart(float2 v, float2 neighbour) { return 0.1 * min(l1(v - neighbour), 32.0); }
