#include "network.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstring>

#include "../../core/failure.h"

using kernel_arguments::EncoderArgs;
using kernel_arguments::float2;
using kernel_arguments::HeadArgs;
using kernel_arguments::InputArgs;
using kernel_arguments::LastArgs;
using kernel_arguments::MarginArgs;
using kernel_arguments::OutputArgs;
using kernel_arguments::PlaneArgs;
using kernel_arguments::ReduceArgs;

namespace {

// Tiling, timed on the phone. Rows per strip of layers whose launches read the same map (strips): Encoder, entry.1, ResConvs and `last` of the
// full-resolution block. WAVES: a matrix layer with fewer waves is split (conv.slang); that GPU has 12 compute units.
constexpr int STRIP_ENC = 96, STRIP_CONV1 = 16, STRIP_RES = 32, STRIP_LAST = 32, WAVES = 48;
constexpr bool ROWS = true;                            // images in rows of texels (Vulkan::image)
constexpr int kPlainChannels = 8;                      // output channels per lane of plain.slang
constexpr int kEncoderTileH = 12, kEncoderTileW = 22;  // of encoder.slang

uint32_t groups(int n, int size) { return static_cast<uint32_t>((n + size - 1) / size); }
std::string at(int k) { return "block." + std::to_string(k) + "."; }
std::string block(int k, const char* what) { return "block " + std::to_string(k) + " " + what; }

// Launches of one layer that read the same map and write different channels or pixels: strip by strip, so that they find it in the cache. They do
// not depend on each other. make(launch, first row, rows)
template <class F>
void strips(Program& p, int rows, int strip, int launches, F make) {
  strip = (strip + 7) / 8 * 8;
  for (int y = 0; y < rows; y += strip)
    for (int l = 0; l < launches; ++l) {
      p.push_back(make(l, y, std::min(strip, rows - y)));
      p.back().parallel = true;
    }
  p.back().parallel = false;
}

template <class Map>
std::vector<int> stride2(const Map& in) {  // taps of a 3x3 stride-2 convolution with padding 1 in a map split by parity
  std::vector<int> off;
  for (int r = 0; r < 3; ++r)
    for (int s = 0; s < 3; ++s) off.push_back(((r != 1) * 2 + (s != 1)) * in.plane - (r == 0) * in.pitch - (s == 0));
  return off;
}
template <class Map>
std::vector<int> taps(const Map& x, int dilation) {
  std::vector<int> off;
  for (int t = 0; t < 9; ++t) off.push_back(x.tap(dilation * (t / 3 - 1), dilation * (t % 3 - 1)));
  return off;
}
template <class Map>
std::vector<int> parity_taps(const Map& x) {  // of a `last`
  std::vector<int> off;
  for (int par = 0; par < 4; ++par)
    for (int t = 0; t < 4; ++t) off.push_back(x.tap((par >> 1) + (t >> 1) - 1, (par & 1) + (t & 1) - 1));
  return off;
}

int half_at(size_t bytes) { return static_cast<int>(bytes / 2); }  // in fp16 values

}  // namespace

// ------------------------------------------------------------------------------------------------------------ frames

Frames::Frames(Vulkan& vk, const rife_video& v) : video(v), words(0), bytes(0) {
  const int sample = v.bits > 8 ? 2 : 1;
  const VkFormat format = sample == 1 ? VK_FORMAT_R8_UNORM : VK_FORMAT_R16_UNORM;
  codes = static_cast<float>((1 << v.bits) - 1), gain = static_cast<float>((1 << 8 * sample) - 1) / codes;
  cubic = vk.filters(format, Vulkan::CUBIC);
  if (!vk.filters(format, Vulkan::LINEAR)) vk.refuse("it cannot filter pictures with " + std::to_string(8 * sample) + " bits per sample");
  for (int i = 0; i < 3; ++i) {
    Plane& p = plane[i];
    p.sub_x = i ? v.subsample_x : 0, p.sub_y = i ? v.subsample_y : 0;
    p.size = {(v.height + p.sub_y) >> p.sub_y, (v.width + p.sub_x) >> p.sub_x};
    p.bytes = sample, p.row_words = ::tiles(p.size.w * sample, 4), p.at = static_cast<int>(words);
    words += static_cast<size_t>(p.row_words) * p.size.h, bytes += static_cast<size_t>(p.size.w) * p.size.h * sample;
    for (auto& slot : image) slot[i] = vk.image(p.size.w, p.size.h, format, sample);
  }
  output = vk.buffer(words * 4);
}

