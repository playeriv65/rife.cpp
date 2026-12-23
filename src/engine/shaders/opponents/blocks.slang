// The blocks of the field that are computed: those around the part of the picture that is wanted. What lies outside is of other frames, so nobody reads it
bool beyond(int2 block) { return any(block < a.begin) || any(block >= a.end); }
int number(int2 block) { return block.y * a.columns + block.x; }
int nearest(int2 block) { return number(clamp(block, a.begin, a.end - 1)); }
