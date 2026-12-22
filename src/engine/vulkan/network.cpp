#include "network.h"

#include <algorithm>
#include <cstddef>
#include <cstring>

#include "../../core/failure.h"

using kernel_arguments::EncoderArgs;
using kernel_arguments::HeadArgs;
using kernel_arguments::InputArgs;
using kernel_arguments::LastArgs;
using kernel_arguments::MarginArgs;
using kernel_arguments::OutputArgs;
using kernel_arguments::PlaneArgs;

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

int half_at(size_t bytes) { return static_cast<int>(bytes / 2); }  // in fp16 values

}  // namespace

Network::Network(Vulkan& vulkan, const Model& m, int height, int width) : vk(vulkan), model(m), h(height), w(width) {
  if (model.blocks.size() > kMaxBlocks) throw Failure(RIFE_BAD_MODEL, "the kernels are written for networks of up to 5 blocks");
  for (const Block& b : model.blocks) scales.push_back(b.scale);
  for (size_t k = 0; k < scales.size(); ++k) {
    const Block& b = model.blocks[k];
    if (scales[k] == 1 && (k != 4 || b.entry != 12 || b.width != 24 || std::any_of(b.dilations.begin(), b.dilations.end(), [](int d) { return d != 1; })))
      throw Failure(RIFE_BAD_MODEL, "a block at full resolution has kernels as the fifth one, with 24 channels and no dilation");
  }
  const int multiple = model.padding();
  H = ::tiles(h, multiple) * multiple, W = ::tiles(w, multiple) * multiple;
  if (vk.d.matrix && !vk.d.lane_is_row() && !vk.d.plain) vk.d.places = ask_places();
  for (int i = 0; i < kSlots; ++i) {
    frame[i] = vk.image(W, H, VK_FORMAT_R8G8B8A8_UNORM, 4, !vk.d.cubic);  // the block inputs read it sparsely; a cubic filter needs the driver's tiling
    F[i] = vk.images(W, H, {{VK_FORMAT_R16G16B16A16_SFLOAT, 8}}, &features[i])[0];
  }
  if (vk.d.whole_pixels())
    for (PlaneMap& m2 : half) m2 = plane_map(H / 2, W / 2, 2);
  output = vk.image(w, h, VK_FORMAT_R8G8B8A8_UNORM, 4);
  for (size_t k = 0; k < scales.size(); ++k) {
    const int hk = H / scales[k], wk = W / scales[k];
    if (scales[k] == 1) {
      if (!vk.d.whole_pixels()) {
        const std::vector<Img> maps2 = vk.images(W, H, {{VK_FORMAT_R16G16B16A16_SFLOAT, 8}, {VK_FORMAT_R16_SFLOAT, 2}}, &level[k]);
        flow[k] = maps2[0], mask[k] = maps2[1];
        continue;
      }
      for (PlaneMap& q : quarter) q = plane_map(H / 4, W / 4, 3);
      size_t from = 0, *chip = vk.tile_heap() ? &from : nullptr;
      for (full_rows = H / 4; chip && static_cast<size_t>(full_rows) * 4 * W * 21 / 2 > vk.tile_heap();) full_rows = (full_rows / 2 + 7) / 8 * 8;
      full[0] = vk.image(W / 2, 4 * full_rows, VK_FORMAT_R32G32B32A32_UINT, 16, ROWS, chip);
      full[1] = vk.image(W / 2, 2 * full_rows, VK_FORMAT_R16G16B16A16_SFLOAT, 8, ROWS, chip);
      continue;
    }
    const VkFormat f4 = VK_FORMAT_R16G16B16A16_SFLOAT;
    const std::vector<Img> maps4 = vk.images(wk, hk, {{f4, 8}, {f4, 8}, {f4, 8}, {VK_FORMAT_R16_SFLOAT, 2}}, &level[k]);
    flow[k] = maps4[0], g[k][0] = maps4[1], g[k][1] = maps4[2], mask[k] = maps4[3];
  }
}