Size picture_size(const rife_video& v, int level_lines, int limit) {
  const int shorter = std::min(v.width, v.height);
  int most = shorter;
  for (const int n : {level_lines, limit})
    if (n) most = std::min(most, n);
  const auto scaled = [&](int n) { return static_cast<int>(std::floor(static_cast<double>(n) * most / shorter + 0.5)); };
  return {scaled(v.height), scaled(v.width)};
}

// ------------------------------------------------------------------------------------------------------------ network

Network::Network(Vulkan& vulkan, PackedWeights& w, const Frames& f, Size picture, bool chip) : vk(vulkan), weights(w), frames(f), net(picture), on_chip(chip) {
  const Model& model = weights.model;
  if (model.blocks.size() > kMaxBlocks) throw Failure(RIFE_BAD_MODEL, "the kernels are written for networks of up to 5 blocks");
  for (const Block& b : model.blocks) scales.push_back(b.scale);
  for (size_t k = 0; k < scales.size(); ++k) {
    const Block& b = model.blocks[k];
    if (scales[k] == 1 && (k != 4 || b.entry != 12 || b.width != 24 || std::any_of(b.dilations.begin(), b.dilations.end(), [](int d) { return d != 1; })))
      throw Failure(RIFE_BAD_MODEL, "a block at full resolution has kernels as the fifth one, with 24 channels and no dilation");
  }
  const int multiple = model.padding();
  H = ::tiles(net.h, multiple) * multiple, W = ::tiles(net.w, multiple) * multiple;
  if (vk.d.matrix && !vk.d.lane_is_row() && !vk.d.plain) ask_places();
  const VkFormat f4 = VK_FORMAT_R16G16B16A16_SFLOAT, f1 = VK_FORMAT_R16_SFLOAT;
  for (Slot& s : slots) {
    s.luma = vk.images(W, H, {{f1, 2}}, &s.luma_memory)[0];
    s.features = vk.images(W, H, {{f4, 8}}, &s.features_memory)[0];
  }
  if (vk.d.whole_pixels())
    for (PlaneMap& m : half) m = plane_map(H / 2, W / 2, 2);
  for (size_t k = 0; k < scales.size(); ++k) {
    const int hk = H / scales[k], wk = W / scales[k];
    if (scales[k] > 1) {
      const std::vector<Img> m = vk.images(wk, hk, {{f4, 8}, {f4, 8}, {f4, 8}, {f1, 2}}, &level[k]);
      flow[k] = m[0], g[k][0] = m[1], g[k][1] = m[2], mask[k] = m[3];
      continue;
    }
    if (vk.d.whole_pixels())
      for (PlaneMap& m : quarter) m = plane_map(H / 4, W / 4, 3);
    if (packed()) {
      size_t from = 0, *chip = vk.tile_heap() ? &from : nullptr;
      for (full_rows = H / 4; chip && static_cast<size_t>(full_rows) * 4 * W * 21 / 2 > vk.tile_heap();) full_rows = (full_rows / 2 + 7) / 8 * 8;
      full[0] = vk.image(W / 2, 4 * full_rows, VK_FORMAT_R32G32B32A32_UINT, 16, ROWS, chip);
      full[1] = vk.image(W / 2, 2 * full_rows, f4, 8, ROWS, chip);
    } else {
      const std::vector<Img> m = vk.images(W, H, {{f4, 8}, {f1, 2}}, &level[k]);
      flow[k] = m[0], mask[k] = m[1];
    }
  }
}

// The full-resolution block hands its flow and mask to the output kernel packed, pixel by pixel, on chip: only for planes of the size of the picture
bool Network::packed() const { return on_chip && vk.d.whole_pixels() && frames.plane[0].size == net && frames.plane[1].size == net; }

const Program& Network::part(const std::string& key, const std::function<void(Program&)>& make) {
  auto it = parts.find(key);
  if (it != parts.end()) return it->second;
  Program p;
  make(p);
  return parts.emplace(key, std::move(p)).first->second;
}

Program Network::encode(int slot, bool full_range) {
  Program p = part("reduce " + std::to_string(slot) + (full_range ? " full" : ""), [&](Program& q) { reduce(q, slot, full_range); });
  const Program& f = part("features " + std::to_string(slot), [&](Program& q) { features(q, slot); });
  p.insert(p.end(), f.begin(), f.end());
  return p;
}

