// The layers that conv.cu and encoder.cu compute, and how a convolution is cut into groups
#include <cstring>

#include "../vulkan/network.h"
#include "kernel_args.h"

namespace {

// at(output channel, tap, input channel) in the order of kernel_args.h, as a whole number of times `waves` parts
template <class At>
std::vector<uint16_t> filter_of(int outputs, int taps, int groups, int waves, const At& at) {
  const int steps = taps * groups;
  std::vector<uint16_t> f;
  for (int n = 0; n < outputs; n += 8)
    for (int p = 0; p < tiles(steps, 4 * waves) * waves; ++p)
      for (int o = n; o < n + 8; ++o)
        for (int s = 4 * p; s < 4 * p + 4; ++s)
          for (int i = 0; i < 8; ++i) f.push_back(s < steps && o < outputs ? at(o, s / groups, s % groups * 8 + i) : 0);
  return f;
}

}  // namespace

void Network::tensor(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out,
                     const Rows& r, const std::vector<int>& off, int k) {
  const Device& d = vk.d;
  const Layer layer = weights.layer(name);
  const int outputs = static_cast<int>(r.size()), nine = off.size() == 9 ? 9 : 4;
  CudaConvArgs a = {};
  a.h = in.h, a.w = in.w, a.per_row = 1.f / static_cast<float>(in.w);
  a.pitch = in.pitch, a.base = in.base, a.plane = in.plane, a.channels = in.channels, a.groups = in.channels / 8;
  a.steps = nine * a.groups, a.dilation = nine == 9 ? off[5] : 1;

  // Tiles of output channels per wave, waves that share the steps of a tile, tiles of pixels per group: measured on a Quadro RTX
  // 6000 and an L40S, by the tiles that there are for every multiprocessor
  const int channel_tiles = ::tiles(outputs, 8), same_taps = mode == "last" ? 8 : mode == "flow" ? 4 : channel_tiles;
  const int pixel_tiles = ::tiles(a.h * a.w, kTile), load = pixel_tiles * channel_tiles / d.units;
  std::array<int, 3> cut = load < 1    ? std::array{1, 8, 1}
                           : load < 3  ? std::array{2, 8, 1}
                           : load < 12 ? std::array{2, 4, 2}
                           : load < 20 ? std::array{2, 2, 2}
                           : load < 45 ? std::array{4, 2, 2}
                                       : std::array{4, 1, 2};
  if (given[0]) cut = given;
  while (channel_tiles % cut[0] || same_taps % cut[0]) --cut[0];
  a.rounds = ::tiles(a.steps, 4 * cut[1]);

  const Buf& filter = weights.get<uint16_t>(name + ".t" + std::to_string(outputs) + " " + std::to_string(cut[1]), [&] {
    return filter_of(outputs, nine, a.groups, cut[1], [&](int out, int tap, int in) { return layer.at(r[out], tap, in); });
  });
  const Buf& bias = weights.get<float>(name + ".b" + std::to_string(outputs), [&] { return biases(layer, r, 8); });
  a.x = in.buf.address, a.filter = filter.address, a.bias = bias.address;
  if (out) {
    a.out = out->buf.address, a.obase = out->base, a.opitch = out->pitch, a.oplane = out->parity ? out->plane : 0, a.ochannels = out->channels;
  } else {
    const auto values = [](size_t bytes) { return static_cast<int>(bytes / 2); };
    a.out = level[k].address, a.flow = values(flow[k].at), a.mask = values(mask[k].at);
    if (mode == "last") a.features[0] = values(g[k][0].at), a.features[1] = values(g[k][1].at);
    a.level_pitch = values(flow[k].pitch), a.mask_pitch = values(mask[k].pitch);
  }
  std::string kernel = "conv_" + mode;
  for (const int n : cut) kernel += "_" + std::to_string(n);
  const int lanes = 32 * cut[1] * cut[2];
  p.push_back(vk.launch(Kernel(kernel, {lanes, cut[0], cut[1], cut[2]}, lanes), role, {}, a, ::tiles(pixel_tiles, cut[2]), channel_tiles / cut[0]));
}

void Network::tensor_features(Program& p, int slot) {
  CudaRgbEncoderArgs a = {};
  a.out = slots[slot].features_memory.address;
  a.h = H / 2, a.w = W / 2, a.pitch = static_cast<int>(slots[slot].features.pitch / 2), a.stride = weights.model.feature_stride;
  a.filter = weights
                 .get<uint16_t>("encoder.t",
                                [&] {
                                  std::vector<uint16_t> f;
                                  for (int i = 1; i < 4; ++i) {
                                    const Layer l = weights.layer("encoder." + std::to_string(i));
                                    const std::vector<uint16_t> g =
                                        filter_of(16, 10, 2, 1, [&](int out, int tap, int in) -> uint16_t { return tap < 9 ? l.at3x3(out, tap, in) : 0; });
                                    f.insert(f.end(), g.begin(), g.end());
                                  }
                                  return f;
                                })
                 .address;
  const std::vector<float> cnn0 = uniform(weights.layer("encoder.0"), rows(0, 16));
  const int colours = rgb() ? 4 : 1;  // the fourth one is zero. [tap][4 output channels][colour][output channel]
  float (*const to[])[16] = {a.cnn0, a.green, a.blue};
  for (int i = 0; i < 9 * 4 * colours; ++i)
    if (i % colours < 3) std::copy_n(&cnn0[4 * i], 4, &to[i % colours][i / colours / 4][i / colours % 4 * 4]);
  std::copy_n(&cnn0[cnn0.size() - 16], 16, a.bias[0]);
  for (int i = 1; i < 4; ++i) {
    const std::vector<float> b = biases(weights.layer("encoder." + std::to_string(i)), rows(0, 16), 16);
    std::copy(b.begin(), b.end(), a.bias[i]);
  }
  const auto add = [&](const auto& args) {
    p.push_back(vk.launch(Kernel(of_input("encoder"), {}, 32 * kEncoderWaves), "encoder", {tex(slots[slot].luma, Vulkan::NEAREST_BORDER)}, args,
                          ::tiles(a.w, kEncoderTile[1]), ::tiles(a.h, kEncoderTile[0])));
  };
  rgb() ? add(a) : add(static_cast<const CudaEncoderArgs&>(a));
}
