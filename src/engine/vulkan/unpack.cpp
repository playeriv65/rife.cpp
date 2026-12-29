// Reads the one kind of file that CMake writes for data like the kernels: one stream with one block, LZMA2 alone, no part stored as it is. The formats:
// https://tukaani.org/xz/xz-file-format.txt and the "LZMA specification" of the LZMA SDK (public domain). Its checksum is not looked at: it is a part of the
// library
#include "unpack.h"

#include <algorithm>
#include <stdexcept>

namespace {

struct Chance {            // that the next bit is 0
  int16_t above_half = 0;  // of 2048
};
struct Lengths {
  Chance longer[2], low[16][8], middle[16][8], high[256];
};
struct Chances {
  Chance match[12][16], repeated[12], older[3][12], several[12][16], slot[4][64], distance[115], align[16], literal[16][0x300];
  Lengths fresh, again;
};

struct Lzma {
  uint8_t* out;
  size_t at = 0;
  const uint8_t* in = nullptr;
  uint32_t range = 0, code = 0, back[4] = {};  // back: the last distances, less 1
  int lc = 0, lp = 0, pb = 0, state = 0;
  Chances chances = {};

  void fill() {
    if (range < 1u << 24) range <<= 8, code = code << 8 | *in++;
  }
  int bit(Chance& c) {
    fill();
    const int zero = 1024 + c.above_half;
    const uint32_t part = (range >> 11) * zero;
    const bool one = code >= part;
    range = one ? range - part : part, code -= one ? part : 0;
    c.above_half = static_cast<int16_t>(c.above_half + (one ? -(zero >> 5) : (2048 - zero) >> 5));
    return one;
  }
  int tree(Chance* c, int bits, bool lowest_first = false) {
    int n = 1, turned = 0;
    for (int i = 0; i < bits; ++i) n = 2 * n + bit(c[n]), turned |= (n & 1) << i;
    return lowest_first ? turned : n - (1 << bits);
  }
  int length(Lengths& l, size_t place) {
    if (!bit(l.longer[0])) return 2 + tree(l.low[place], 3);
    return bit(l.longer[1]) ? 18 + tree(l.high, 8) : 10 + tree(l.middle[place], 3);
  }
  uint32_t distance(int length) {
    const int slot = tree(chances.slot[std::min(length - 2, 3)], 6), bits = slot / 2 - 1;
    if (slot < 4) return static_cast<uint32_t>(slot);
    uint32_t far = 2 | (slot & 1);
    if (slot < 14) return (far << bits) + tree(chances.distance + (far << bits) - slot, bits, true);
    for (int i = 4; i < bits; ++i) {
      fill();
      range >>= 1;
      const bool one = code >= range;
      far = 2 * far + one, code -= one ? range : 0;
    }
    return (far << 4) + tree(chances.align, 4, true);
  }
  void literal() {
    Chance* const c = chances.literal[((at & ((1u << lp) - 1)) << lc) + ((at ? out[at - 1] : 0) >> (8 - lc))];
    int n = 1;
    if (state >= 7)  // behind a match: the byte that would have continued it says something about this one
      for (int other = out[at - back[0] - 1], same = 1; same && n < 256; other <<= 1) {
        const int theirs = other >> 7 & 1;
        n = 2 * n + bit(c[(1 + theirs) * 256 + n]), same = (n & 1) == theirs;
      }
    while (n < 256) n = 2 * n + bit(c[n]);
    out[at++] = static_cast<uint8_t>(n);
    state = state < 4 ? 0 : state < 10 ? state - 3 : state - 6;
  }
  void step() {
    const size_t place = at & ((1u << pb) - 1);
    if (!bit(chances.match[state][place])) return literal();
    const bool early = state < 7;
    int bytes = 1, which = 0;
    if (!bit(chances.repeated[state])) {
      std::copy_backward(back, back + 3, back + 4);
      bytes = length(chances.fresh, place), back[0] = distance(bytes), state = early ? 7 : 10;
    } else {
      while (which < 3 && bit(chances.older[which][state])) ++which;
      std::rotate(back, back + which, back + which + 1);
      const bool several = which || bit(chances.several[state][place]);
      if (several) bytes = length(chances.again, place);
      state = (early ? 8 : 11) + (early && !several);
    }
    for (; bytes; --bytes, ++at) out[at] = out[at - back[0] - 1];
  }
};

}  // namespace

std::vector<uint32_t> unpacked(const uint8_t* xz, size_t size, size_t words) {
  std::vector<uint32_t> all(words);
  Lzma lzma{reinterpret_cast<uint8_t*>(all.data())};
  const uint8_t *in = xz + 12, *const end = xz + size;  // behind the head of the stream, then behind that of the block
  for (in += (in[0] + 1) * 4; in < end && *in >= 0x80;) {
    const int kind = in[0];
    const size_t until = lzma.at + ((kind & 31) << 16 | in[1] << 8 | in[2]) + 1, packed = (in[3] << 8 | in[4]) + 1;
    if (until > 4 * words) break;
    in += 5;
    if (kind >= 0xc0) lzma.lc = *in % 9, lzma.lp = *in / 9 % 5, lzma.pb = *in / 45, ++in;
    if (kind >= 0xa0) lzma.chances = {}, lzma.state = 0, std::fill_n(lzma.back, 4, 0);
    lzma.in = in + 5, lzma.range = ~0u, lzma.code = static_cast<uint32_t>(in[1]) << 24 | in[2] << 16 | in[3] << 8 | in[4];
    while (lzma.at < until) lzma.step();
    in += packed;
  }
  if (lzma.at != 4 * words || in >= end || *in) throw std::runtime_error("the kernels in the library are damaged");
  return all;
}