Program Network::interpolate(int i, int j, float t, int last, int chroma_location) {
  Program p;
  const Pair pair{i, j, chroma_location};
  const std::string name = std::to_string(i) + "-" + std::to_string(j) + " ", colour = " chroma " + std::to_string(chroma_location);
  const auto add = [&](const std::string& key, const std::function<void(Program&)>& make) {
    const Program& q = part(name + key, make);
    p.insert(p.end(), q.begin(), q.end());
  };
  bool done = false;
  for (int k = 0; k <= last && !done; ++k) {
    if (scales[k] == 1)
      add(at(k) + colour, [&](Program& q) { full_resolution_block(q, k, pair); }), done = true;
    else
      add(at(k) + (k == last ? "last" : ""), [&](Program& q) { coarse_block(q, k, k == last, pair); });
  }
  if (!done) add("output " + std::to_string(last) + colour, [&](Program& q) { output(q, last, pair); });
  for (Launch& l : p)
    if (l.time_at >= 0) std::memcpy(l.args.data() + l.time_at, &t, sizeof(t));
  return p;
}

// ------------------------------------------------------------------------------------------------------------ weights and maps

// Which sums of a matrix step the lanes hold, as bit positions (PLACES in matrix.slang)
void Network::ask_places() {
  const Device& d = vk.d;
  const int n = d.M * d.N;
  std::vector<float> v;
  for (int i = 0; i < n; ++i) v.push_back(static_cast<float>(i));
  const size_t bytes = static_cast<size_t>(n) * 4;
  const Buf numbers = vk.buffer(bytes), out = vk.buffer(bytes);
  vk.upload(numbers, v.data(), bytes);
  vk.run({vk.launch(Kernel("places", {}, d.lanes), "", {numbers, out}, std::vector<char>(), 1)});
  std::vector<int> held(n);
  vk.download(out, held.data(), bytes);
  uint32_t bits = 0;
  for (int i = 0; 1 << i < n; ++i)
    for (int k = 0; 1 << k < n; ++k)
      if (held[size_t{1} << i] == 1 << k) bits |= static_cast<uint32_t>(k) << 4 * i;
  for (int i = 0; i < n; ++i) {
    int q = 0;
    for (int k = 0; 1 << k < n; ++k) q |= (i >> k & 1) << (bits >> 4 * k & 15);
    if (q != held[i]) vk.refuse("its lanes hold the sums of a matrix step in an order that the kernels do not know");
  }
  vk.d.places = bits;
}

template <class T>
const Buf& PackedWeights::get(const std::string& name, const std::function<std::vector<T>()>& make) {
  Buf& p = buffers_[name];
  if (!p.b) {
    const std::vector<T> v = make();
    p = vk_.buffer(v.size() * sizeof(T));
    vk_.upload(p, v.data(), v.size() * sizeof(T));
  }
  return p;
}
Layer PackedWeights::layer(const std::string& name) const {
  if (name.size() < 5 || name.compare(name.size() - 5, 5, ".last") != 0) return Layer(model, name);
  // behind the full-resolution block comes no other block that would read its features
  return Layer(model, name, model.blocks[std::stoi(name.substr(6))].scale == 1 ? 5 : 13);
}
Bind PackedWeights::constants(const std::string& name, const std::string& part, const std::function<std::vector<float>(const Layer&)>& make) {
  return Bind::uniform(get<float>(name + part, [&] { return make(layer(name)); }));
}
Bind PackedWeights::fragment(const std::string& name, const Rows& r) {
  return get<uint16_t>(name + ".w" + std::to_string(r.size()), [&] { return fragments(layer(name), r, vk_.d.N); });
}
Bind PackedWeights::bias(const std::string& name, const Rows& r) {
  const auto make = [&] { return biases(layer(name), r, vk_.d.N); };
  if (vk_.d.lane_is_row()) return get<uint16_t>(name + ".b", [&] { return halves(make()); });
  return get<float>(name + ".b" + std::to_string(r.size()), make);
}

