// The virtual GPU can expose the Apple2 budget even on a Mac with Apple7.
#include "../src/engine/metal/groups.h"

constexpr bool metal_groups() {
  constexpr MetalLimits phone{32768, 1024}, low{16352, 512};
  MetalGroup encoder{MetalGroup::Encoder, 256, 1, 1};
  constexpr size_t large = MetalEncoderTile<ENCODER_ROWS, ENCODER_COLUMNS>::bytes;
  constexpr size_t small = MetalEncoderTile<ENCODER_SMALL_ROWS, ENCODER_SMALL_COLUMNS>::bytes;
  if (!encoder.fits(phone, large) || encoder.fits(low, large) || !encoder.reduce(low, large) || !encoder.small || !encoder.fits(low, small)) return false;
  if (!encoder.reduce({16352, 128}, small) || encoder.x != 128) return false;
  MetalGroup head{MetalGroup::Head, 16, 16, 1};
  if (head.fits(low, 18432) || !head.reduce(low, 18432) || !head.fits(low, 9216) || head.y != 8) return false;
  MetalGroup conv{MetalGroup::Conv, 256, 1, 1, 4, 8, 4};
  if (!conv.fits(phone, 0) || conv.fits(phone, 16)) return false;
  for (int i = 0; i < 2; ++i)
    if (conv.fits(low, 0) || !conv.reduce(low, 0)) return false;
  if (!conv.fits(low, 0) || conv.pixels * conv.more != 4 || conv.sharing != 8) return false;
  if (!conv.reduce({16352, 128}, 0) || conv.sharing != 4 || conv.x != 128) return false;
  MetalGroup fixed{MetalGroup::Fixed, 16, 8, 1};
  return fixed.fits(low, 14016) && !fixed.fits({16352, 64}, 0) && !fixed.reduce({16352, 64}, 0);
}
static_assert(metal_groups());