void Network::set_time(Program& p, float t) {
  for (Launch& l : p)
    if (l.time_at >= 0) std::memcpy(l.args.data() + l.time_at, &t, sizeof(t));
}

// ------------------------------------------------------------------------------------------------------------ weights and maps

// Which sums of a matrix step the lanes hold, as bit positions (PLACES in matrix.slang)
uint32_t Network::ask_places() {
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
  return bits;
}

template <class T>
const Buf& Network::weight(const std::string& n, const std::function<std::vector<T>()>& make) {  // in the order of a kernel (weights.h), once
  Buf& p = weights[n];
  if (!p.b) {
    const std::vector<T> v = make();
    p = vk.buffer(v.size() * sizeof(T));
    vk.upload(p, v.data(), v.size() * sizeof(T));
  }
  return p;
}
Layer Network::layer(const std::string& name) const {
  if (name.size() < 5 || name.compare(name.size() - 5, 5, ".last") != 0) return Layer(model, name);
  // behind the full-resolution block comes no other block that would read its features
  return Layer(model, name, scales[std::stoi(name.substr(6))] == 1 ? 5 : 13);
}
Bind Network::constants(const std::string& name, const std::string& part, const std::function<std::vector<float>(const Layer&)>& make) {
  return Bind::uniform(weight<float>(name + part, [&] { return make(layer(name)); }));
}
Bind Network::fragment(const std::string& name, const Rows& r) {
  return weight<uint16_t>(name + ".w" + std::to_string(r.size()), [&] { return fragments(layer(name), r, vk.d.N); });
}
Bind Network::bias(const std::string& name, const Rows& r) {
  const auto make = [&] { return biases(layer(name), r, vk.d.N); };
  if (vk.d.lane_is_row()) return weight<uint16_t>(name + ".b", [&] { return halves(make()); });
  return weight<float>(name + ".b" + std::to_string(r.size()), make);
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
  size_t bytes = static_cast<size_t>(m.plane) * planes * channels * 2;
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

std::vector<int> Network::stride2(const ConvMap& in) {  // taps of a 3x3 stride-2 convolution with padding 1 in a map split by parity
  std::vector<int> off;
  for (int r = 0; r < 3; ++r)
    for (int s = 0; s < 3; ++s) off.push_back(((r != 1) * 2 + (s != 1)) * in.plane - (r == 0) * in.pitch - (s == 0));
  return off;
}
std::vector<int> Network::taps(const ConvMap& x, int dilation) {
  std::vector<int> off;
  for (int t = 0; t < 9; ++t) off.push_back(x.tap(dilation * (t / 3 - 1), dilation * (t % 3 - 1)));
  return off;
}
std::vector<int> Network::parity_taps(const ConvMap& x) {  // of a `last`
  std::vector<int> off;
  for (int par = 0; par < 4; ++par)
    for (int t = 0; t < 4; ++t) off.push_back(x.tap((par >> 1) + (t >> 1) - 1, (par & 1) + (t & 1) - 1));
  return off;
}

// ------------------------------------------------------------------------------------------------------------ layers

// One 3x3 layer of planes.slang: launches of parts[i] output channels
void Network::plane_conv(Program& p, const std::string& kernel, const std::string& role, const std::string& name, const PlaneMap& in, const PlaneMap& out,
                         const std::vector<int>& parts, int strip) {
  strips(p, out.h, strip, static_cast<int>(parts.size()), [&](int l, int y, int rows) {
    int first = 0;
    for (int i = 0; i < l; ++i) first += parts[i];
    const PlaneArgs a = {out.h, out.w, y, in.pitch, out.pitch, first / 8};
    const Bind f = constants(name, "." + std::to_string(first), [&](const Layer& x) { return uniform(x, ::rows(first, parts[l])); });
    return vk.launch(kernel + "_" + std::to_string(parts[l]), role, {tex(in.im, Vulkan::NEAREST), out.im, f}, a, groups(out.w, 16), groups(rows, 8));
  });
}

void Network::encode(Program& p, int slot) {
  if (!vk.d.whole_pixels()) {
    const EncoderArgs a = {H / 2, W / 2, half_at(F[slot].pitch)};
    const Buf& f = weight<uint16_t>("encoder.w", [&] { return encoder_filters(layer("encoder.1"), layer("encoder.2"), layer("encoder.3")); });
    const Buf& k = weight<uint16_t>("encoder.b", [&] {
      const Layer first = layer("encoder.0");
      std::vector<uint16_t> v;  // the first layer and its bias in fp16, the other biases in fp32
      for (int t = 0; t < 9; ++t)
        for (int n = 0; n < 16; ++n) v.push_back(first.at(n, t, 0));
      for (const uint16_t x : halves(biases(first, rows(0, 16), 16))) v.push_back(x);
      for (const char* n : {"encoder.1", "encoder.2", "encoder.3"}) {
        const std::vector<float> b = biases(layer(n), rows(0, 16), 16);
        const size_t end = v.size();
        v.resize(end + 32);
        std::memcpy(&v[end], b.data(), 64);
      }
      return v;
    });
    p.push_back(vk.launch(Kernel("encoder", {static_cast<int>(vk.d.places)}, vk.d.lanes), "encoder",
                          {tex(frame[slot], Vulkan::NEAREST_BORDER), features[slot], f, Bind::uniform(k)}, a, groups(W / 2, kEncoderTileW),
                          groups(H / 2, kEncoderTileH)));
    return;
  }
  const PlaneArgs a = {H / 2, W / 2, 0, half[0].pitch, half[0].pitch, 0};
  const uint32_t gx = groups(W / 2, 16), gy = groups(H / 2, 8);
  const Bind first = constants("encoder.0", "", [](const Layer& x) { return uniform(x, rows(0, 16)); });
  p.push_back(vk.launch("enc0", "encoder", {tex(frame[slot], Vulkan::NEAREST_BORDER), half[0].im, first}, a, gx, gy));
  for (int i = 0; i < 2; ++i) plane_conv(p, "enc_conv", "encoder", "encoder." + std::to_string(i + 1), half[i], half[1 - i], {8, 8}, STRIP_ENC);
  p.push_back(vk.launch("enc3", "encoder", {tex(half[0].im, Vulkan::NEAREST), F[slot], constants("encoder.3", "", uniform_transposed)}, a, gx, gy));
}

// A layer without matrix steps (plain.slang)
void Network::plain(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out, const Rows& r,
                    ConvArgs a, int k) {
  const int CO = out ? kPlainChannels : 16;
  const Buf& f = weight<uint16_t>(name + ".w", [&] { return plain_filter(layer(name), r, CO); });
  const Buf& b = weight<float>(name + ".b", [&] { return biases(layer(name), r, 1); });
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
  // tiles of output channels per wave, and waves per group, which read the same filters
  const int nt = !d.lane_is_row() && a.ntiles % 2 == 0 && waves >= 96 ? 2 : 1, group = !d.lane_is_row() && waves / nt >= 384 ? 4 : 1;
  const int target = !out ? 0 : out->parity ? 1 : out->copies ? 2 : out->pitch == in.pitch && !in.copies ? 3 : 0;
  const std::vector<int> shape = {group * d.lanes, nt, a.chunks, static_cast<int>(d.places), target, out && out->ps1 == 8 && out->ps == 16};
  const std::string step = "_" + std::to_string(d.M);
  const Bind f = fragment(name, r), b = bias(name, r);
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

void Network::coarse_block(Program& p, int k, bool last) {  // last: only its flow and mask are read
  const Block& b = model.blocks[k];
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
  InputArgs a = {{}, s, hk, wk, cat.pitch, cat.plane, cat.base, cat.ps, cat.cs, cat.ps1, 0};
  std::vector<Bind> binds = {tex(frame[now[0]]), tex(frame[now[1]]), tex(F[now[0]]), tex(F[now[1]]), cat.buf};
  if (k)
    for (const Img* i : {&mask[k - 1], &g[k - 1][0], &g[k - 1][1]}) binds.push_back(tex(*i));
  for (int j = 0; j < k; ++j) binds.push_back(tex(flow[j])), a.sj[j] = static_cast<float>(scales[j]);
  p.push_back(vk.launch("input_n" + std::to_string(k), block(k, "input"), binds, a, groups(wk, 16), groups(hk, 8)));
  p.back().time_at = offsetof(InputArgs, tstep);
  conv(p, "lrelu", block(k, "entry.0"), at(k) + "entry.0", cat, &m, rows(0, mid), stride2(cat));
  conv(p, "lrelu", block(k, "entry.1"), at(k) + "entry.1", m, x[0], rows(0, c), stride2(m), k, n ? b.dilations[0] : 1);
  for (int j = 0; j < n; ++j) {
    conv(p, "res", block(k, "resconv"), at(k) + "res." + std::to_string(j), *x[j & 1], x[~j & 1], rows(0, c), taps(*x[0], b.dilations[j]), k,
         j + 1 < n ? b.dilations[j + 1] : 1);
  }
  const bool flow_only = last && !vk.d.whole_pixels();
  conv(p, flow_only ? "flow" : "last", block(k, "last"), at(k) + "last", *x[n & 1], nullptr, flow_only ? flow_rows(13) : level_rows(), parity_taps(*x[0]), k);
}

void Network::full_resolution_block(Program& p, int k) {  // with the output frame
  if (!vk.d.whole_pixels()) return full_resolution_matrix(p, k);
  const PlaneMap &m = half[0], *x = quarter;
  HeadArgs a = {{}, H / 2, W / 2, m.pitch, 0, 0, 0};
  const Bind first = constants(at(k) + "entry.0", "", [](const Layer& l) { return uniform(l, rows(0, 12)); });
  std::vector<Bind> binds = {tex(frame[now[0]]), tex(frame[now[1]]), tex(F[now[0]]),  tex(F[now[1]]), m.im, first,
                             tex(mask[k - 1]),   tex(g[k - 1][0]),   tex(g[k - 1][1])};
  for (int j = 0; j < k; ++j) binds.push_back(tex(flow[j])), a.sj[j] = static_cast<float>(scales[j]);
  p.push_back(vk.launch("b4_head", block(k, "input + entry.0"), binds, a, groups(W / 2, 15), groups(H / 2, 15)));
  p.back().time_at = offsetof(HeadArgs, tstep);
  plane_conv(p, "b4_conv1", block(k, "entry.1"), at(k) + "entry.1", m, x[0], {16, 8}, STRIP_CONV1);
  const int n = static_cast<int>(model.blocks[k].dilations.size());
  for (int j = 0; j < n; ++j) plane_conv(p, "b4_res", block(k, "resconv"), at(k) + "res." + std::to_string(j), x[j & 1], x[~j & 1], {8, 8, 8}, STRIP_RES);
  // Flow and mask of the frame's pixels go through on-chip maps, as many rows at a time as fit
  const PlaneMap& last = x[n & 1];
  for (int y = 0; y < last.h; y += full_rows) {
    const int count = std::min(full_rows, last.h - y);
    strips(p, count, STRIP_LAST, 4, [&](int par, int y1, int n1) {
      const Bind f = constants(at(k) + "last", std::to_string(par), [&](const Layer& l) { return uniform(l, frame_rows(par)); });
      return vk.launch("b4_last", block(k, "last"), {tex(last.im, Vulkan::NEAREST), f, full[0], full[1]}, LastArgs{last.h, last.w, y, y1, last.pitch, par},
                       groups(last.w, 16), groups(n1, 8));
    });
    if (4 * y < h) p.push_back(make_output(k, 4 * y, std::min(4 * count, h - 4 * y)));
  }
}

// The same on 16-wide matrix steps: maps of 24 channels, and flow and mask per frame pixel in images
void Network::full_resolution_matrix(Program& p, int k) {
  const int hk = H / 4, wk = W / 4, n = static_cast<int>(model.blocks[k].dilations.size());
  const ConvMap &m = map(at(k) + "mid", H / 2, W / 2, 16, 1, true, nullptr),
                *x[2] = {&map(at(k) + "x", hk, wk, 24, 1, false, nullptr), &map(at(k) + "y", hk, wk, 24, 1, false, nullptr)};
  HeadArgs a = {{}, H / 2, W / 2, m.pitch, 0, m.plane, m.base};
  const Buf& f = weight<uint16_t>(at(k) + "entry.0.pairs", [&] {
    const Layer l = layer(at(k) + "entry.0");
    std::vector<float> v;
    uniform_filter(v, l, rows(0, 12));
    for (const float b : biases(l, rows(0, 16), 16)) v.push_back(b);
    return halves(v);
  });
  std::vector<Bind> binds = {tex(frame[now[0]]), tex(frame[now[1]]), tex(F[now[0]]),   tex(F[now[1]]),  m.buf,
                             Bind::uniform(f),   tex(mask[k - 1]),   tex(g[k - 1][0]), tex(g[k - 1][1])};
  for (int j = 0; j < k; ++j) binds.push_back(tex(flow[j])), a.sj[j] = static_cast<float>(scales[j]);
  p.push_back(vk.launch("b4_head_conv", block(k, "input + entry.0"), binds, a, groups(W / 2, 15), groups(H / 2, 15)));
  p.back().time_at = offsetof(HeadArgs, tstep);
  conv(p, "lrelu", block(k, "entry.1"), at(k) + "entry.1", m, x[0], rows(0, 24), stride2(m));
  const std::vector<int> taps3 = taps(*x[0], 1);
  for (int j = 0; j < n; ++j) conv(p, "res", block(k, "resconv"), at(k) + "res." + std::to_string(j), *x[j & 1], x[~j & 1], rows(0, 24), taps3);
  conv(p, "flow", block(k, "last"), at(k) + "last", *x[n & 1], nullptr, flow_rows(5), parity_taps(*x[0]), k);
  p.push_back(make_output(k, 0, h));
}

// The output frame, or `rows` rows of it from y0
Launch Network::make_output(int last, int y0, int rows) {
  const bool full_resolution = scales[last] == 1;
  const int n = full_resolution ? last : last + 1;
  OutputArgs a = {{}, {1.f / static_cast<float>(W), 1.f / static_cast<float>(H)}, h, w, y0};
  const Vulkan::SamplerKind filter = vk.d.cubic ? Vulkan::CUBIC : Vulkan::LINEAR;
  const bool packed = full_resolution && vk.d.whole_pixels();
  std::vector<Bind> binds = {tex(frame[now[0]], filter), tex(frame[now[1]], filter), output, packed ? tex(full[1], Vulkan::NEAREST) : tex(mask[last])};
  for (int j = 0; j < n; ++j) binds.push_back(tex(flow[j])), a.sj[j] = static_cast<float>(scales[j]);
  if (full_resolution) binds.push_back(packed ? tex(full[0], Vulkan::NEAREST) : tex(flow[last]));
  return vk.launch((packed ? "output_full" : "output_n" + std::to_string(last + 1)) + (vk.d.cubic ? "_sampler" : "_bilinear"), "output frame", binds, a,
                   groups(w, 16), groups(rows, 8));
}

void Network::interpolate(Program& p, int a, int b, int last) {
  now[0] = a, now[1] = b;
  for (int k = 0; k <= last; ++k) {
    if (scales[k] == 1) return full_resolution_block(p, k);
    coarse_block(p, k, k == last);
  }
  p.push_back(make_output(last, 0, h));
}