Network::ConvMap Network::conv_map(int hh, int ww, int channels, int margin, bool parity, size_t* chip) {  // chip: place in the on-chip memory
  ConvMap m;
  const int M = vk.d.M;
  if (parity) hh /= 2, ww /= 2;
  m.h = hh, m.w = ww, m.channels = ::tiles(channels, 16) * 16, m.margin = margin, m.parity = parity;
  m.copies = !vk.d.plain && !parity && !chip && ::tiles(hh * ww, M) * 4 < ::tiles(hh * (ww + margin) - margin, M) * 3;
  m.pitch = ww + (m.copies ? 0 : margin), m.base = margin * m.pitch + margin;
  m.plane = ::tiles(hh * m.pitch + 2 * m.base + 2 * M, 64) * 64;  // the last matrix load may start anywhere before the last pixel
  const int planes = parity ? 4 : m.copies ? 3 : 1;
  // a lane that holds a whole pixel writes its channels in one piece; else the 16 x 16 values of a step lie together
  m.ps = vk.d.whole_pixels() ? channels : 16, m.cs = vk.d.whole_pixels() ? 16 : m.plane * planes * 16;
  m.ps1 = vk.d.whole_pixels() ? channels : channels == 24 ? 8 : 16;
  channels = ::tiles(channels, 16) * 16;
  const size_t bytes = static_cast<size_t>(m.plane) * planes * channels * 2;
  m.on_chip = chip;
  m.buf = chip ? vk.tile_buffer(bytes, *chip) : vk.buffer(bytes);
  return m;
}
Network::PlaneMap Network::plane_map(int hh, int ww, int channel_groups) {
  return {vk.image((ww + 2) * channel_groups, hh + 2, VK_FORMAT_R32G32B32A32_UINT, 16, ROWS), hh, ww, ww + 2};
}
const Network::ConvMap& Network::map(const std::string& n, int hh, int ww, int channels, int margin, bool parity, size_t* chip) {
  auto it = maps.find(n);
  if (it == maps.end()) it = maps.emplace(n, conv_map(hh, ww, channels, margin, parity, chip)).first;
  return it->second;
}

// ------------------------------------------------------------------------------------------------------------ layers

// One 3x3 layer of planes.slang: launches of parts[i] output channels
void Network::plane_conv(Program& p, const std::string& kernel, const std::string& role, const std::string& name, const PlaneMap& in, const PlaneMap& out,
                         const std::vector<int>& parts, int strip) {
  strips(p, out.h, strip, static_cast<int>(parts.size()), [&](int l, int y, int rows) {
    int first = 0;
    for (int i = 0; i < l; ++i) first += parts[i];
    const PlaneArgs a = {out.h, out.w, y, in.pitch, out.pitch, first / 8};
    const Bind f = weights.constants(name, "." + std::to_string(first), [&](const Layer& x) { return uniform(x, ::rows(first, parts[l])); });
    return vk.launch(kernel + "_" + std::to_string(parts[l]), role, {tex(in.im, Vulkan::NEAREST), out.im, f}, a, groups(out.w, 16), groups(rows, 8));
  });
}

// The frame's luma, reduced to the network's picture
void Network::reduce(Program& p, int slot, bool full_range) {
  const Size shown = frames.plane[0].size;
  const auto ratio = [](int a, int b) { return static_cast<float>(a) / static_cast<float>(b); };
  ReduceArgs a = {};
  a.step = {ratio(shown.w, net.w), ratio(shown.h, net.h)}, a.size = {static_cast<float>(shown.w), static_cast<float>(shown.h)};
  // limited range: black is 16 and white 235 of 255
  a.range = full_range ? float2{frames.gain, 0} : float2{frames.gain * frames.codes / static_cast<float>(219 << (frames.video.bits - 8)), -16.f / 219};
  a.h = net.h, a.w = net.w, a.pitch = half_at(slots[slot].luma.pitch);
  const float step = std::max(a.step[0], a.step[1]);
  a.pairs = step == 1 ? 1 : static_cast<int>(std::ceil((std::ceil(step) + 1) / 2));  // an interval of this length touches ceil(step) + 1 texels at most
  const Img* planes = frames.image[slot];
  p.push_back(vk.launch(frames.video.rgb ? "reduce_rgb" : "reduce_y", "luma picture", {tex(planes[0]), tex(planes[1]), tex(planes[2]), slots[slot].luma_memory},
                        a, groups(net.w, 16), groups(net.h, 8)));
}

