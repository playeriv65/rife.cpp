// The layers that conv.metal and encoder.metal compute, and how a convolution is cut into groups
#include <algorithm>

#include "../vulkan/network.h"
#include "kernel_args.h"

namespace {

// at(output channel, tap, input channel) in the order of kernel_args.h
template <class At>
std::vector<uint16_t> filter_of(int outputs, int taps, int groups, const At& at) {
  std::vector<uint16_t> f;
  for (int n = 0; n < outputs; n += 8)
    for (int s = 0; s < taps * groups; ++s)
      for (int i = 0; i < 8; ++i)
        for (int o = n; o < n + 8; ++o) f.push_back(o < outputs ? at(o, s / groups, s % groups * 8 + i) : 0);
  return f;
}

}  // namespace

void Network::tensor(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out,
                     const Rows& r, const std::vector<int>& off, int k) {
  const Layer layer = weights.layer(name);
  const int outputs = static_cast<int>(r.size()), taps = off.size() == 9 ? 9 : 4;
  MetalConvArgs a = {};
  std::copy(off.begin(), off.end(), a.off);
  a.h = in.h, a.w = in.w, a.per_row = 1.f / static_cast<float>(in.w);
  a.pitch = in.pitch, a.base = in.base, a.channels = in.channels, a.groups = in.channels / 8, a.steps = taps * a.groups;

  // Tiles of output channels per SIMD-group, SIMD-groups that share the steps of a tile, and its pixels in 8s. The matrices are loaded once for all tiles, so
  // large ones are the best, until too few are left to keep every core busy
  const int channel_tiles = ::tiles(outputs, 8), same_taps = mode == "last" ? 8 : mode == "flow" ? 4 : channel_tiles;
  Cuts::Cut cut = given;
  if (!cut[0]) {
    cut = {4, 1, 4};
    const auto busy = [&] { return ::tiles(a.h * a.w, 8 * cut[2]) * ::tiles(channel_tiles, cut[0]) * cut[1] >= vk.d.busy; };
    while (!busy() && cut[1] < 8) cut[1] *= 2;
    if (!busy()) cut[0] = 2;
    if (!busy()) cut[2] = 2;
  }
  while (channel_tiles % cut[0] || same_taps % cut[0]) --cut[0];

  const Buf& filter = weights.get<uint16_t>(name + ".t" + std::to_string(outputs),
                                            [&] { return filter_of(outputs, taps, a.groups, [&](int o, int tap, int i) { return layer.at(r[o], tap, i); }); });
  const Buf& bias = weights.get<float>(name + ".b" + std::to_string(outputs), [&] { return biases(layer, r, 8); });
  if (out) {
    a.obase = out->base, a.opitch = out->pitch, a.oplane = out->parity ? out->plane : 0, a.ochannels = out->channels;
  } else {
    const auto values = [](size_t bytes) { return static_cast<int>(bytes / 2); };
    a.flow = values(flow[k].at), a.mask = values(mask[k].at);
    if (mode == "last") a.features[0] = values(g[k][0].at), a.features[1] = values(g[k][1].at);
    a.level_pitch = values(flow[k].pitch), a.mask_pitch = values(mask[k].pitch);
  }
  const std::map<std::string, int> modes = {{"lrelu", 0}, {"res", 1}, {"last", 2}, {"flow", 3}, {"cell", 4}};
  const int together = std::max(4 / cut[1], 1), lanes = 32 * cut[1] * together;  // tiles of pixels per group
  const int shared = cut[1] > 1 ? lanes * cut[0] * cut[2] * 2 * 4 : 0;           // bytes, two fp32 per lane and matrix
  p.push_back(vk.launch(Kernel("conv", {shared, modes.at(mode), cut[0], cut[1], cut[2]}, lanes), role, {in.buf, filter, bias, out ? out->buf : level[k]}, a,
                        ::tiles(::tiles(a.h * a.w, 8 * cut[2]), together), channel_tiles / cut[0]));
}

void Network::tensor_features(Program& p, int slot) {
  MetalEncoderArgs a = {};
  a.h = H / 2, a.w = W / 2, a.pitch = static_cast<int>(slots[slot].features.pitch / 2), a.stride = weights.model.feature_stride;
  const Buf& filter = weights.get<uint16_t>("encoder.t", [&] {
    std::vector<uint16_t> f;
    for (int i = 1; i < 4; ++i) {
      const Layer l = weights.layer("encoder." + std::to_string(i));
      const std::vector<uint16_t> g = filter_of(16, 9, 2, [&](int o, int tap, int in) { return l.at3x3(o, tap, in); });
      f.insert(f.end(), g.begin(), g.end());
    }
    return f;
  });
  const std::vector<float> cnn0 = uniform(weights.layer("encoder.0"), rows(0, 16));
  std::copy(cnn0.begin(), cnn0.end() - 16, a.cnn0);
  std::copy(cnn0.end() - 16, cnn0.end(), a.bias[0]);
  for (int i = 1; i < 4; ++i) {
    const std::vector<float> b = biases(weights.layer("encoder." + std::to_string(i)), rows(0, 16), 16);
    std::copy(b.begin(), b.end(), a.bias[i]);
  }
  constexpr int kSimds = 8;
  p.push_back(vk.launch(Kernel("encoder", {0, 0, 0, 0, 0, rgb() ? 4 : 1}, 32 * kSimds), "encoder",
                        {filter, slots[slot].features_memory, tex(slots[slot].luma, Vulkan::NEAREST)}, a, ::tiles(a.w, ENCODER_COLUMNS),
                        ::tiles(a.h, ENCODER_ROWS)));
}