void Network::features(Program& p, int slot) {
  if (!vk.d.whole_pixels()) {
    const EncoderArgs a = {H / 2, W / 2, half_at(slots[slot].features.pitch)};
    const Buf& f =
        weights.get<uint16_t>("encoder.w", [&] { return encoder_filters(weights.layer("encoder.1"), weights.layer("encoder.2"), weights.layer("encoder.3")); });
    const Buf& k = weights.get<uint16_t>("encoder.b", [&] {
      const Layer first = weights.layer("encoder.0");
      std::vector<uint16_t> v;  // the first layer and its bias in fp16, the other biases in fp32
      for (int t = 0; t < 9; ++t)
        for (int n = 0; n < 16; ++n) v.push_back(first.at(n, t, 0));
      for (const uint16_t x : halves(biases(first, rows(0, 16), 16))) v.push_back(x);
      for (const char* n : {"encoder.1", "encoder.2", "encoder.3"}) {
        const std::vector<float> b = biases(weights.layer(n), rows(0, 16), 16);
        const size_t end = v.size();
        v.resize(end + 32);
        std::memcpy(&v[end], b.data(), 64);
      }
      return v;
    });
    p.push_back(vk.launch(Kernel("encoder", {static_cast<int>(vk.d.places)}, vk.d.lanes), "encoder",
                          {tex(slots[slot].luma, Vulkan::NEAREST_BORDER), slots[slot].features_memory, f, Bind::uniform(k)}, a, groups(W / 2, kEncoderTileW),
                          groups(H / 2, kEncoderTileH)));
    return;
  }
  const PlaneArgs a = {H / 2, W / 2, 0, half[0].pitch, half[0].pitch, 0};
  const uint32_t gx = groups(W / 2, 16), gy = groups(H / 2, 8);
  const Bind first = weights.constants("encoder.0", "", [](const Layer& x) { return uniform(x, rows(0, 16)); });
  p.push_back(vk.launch("enc0", "encoder", {tex(slots[slot].luma, Vulkan::NEAREST_BORDER), half[0].im, first}, a, gx, gy));
  for (int i = 0; i < 2; ++i) plane_conv(p, "enc_conv", "encoder", "encoder." + std::to_string(i + 1), half[i], half[1 - i], {8, 8}, STRIP_ENC);
  p.push_back(vk.launch("enc3", "encoder", {tex(half[0].im, Vulkan::NEAREST), slots[slot].features, weights.constants("encoder.3", "", uniform_transposed)}, a,
                        gx, gy));
}

// A layer without matrix steps (plain.slang)
void Network::plain(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out, const Rows& r,
                    ConvArgs a, int k) {
  const int CO = out ? kPlainChannels : 16;
  const Buf& f = weights.get<uint16_t>(name + ".w", [&] { return plain_filter(weights.layer(name), r, CO); });
  const Buf& b = weights.get<float>(name + ".b", [&] { return biases(weights.layer(name), r, 1); });
  std::vector<Bind> binds = {in.buf, f, b};
  if (out) {
    a.obase = out->base, a.opitch = out->pitch, a.oplane = out->parity ? out->plane : 0, a.ops = out->ps, a.ocs = out->cs;
    binds.emplace_back(out->buf);
  } else {
    const Img* to[] = {&flow[k], &g[k][0], &g[k][1]};
    for (int i = 0; i < 3; ++i) a.level_at[i] = half_at(to[i]->at);
    a.level_pitch[0] = half_at(flow[k].pitch), a.level_pitch[1] = half_at(mask[k].pitch);
    binds.emplace_back(level[k]), binds.push_back(Bind::part(level[k], mask[k].at));
  }
  p.push_back(vk.launch(Kernel("plain_" + mode + "_" + std::to_string(CO), {a.chunks}), role, binds, a, in.tiles(64), ::tiles(static_cast<int>(r.size()), CO)));
}

// One layer. rows: the output channels in the order of the kernel. out: nullptr for a `last`, which writes the maps of block k
void Network::conv(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out, const Rows& r,
                   const std::vector<int>& off, int k, int next_dilation) {
  const Device& d = vk.d;
  ConvArgs a = {};
  for (size_t i = 0; i < off.size(); ++i) a.off[i / 4][static_cast<int>(i % 4)] = off[i];
  a.h = in.h, a.w = in.w, a.pitch = in.pitch, a.inv_pitch = 1.f / static_cast<float>(in.pitch), a.base = in.base, a.ps = in.ps, a.cs = in.cs, a.ps1 = in.ps1;
  a.cout = static_cast<int>(r.size()), a.taps = out ? 9 : 4, a.chunks = in.channels / 16, a.mtiles = in.tiles(d.M), a.ntiles = ::tiles(a.cout, d.N);
  const int steps = a.taps * a.chunks, waves = a.mtiles * a.ntiles;
  a.parts = d.lane_is_row() ? std::min(steps, (WAVES + waves - 1) / waves) : 1;
  if (d.plain) return plain(p, mode, role, name, in, out, r, a, k);
  int nt = 1, group = 1;  // Tilings
  if (!d.lane_is_row()) {
    const auto it = tilings.find(role);
    const int tiles = it == tilings.end() ? 0 : it->second.first;
    const bool fits = tiles && a.ntiles % tiles == 0 && (out || tiles != 3) && (mode != "flow" || tiles != 4);
    nt = fits ? tiles : a.ntiles % 2 == 0 && waves >= 96 ? 2 : 1;
    group = fits ? it->second.second : waves / nt >= 384 ? 4 : 1;
  }
  const int target = !out ? 0 : out->parity ? 1 : out->copies ? 2 : out->pitch == in.pitch && !in.copies && !d.lane_is_row() ? 3 : 0;
  // constants that the 64-wide kernels do not use stay the same: every other set of values is one more pipeline, 3 s of compiling on a phone
  const std::vector<int> shape = d.lane_is_row() ? std::vector<int>{d.lanes, 1, 1, 0, target, 0}
                                                 : std::vector<int>{group * d.lanes, nt, a.chunks, static_cast<int>(d.places), target, out && out->ps1 == 8};
  const std::string step = "_" + std::to_string(d.M);
  const Bind f = weights.fragment(name, r), b = weights.bias(name, r);
  if (d.lane_is_row() && !sums.b) {
    const size_t bytes = size_t{4} * WAVES * 8192;
    size_t from = vk.tile_heap() - bytes - (1 << 16);
    sums = vk.tile_heap() ? vk.tile_buffer(bytes, from) : vk.buffer(bytes);  // behind the maps of the blocks
  }
  if (a.parts > 1) p.push_back(vk.launch(Kernel("conv_partial" + step, shape, d.lanes), role, {in.buf, f, sums}, a, a.mtiles, a.ntiles, a.parts));
  std::vector<Bind> binds = {in.buf, f, b, d.lane_is_row() ? Bind(sums) : b};
  if (out) {
    a.obase = out->base, a.opitch = out->pitch, a.oplane = out->parity || out->copies ? out->plane : 0, a.ocopies = out->copies ? next_dilation : 0,
    a.ops = out->ps, a.ocs = out->cs;
    binds.emplace_back(out->buf);
    if (mode == "res") binds.emplace_back(in.buf);
  } else if (d.lane_is_row()) {
    for (const Img* i : {&flow[k], &mask[k], &g[k][0], &g[k][1]}) binds.emplace_back(*i);
  } else {
    const Img* to[] = {&flow[k], &g[k][0], &g[k][1], &mask[k]};
    for (int i = 0; i < 4; ++i) a.level_at[i] = half_at(to[i]->at);
    a.level_pitch[0] = half_at(flow[k].pitch), a.level_pitch[1] = half_at(mask[k].pitch);
    binds.emplace_back(level[k]);
  }
  p.push_back(vk.launch(Kernel((a.parts > 1 ? "sum_" : "conv_") + mode + step, shape, d.lanes), role, binds, a, ::tiles(a.mtiles, group), a.ntiles / nt,
                        a.parts == 1     ? 1
                        : mode == "last" ? 4
                                         : 8));
}

// ------------------------------------------------------------------------------------------------------------ blocks

void Network::input(Program& p, int k, Pair pair, const ConvMap& cat) {
  const Slot &s0 = slots[pair.i], &s1 = slots[pair.j];
  const int s = scales[k], hk = H / s, wk = W / s;
  InputArgs a = {{}, s, hk, wk, cat.pitch, cat.plane, cat.base, cat.ps, cat.cs, cat.ps1, 0};
  std::vector<Bind> binds = {tex(s0.luma), tex(s1.luma), tex(s0.features), tex(s1.features), cat.buf};
  if (k)
    for (const Img* i : {&mask[k - 1], &g[k - 1][0], &g[k - 1][1]}) binds.push_back(tex(*i));
  for (int j = 0; j < k; ++j) binds.push_back(tex(flow[j])), a.sj[j] = static_cast<float>(scales[j]);
  p.push_back(vk.launch("input_n" + std::to_string(k), block(k, "input"), binds, a, groups(wk, 16), groups(hk, 8)));
  p.back().time_at = offsetof(InputArgs, tstep);
}

// Input and entry.0 of the full-resolution block, or `rows` rows of its output from y0. pitch, plane, base: HeadArgs
void Network::head(Program& p, int k, Pair pair, const std::string& kernel, const Bind& out, const Bind& filter, int pitch, int plane, int base, int y0,
                   int rows) {
  const Slot &s0 = slots[pair.i], &s1 = slots[pair.j];
  HeadArgs a = {{}, H / 2, W / 2, pitch, 0, plane, base, y0};
  std::vector<Bind> binds = {tex(s0.luma), tex(s1.luma), tex(s0.features), tex(s1.features), out, filter, tex(mask[k - 1]), tex(g[k - 1][0]), tex(g[k - 1][1])};
  for (int j = 0; j < k; ++j) binds.push_back(tex(flow[j])), a.sj[j] = static_cast<float>(scales[j]);
  p.push_back(vk.launch(kernel, block(k, "input + entry.0"), binds, a, groups(W / 2, 15), groups(rows ? rows : H / 2, 15)));
  p.back().time_at = offsetof(HeadArgs, tstep);
}

void Network::coarse_block(Program& p, int k, bool last, Pair pair) {  // last: only its flow and mask are read
  const Block& b = weights.model.blocks[k];
  const int s = scales[k], hk = H / s, wk = W / s, mid = ::tiles(b.entry, 16) * 16, c = b.width, n = static_cast<int>(b.dilations.size());
  const int margin = n ? *std::max_element(b.dilations.begin(), b.dilations.end()) : 1;
  // Maps larger than the 1 MB cache go to the on-chip memory, where a frame overwrites them block by block
  const size_t cells = static_cast<size_t>(hk) * wk;
  size_t from = 0, *chip = cells * 64 > (2 << 20) && cells * 100 < vk.tile_heap() ? &from : nullptr;
  const ConvMap *x[2],
      &cat = map(at(k) + "cat", hk, wk,
                 !k                    ? 16
                 : vk.d.whole_pixels() ? 32
                                       : 24,
                 1, true, chip),
      &m = map(at(k) + "mid", hk / 2, wk / 2, mid, 1, true, chip);
  for (int i = 0; i < 2; ++i) x[i] = &map(at(k) + "xy"[i], hk / 4, wk / 4, c, margin, false, chip);
  for (const ConvMap* i : {&cat, &m, x[0], x[1]})
    if (i->on_chip) {
      const MarginArgs a = {i->h, i->w, i->pitch, i->base, i->plane, i->parity ? 4 : 1, i->channels};
      p.push_back(vk.launch("margins", block(k, "margins"), {i->buf}, a, groups(a.plane * a.planes, 256)));
      p.back().parallel = i != x[1];
    }
  input(p, k, pair, cat);
  conv(p, "lrelu", block(k, "entry.0"), at(k) + "entry.0", cat, &m, rows(0, mid), stride2(cat));
  conv(p, "lrelu", block(k, "entry.1"), at(k) + "entry.1", m, x[0], rows(0, c), stride2(m), k, n ? b.dilations[0] : 1);
  for (int j = 0; j < n; ++j) {
    conv(p, "res", block(k, "resconv"), at(k) + "res." + std::to_string(j), *x[j & 1], x[~j & 1], rows(0, c), taps(*x[0], b.dilations[j]), k,
         j + 1 < n ? b.dilations[j + 1] : 1);
  }
  const bool flow_only = last && !vk.d.whole_pixels();
  conv(p, flow_only ? "flow" : "last", block(k, "last"), at(k) + "last", *x[n & 1], nullptr, flow_only ? flow_rows(13) : level_rows(), parity_taps(*x[0]), k);
}

void Network::full_resolution_block(Program& p, int k, Pair pair) {
  if (!vk.d.whole_pixels()) return full_resolution_matrix(p, k, pair);
  const PlaneMap &m = half[0], *x = quarter;
  head(p, k, pair, "b4_head", m.im, weights.constants(at(k) + "entry.0", "", [](const Layer& l) { return uniform(l, rows(0, 12)); }), m.pitch, 0, 0);
  plane_conv(p, "b4_conv1", block(k, "entry.1"), at(k) + "entry.1", m, x[0], {16, 8}, STRIP_CONV1);
  const int n = static_cast<int>(weights.model.blocks[k].dilations.size());
  for (int j = 0; j < n; ++j) plane_conv(p, "b4_res", block(k, "resconv"), at(k) + "res." + std::to_string(j), x[j & 1], x[~j & 1], {8, 8, 8}, STRIP_RES);
  const PlaneMap& last = x[n & 1];
  if (!packed()) {
    for (int par = 0; par < 4; ++par) {
      const Bind f = weights.constants(at(k) + "last", std::to_string(par), [&](const Layer& l) { return uniform(l, frame_rows(par)); });
      p.push_back(vk.launch("b4_last_images", block(k, "last"), {tex(last.im, Vulkan::NEAREST), f, flow[k], mask[k]},
                            LastArgs{H / 4, W / 4, 0, 0, last.pitch, par}, groups(W / 4, 16), groups(H / 4, 8)));
      p.back().parallel = par < 3;
    }
    return output(p, k, pair);
  }
  // Flow and mask of the frame's pixels go through on-chip maps, as many rows at a time as fit
  for (int y = 0; y < last.h; y += full_rows) {
    const int count = std::min(full_rows, last.h - y);
    strips(p, count, STRIP_LAST, 4, [&](int par, int y1, int n1) {
      const Bind f = weights.constants(at(k) + "last", std::to_string(par), [&](const Layer& l) { return uniform(l, frame_rows(par)); });
      return vk.launch("b4_last", block(k, "last"), {tex(last.im, Vulkan::NEAREST), f, full[0], full[1]}, LastArgs{last.h, last.w, y, y1, last.pitch, par},
                       groups(last.w, 16), groups(n1, 8));
    });
    if (4 * y < net.h) output(p, k, pair, 4 * y, std::min(4 * count, net.h - 4 * y));
  }
}

// The same on 16-wide matrix steps: maps of 24 channels, and flow and mask per frame pixel in images
void Network::full_resolution_matrix(Program& p, int k, Pair pair) {
  const int hk = H / 4, wk = W / 4, n = static_cast<int>(weights.model.blocks[k].dilations.size());
  const ConvMap &m = map(at(k) + "mid", H / 2, W / 2, 16, 1, true, nullptr),
                *x[2] = {&map(at(k) + "x", hk, wk, 24, 1, false, nullptr), &map(at(k) + "y", hk, wk, 24, 1, false, nullptr)};
  const Buf& f = weights.get<uint16_t>(at(k) + "entry.0.pairs", [&] {
    const Layer l = weights.layer(at(k) + "entry.0");
    std::vector<float> v;
    uniform_filter(v, l, rows(0, 12));
    for (const float b : biases(l, rows(0, 16), 16)) v.push_back(b);
    return halves(v);
  });
  head(p, k, pair, "b4_head_conv", m.buf, Bind::uniform(f), m.pitch, m.plane, m.base);
  conv(p, "lrelu", block(k, "entry.1"), at(k) + "entry.1", m, x[0], rows(0, 24), stride2(m));
  const std::vector<int> taps3 = taps(*x[0], 1);
  for (int j = 0; j < n; ++j) conv(p, "res", block(k, "resconv"), at(k) + "res." + std::to_string(j), *x[j & 1], x[~j & 1], rows(0, 24), taps3);
  conv(p, "flow", block(k, "last"), at(k) + "last", *x[n & 1], nullptr, flow_rows(5), parity_taps(*x[0]), k);
  output(p, k, pair);
}

// The planes of the output frame, or `rows` rows of them from y0
void Network::output(Program& p, int last, Pair pair, int y0, int rows) {
  const bool full_resolution = scales[last] == 1, pack = full_resolution && packed();
  const Vulkan::SamplerKind filter = frames.cubic ? Vulkan::CUBIC : Vulkan::LINEAR;
  const std::string kernel =
      (pack ? "output_full" : "output_n" + std::to_string(last + 1)) + (frames.cubic ? "_sampler" : "_bilinear") + (frames.video.bits > 8 ? "_16" : "_8");
  for (int i = 0; i < 3; ++i) {
    const Frames::Plane& plane = frames.plane[i];
    OutputArgs a = {};
    // Network pixels per frame pixel, and the frame's pixels where a sample of the plane sits: H.273 counts left (0), centre (1), top left (2), top (3),
    // bottom left (4), bottom (5), relative to the 2 x 2 frame pixels that share it
    const float nx = static_cast<float>(net.w) / static_cast<float>(frames.plane[0].size.w),
                ny = static_cast<float>(net.h) / static_cast<float>(frames.plane[0].size.h);
    const int c = pair.chroma_location;
    const float left = plane.sub_x && (c == 0 || c == 2 || c == 4) ? -0.5f : 0, up = !plane.sub_y ? 0 : c == 2 || c == 3 ? -0.5f : c == 4 || c == 5 ? 0.5f : 0;
    a.to_net = {nx * static_cast<float>(1 << plane.sub_x), ny * static_cast<float>(1 << plane.sub_y)};
    a.shift = {left * nx, up * ny};
    a.from_net = {1 / a.to_net[0], 1 / a.to_net[1]};
    a.inv = {1.f / static_cast<float>(plane.size.w), 1.f / static_cast<float>(plane.size.h)};
    a.h = plane.size.h, a.w = plane.size.w, a.y0 = y0, a.pitch = plane.row_words, a.at = plane.at, a.gain = frames.gain, a.codes = frames.codes;
    std::vector<Bind> binds = {tex(frames.image[pair.i][i], filter), tex(frames.image[pair.j][i], filter), frames.output,
                               pack ? tex(full[1], Vulkan::NEAREST) : tex(mask[last])};
    for (int j = 0; j < (full_resolution ? last : last + 1); ++j) binds.push_back(tex(flow[j])), a.sj[j] = static_cast<float>(scales[j]);
    if (full_resolution) binds.push_back(pack ? tex(full[0], Vulkan::NEAREST) : tex(flow[last]));
    p.push_back(vk.launch(kernel, "output frame", binds, a, groups(plane.row_words, 16), groups(rows ? rows : plane.size.h, 8)));
    p.back().parallel = i < 2;
  }
}
