#include "network.h"

#ifdef __ANDROID__
#include <android/thermal.h>
#endif

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <numeric>

#include "../../core/compare.h"
#include "../../core/failure.h"

using namespace kernel_arguments;

namespace {

#ifdef __ANDROID__
bool throttled() {
  if (__builtin_available(android 30, *)) {
    if (auto* manager = AThermal_acquireManager()) {
      const auto status = AThermal_getCurrentThermalStatus(manager);
      AThermal_releaseManager(manager);
      return status >= ATHERMAL_STATUS_MODERATE;
    }
  }
  return false;
}
#endif

// Tiling, timed on the phone. Rows per strip of layers whose launches read the same map (strips): Encoder, entry.1 and ResConvs of the full-resolution
// block. WAVES: a matrix layer with fewer waves is split (conv.slang); that GPU has 12 compute units.
constexpr int STRIP_ENC = 96, STRIP_CONV1 = 16, STRIP_RES = 32, WAVES = 48;
constexpr size_t kChipAlignment = 4096;           // at most, of buffers in the on-chip memory
constexpr bool ROWS = true;                       // images in rows of texels (Vulkan::image)
constexpr float kDamping = 4.f / (255 * 255);     // added to the mean squares of the differences between neighbouring pixels, whose codes go from 0 to 1
constexpr float kEnough = 2.f / 255;              // the correction at 1 / 1 is left out where the one before leaves less difference than this
constexpr float kFarthest[] = {1.5f, 1.5f, 3.f};  // steps of the correction at 1 / 1, 1 / 2, 1 / 4, in pixels of the frame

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

// A 10 x 32 residual group intermittently produced corrupt tiles on Adreno 730. Keep groups at powers of two up to 256 lanes.
constexpr int residual_width(int across, int parts) {
  int width = 1;
  while (2 * width <= across && 2 * width * parts <= 256) width *= 2;
  return width;
}
static_assert(residual_width(10, 32) == 8 && residual_width(16, 32) == 8 && residual_width(5, 16) == 4);

int half_at(size_t bytes) { return static_cast<int>(bytes / 2); }  // in fp16 values

}  // namespace

// ------------------------------------------------------------------------------------------------------------ frames

namespace {

rife_video computed(rife_video v) {
  v.bits = std::min(v.bits, 16);  // floating point: 16 bits hold it as well as anybody can see
  return v;
}

}  // namespace

Frames::Frames(Vulkan& vk, const rife_video& given, Model::Filter f) : video(computed(given)), filter(f), words(0), bytes(0), vk_(vk) {
  const rife_video& v = video;
  const int sample = v.bits > 8 ? 2 : 1;
  const VkFormat format = sample == 1 ? VK_FORMAT_R8_UNORM : VK_FORMAT_R16_UNORM, half = VK_FORMAT_R16_SFLOAT;
  one = static_cast<float>(sample == 2 && vk.d.code_images ? 1 : (1 << 8 * sample) - 1);
  codes = static_cast<float>((1 << v.bits) - 1), gain = one / codes;
  cubic = filter == Model::CATMULL_ROM && vk.filters(format, Vulkan::CUBIC);
  if (!vk.filters(format, Vulkan::LINEAR)) vk.refuse("it cannot filter pictures with " + std::to_string(8 * sample) + " bits per sample");
  for (int i = 0; i < 3; ++i) {
    Plane& p = plane[i];
    p.sub_x = i ? v.subsample_x : 0, p.sub_y = i ? v.subsample_y : 0;
    p.size = {(v.height + p.sub_y) >> p.sub_y, (v.width + p.sub_x) >> p.sub_x};
    const int given_h = v.given_width ? v.given_height : v.height, given_w = v.given_width ? v.given_width : v.width;
    p.given = {(given_h + p.sub_y) >> p.sub_y, (given_w + p.sub_x) >> p.sub_x};
    if (!(p.given == p.size)) whole[i] = vk.image(p.given.w, p.given.h, format, sample);
    p.bytes = sample, p.row_words = ::tiles(p.size.w * sample, 4), p.at = static_cast<int>(words);
    words += static_cast<size_t>(p.row_words) * p.size.h, bytes += static_cast<size_t>(p.given.w) * p.given.h * sample;
    for (Slot& s : slot) s.plane[i] = vk.image(p.size.w, p.size.h, format, sample);
  }
  for (int i = 0; i < 3 && filter == Model::BSPLINE; i += together(i)) {
    const VkFormat formats[] = {half, VK_FORMAT_R16G16_SFLOAT, VK_FORMAT_R16G16B16A16_SFLOAT};
    const VkFormat coefficients = formats[together(i) - 1];
    const int texel = 1 << together(i), h = plane[i].size.h, w = plane[i].size.w;
    // Output samples a neighbourhood in both frames. With all three planes together, packed stores save work under thermal throttling.
#if defined(__EMSCRIPTEN__) || defined(RIFE_CUDA) || defined(RIFE_METAL)
    constexpr bool tiled = false;
#elif defined(__ANDROID__)
    const bool tiled = vk.filters(coefficients, Vulkan::LINEAR) && !(together(i) == 3 && throttled());
#else
    const bool tiled = vk.filters(coefficients, Vulkan::LINEAR);
#endif
    for (Slot& s : slot)
      s.coefficients[i] = tiled ? vk.image(w, h, coefficients, texel) : vk.images(w, h, {{coefficients, texel}}, &s.coefficients_memory[i])[0];
  }
  for (int l = 0; l < 3; ++l) {
    const int h = ::tiles(v.height, 1 << l), w = ::tiles(v.width, 1 << l);
    correction[l] = vk.images(::tiles(w, 4), ::tiles(h, 4), {{VK_FORMAT_R16G16_SFLOAT, 4}}, &correction_memory[l])[0];
    if (l == 1) flow = vk.image(w, h, VK_FORMAT_R16G16B16A16_SFLOAT, 8, ROWS);
    for (Slot& s : slot) {
      if (l || v.rgb)
        s.luma[l] = vk.images(w, h, {{half, 2}}, &s.luma_memory[l])[0];
      else
        s.luma[l] = s.plane[0];
    }
  }
  if (v.order) {
    const Plane& p = plane[0];
    samples = Samples(v).of_a_pixel, packed_bytes = given.bits / 8 > 2 ? 4 : sample, host_bytes = sample;
    bytes = static_cast<size_t>(packed_pitch(host_bytes)) * p.given.h * 4, output_bytes = static_cast<size_t>(packed_output_pitch(host_bytes)) * p.size.h * 4;
    const size_t larger = packed_bytes / host_bytes;
    packed = vk.buffer(bytes * larger), packed_output = vk.buffer(output_bytes * larger);
  }
  const auto groups_at_half = [](int n, int size) { return ::tiles(::tiles(::tiles(n, 2), 4) * 4, size); };
  across = 2 * groups_at_half(v.width, CORRECT_W), left = vk.buffer(static_cast<size_t>(across) * 2 * groups_at_half(v.height, CORRECT_H) * 4);
  if (vk.d.shared_in_buffer) shared = vk.buffer(left.size / 4 * CORRECT_SHARED);
  output = vk.buffer(words * 4);
  motion = vk.buffer(size_t{4} * kMotions);
}

// Where a sample sits: H.273 counts left (0), centre (1), top left (2), top (3), bottom left (4), bottom (5), relative to the 2 x 2 frame pixels that share it
float2 Frames::chroma_shift(int c) const {
  return {plane[1].sub_x && (c == 0 || c == 2 || c == 4) ? -0.5f : 0, !plane[1].sub_y ? 0 : c == 2 || c == 3 ? -0.5f : c == 4 || c == 5 ? 0.5f : 0};
}

Program Frames::shrink(int s, int which) {
  Program& p = shrink_[s][which];
  if (!p.empty()) return p;
  const int size = Cells::size(video), h = Cells(video).h, w = Cells(video).w;
  if (!cells.b) cells = vk_.buffer(size_t{2} * h * w * sizeof(float));
  const float unit = one / static_cast<float>(1 << (video.bits - 8));
  p.push_back(vk_.launch("cells", "cells to compare", {{slot[s].plane[0], vk_.sampler(Vulkan::LINEAR)}, cells}, CellsArgs{h, w, size, which * h * w, unit},
                         ::tiles(w, 16), ::tiles(h, 4)));
  return p;
}

std::string Frames::sized(const char* kernel, int bytes) { return bytes == 1 ? kernel : kernel + ("_" + std::to_string(8 * bytes)); }

int Frames::packed_pitch(int sample) const { return ::tiles(plane[0].given.w * samples * sample, 4); }
int Frames::packed_output_pitch(int sample) const { return plane[0].row_words * samples * (sample / plane[0].bytes); }

const Program& Frames::unpack(int s, int sample, const Buf& from) {
  Program& p = unpack_[{s, sample, from.b}];
  if (!p.empty()) return p;
  const Size n = plane[0].given;
  const PackArgs a = {{}, n.h, n.w, 0, packed_pitch(sample), samples, Samples(video).blue_first ? 2 : 0, 0};
  const Img* const to = scaled() ? whole : slot[s].plane;
  p.push_back(vk_.launch(sized("unpack", sample), "unpack", {from, to[0], to[1], to[2]}, a, ::tiles(n.w, 16), ::tiles(n.h, 8)));
  return p;
}

PackArgs Frames::pack_args(int pitch) const {
  const Plane& n = plane[0];
  return {{n.at, plane[1].at, plane[2].at, 0},
          n.size.h,
          n.size.w,
          n.row_words,
          pitch,
          samples,
          Samples(video).blue_first ? 2 : 0,
          static_cast<int>(static_cast<uint32_t>(codes) * (n.bytes == 1 ? 0x01010101u : 0x00010001u))};
}

const Program& Frames::pack(int sample, const Buf& to) {
  Program& p = pack_[{sample, to.b}];
  if (!p.empty()) return p;
  const Plane& n = plane[0];
  const PackArgs a = pack_args(packed_output_pitch(sample));
  p.push_back(vk_.launch(sized("pack", sample), "pack", {output, to}, a, ::tiles(n.row_words, 16), ::tiles(n.size.h, 8)));
  return p;
}

Program Frames::scale(int s, int chroma_location) {
  Program& p = scale_[{s, chroma_location}];
  if (!p.empty()) return p;
  const float step[2] = {static_cast<float>(plane[0].given.w) / static_cast<float>(plane[0].size.w),
                         static_cast<float>(plane[0].given.h) / static_cast<float>(plane[0].size.h)};
  for (int i = 0; i < 3; ++i) {
    const Plane& n = plane[i];
    ScaleArgs a = {};
    // Samples of colour sit `shift` pixels of the luma beside the centres of their own: in the result that is a longer way of the picture than before
    float2 shift = i ? chroma_shift(chroma_location) : float2{0, 0};
    a.step = {step[0], step[1]};
    a.shift = {shift[0] * (step[0] - 1) / static_cast<float>(1 << n.sub_x), shift[1] * (step[1] - 1) / static_cast<float>(1 << n.sub_y)};
    a.h = n.size.h, a.w = n.size.w, a.taps = static_cast<int>(std::floor(2 * std::max(step[0], step[1]))) + 1;
    a.last_x = n.given.w - 1, a.last_y = n.given.h - 1;
    p.push_back(vk_.launch(n.bytes > 1 ? "scale_16" : "scale", "scale down", {{whole[i], vk_.sampler(Vulkan::NEAREST)}, slot[s].plane[i]}, a,
                           ::tiles(n.size.w, 16), ::tiles(n.size.h, 8)));
    p.back().parallel = i < 2;
  }
  return p;
}

Program Frames::prepare(int s) {
  Program& p = prepared_[s];
  if (!p.empty()) return p;
  const Slot& f = slot[s];
  const VkSampler linear = vk_.sampler(Vulkan::LINEAR);
  PyramidArgs a = {{}, video.height, video.width, gain};
  for (int l = 0; l < 3; ++l) a.pitch[l] = half_at(f.luma[l].pitch);
  p.push_back(
      vk_.launch(video.rgb ? "pyramid_rgb" : "pyramid_y", "smaller luma",
                 {{f.plane[0], linear}, {f.plane[1], linear}, {f.plane[2], linear}, f.luma_memory[video.rgb ? 0 : 1], f.luma_memory[1], f.luma_memory[2]}, a,
                 ::tiles(video.width, 64), ::tiles(video.height, 32)));
  for (int i = 0; i < 3 && filter == Model::BSPLINE; i += together(i)) {
    p.back().parallel = true;
    const Size n = plane[i].size;
    std::vector<Bind> binds;
    for (int k = 0; k < 3; ++k) binds.emplace_back(f.plane[std::min(i + k, 2)], linear);
    // Buffer stores write four texels at once, including any past the right edge. Otherwise write the image one texel at a time.
    const Img& to = f.coefficients[i];
    const size_t four = 4 * static_cast<size_t>(to.texel);
    const auto fits = [&](size_t pitch) { return pitch % four == 0 && pitch >= ::tiles(n.w, 4) * four; };
#ifdef RIFE_EMULATED
    // Also try rows aligned to 16 bytes or with no padding. The buffer itself still has the real driver's pitch.
    const bool packed_rows = fits(to.pitch) && fits(aligned(static_cast<size_t>(n.w) * to.texel, vk_.d.fp32 ? 1 : 16));
#else
    const bool packed_rows = fits(to.pitch);
#endif
    binds.push_back(packed_rows ? Bind(f.coefficients_memory[i]) : Bind(to));
    const CoefficientArgs c = {n.h, n.w, static_cast<int>(to.pitch / (together(i) == 1 ? 8 : 16)), gain};
    const std::string kernel = "coefficients_" + std::to_string(together(i)) + (packed_rows ? "" : "_image");
    p.push_back(vk_.launch(kernel, "coefficients", binds, c, ::tiles(n.w, COEFFICIENTS_W), ::tiles(n.h, COEFFICIENTS_H)));
  }
  return p;
}

Size picture_size(const rife_video& v, int level_lines, int limit, int multiple) {
  const int shorter = std::min(v.width, v.height);
  int most = shorter;
  for (const int n : {level_lines, limit})
    if (n) most = std::min(most, n);
  const auto scaled = [&](int n) { return ::tiles(static_cast<int>(std::floor(static_cast<double>(n) * most / shorter + 0.5)), multiple) * multiple; };
  return {scaled(v.height), scaled(v.width)};
}

// ------------------------------------------------------------------------------------------------------------ network

Network::Network(Vulkan& vulkan, PackedWeights& w, const Frames& f, Size picture, int off)
    : off(off), vk(vulkan), weights(w), frames(f), H(picture.h), W(picture.w) {
  const Model& model = weights.model;
  if (model.blocks.size() > kMaxBlocks) throw Failure(RIFE_BAD_MODEL, "the kernels are written for networks of up to 5 blocks");
  for (const Block& b : model.blocks) scales.push_back(b.scale);
  for (size_t k = 0; k < scales.size(); ++k) {
    const Block& b = model.blocks[k];
    if (scales[k] == 1 && (k != 4 || b.entry != 12 || b.width != 24 || std::any_of(b.dilations.begin(), b.dilations.end(), [](int d) { return d != 1; })))
      throw Failure(RIFE_BAD_MODEL, "a block at full resolution has kernels as the fifth one, with 24 channels and no dilation");
    if (scales[k] > 1 && (b.image_stem || b.output_stride != 1))
      throw Failure(RIFE_BAD_MODEL, "only a block at full resolution has kernels for an image stem and for outputs on the grid of its layers");
    if (model.area_inputs &&
        ((scales[k] == 1) != (k == 4) || (k && k < 4 && scales[k] * 2 != scales[k - 1]) || scales[k] % (scales[k] == 1 ? 1 : model.feature_stride)))
      throw Failure(
          RIFE_BAD_MODEL,
          "means over the pixels of the grids have kernels for up to four grids, each twice as fine as the one before, and full resolution behind them");
  }
  // conv8 and encoder8 use the square step even where fp16 also offers 16 x 8.
  if (eight() && vk.d.rows()) vk.d.N = 16, vk.d.K = {16}, vk.d.filter_rows = false;
  if (vk.d.matrix && !vk.d.plain && !vk.d.asked) {
    ask_places();
    if (vk.d.rows()) ask_rows();
    vk.d.asked = true;
  }
  if (vk.d.lane_is_row()) {
    // A target of up to 96 waves rounds up by less than one more wave per tile. Each writes 64 x 64 halves.
    constexpr size_t bytes = 2 * 96 * 64 * 64 * sizeof(uint16_t);
    sums = vk.tile_heap() >= bytes ? vk.tile_buffer(bytes, maps_begin) : vk.buffer(bytes);
  }
  const VkFormat f4 = VK_FORMAT_R16G16B16A16_SFLOAT, f1 = VK_FORMAT_R16_SFLOAT;
  const Vulkan::Texel luma = rgb()     ? Vulkan::Texel{f4, 8}
                             : eight() ? Vulkan::Texel{VK_FORMAT_R8_UNORM, 1}
                                       : Vulkan::Texel{f1, 2},
                      feature = eight() ? Vulkan::Texel{VK_FORMAT_R8G8B8A8_SNORM, 4} : Vulkan::Texel{f4, 8};
  for (Slot& s : slots) {
    s.luma = vk.images(W, H, {luma}, &s.luma_memory)[0];
    s.features = vk.images(W / model.feature_stride, H / model.feature_stride, {feature}, &s.features_memory)[0];
  }
  for (size_t k = 0; k < scales.size(); ++k) {
    const int hk = H / scales[k], wk = W / scales[k];
    if (scales[k] > 1) {
      const std::vector<Img> m = vk.images(wk, hk, {{f4, 8}, feature, feature, {f1, 2}}, &level[k]);
      flow[k] = m[0], g[k][0] = m[1], g[k][1] = m[2], mask[k] = m[3];
      if (!model.area_inputs) continue;
      if (k) before[k] = vk.images(wk, hk, {{f4, 8}}, &before_memory[k])[0];
      for (Slot& s : slots) {
        s.means[k].luma = vk.images(wk, hk, {luma}, &s.means[k].luma_memory)[0];
        s.means[k].features = vk.images(wk, hk, {feature}, &s.means[k].features_memory)[0];
      }
      continue;
    }
    const int grid = model.blocks[k].output_grid();
    const std::vector<Img> m = vk.images(W / grid, H / grid, {{f4, 8}, {f1, 2}}, &level[k]);
    flow[k] = m[0], mask[k] = m[1];
  }
}

// Whether the frame has so many more lines than the network's picture that the correction starts at 1 / 4 of the frame: 1.3% less LPIPS for 1440 lines from a
// picture of 512, 2.7% for 2160; no gain for 1080 from 768
bool Network::coarse() const { return frames.plane[0].size.h * 5 >= H * 9; }

// The correction finds how far the frames are apart where the output samples them, and shares that out by the time. In the middle this always helps; at other
// times only what it adds to the flow of a much smaller picture outweighs the error of the sharing
bool Network::corrects(float run) const { return !(off & RIFE_CORRECTION) && (run == kMiddle || coarse()); }

const Program& Network::part(const std::string& key, const std::function<void(Program&)>& make) {
  const auto it = parts.find(key);
  if (it != parts.end()) return it->second;
  Program p;
  make(p);
  return parts.emplace(key, std::move(p)).first->second;
}

std::vector<Cuts::Cut> Network::ways(const Device& d, bool rgb, const std::string& layer, bool layouts) {
  if (layouts) {
    if (layer == Cuts::kOutput) return {{-1}, {64}, {256}};
    const bool large = layer == Cuts::kEncoder || layer == Cuts::kFull;
    std::vector<Cuts::Cut> all;
    if ((large || d.plain) && d.map_images) {
      all.push_back({Cuts::BUFFERS});
      if (d.plain) all.push_back({Cuts::TEXELS});
      if (large) {
        all.push_back({Cuts::PLANE_MAPS});
        all.push_back({Cuts::PLANE_MAPS, 32, 16});
        all.push_back({Cuts::PLANE_MAPS, 256, 256});
      }
    }
    if (!large && d.chip_memory && !d.plain) all.insert(all.end(), {{Cuts::BUFFERS}, {Cuts::ON_CHIP}});
    if (rgb && (d.rows() || d.generation) && layer != Cuts::kEncoder) all.insert(all.end(), {{Cuts::FUSED}, {Cuts::SEPARATE}});
    return all;
  }
#ifdef RIFE_METAL
  return {{4, 1, 4}, {4, 2, 4}, {4, 4, 4}, {4, 8, 4}, {2, 1, 4}, {2, 4, 4}, {4, 1, 2}, {4, 4, 2}, {2, 1, 2}, {2, 2, 2}, {2, 8, 2}, {3, 1, 4}, {3, 2, 4}};
#endif
  if (d.interleaved)
    return {{1, 8, 1}, {2, 8, 1}, {1, 4, 2}, {2, 4, 2}, {1, 2, 2}, {2, 2, 2}, {3, 2, 2}, {4, 2, 2}, {1, 1, 2}, {2, 1, 2}, {3, 1, 2}, {4, 1, 2}};
  if (!d.plain && layer.rfind("plain ", 0) != 0) {
    if (d.lane_is_row()) return {{1}, {24}, {96}};
    std::vector<Cuts::Cut> all = {{1, 8, 1}, {2, 8, 1}, {2, 4, 2}, {2, 1, 4}, {4, 1, 4}, {3, 1, 2}, {4, 1, 2}, {3, 3, 2}, {4, 2, 2}, {2, 3, 2}};
    if (d.rows()) all.push_back({8, 1, 1});
    return all;
  }
  std::vector<Cuts::Cut> all = {{8, 32}, {16, 4}, {8, 8}, {32, 1}, {16, 8}, {16, 16}, {32, 8}, {32, 2}, {8, 16}};
  if (d.addresses) all.push_back({0, 0, d.pointers ? 1 : 2});
  if (d.sets_lanes && !d.matrix)
    for (int lanes = std::max(4, d.least_lanes); lanes <= d.most_lanes; lanes *= 2) all.push_back({0, 0, lanes});
  return all;
}

Cuts::Cut Network::cut(const std::string& layer, int places, bool layouts) const {
  const Cuts::Cut c = vk.d.cuts.of(layer, places);
  if (c == Cuts::Cut{}) return c;
  const auto all = ways(vk.d, rgb(), layer, layouts);
  // A tuning file can outlive a choice of the kernels. Keep the usual cut for that layer.
  return std::find(all.begin(), all.end(), c) == all.end() ? Cuts::Cut{} : c;
}

// Changing the layout changes both ends of a map. Time all its producers and readers together, then cut individual convolutions.
void Network::with_maps(Program& p, const std::string& layer, bool large, const std::function<void()>& make) {
  const Device& d = vk.d;
  const bool can_fuse = rgb() && (d.rows() || d.generation) && layer != Cuts::kEncoder;
  const bool choose = d.fp16 && !eight() && (can_fuse || (!d.interleaved && (large || d.plain || d.chip_memory)));
  layout = choose ? cut(layer, H * W, true) : Cuts::Cut{};
  if (!layout[0]) {
    if (large && d.constant_registers && (layer == Cuts::kEncoder || d.full_planes))
      layout[0] = Cuts::PLANE_MAPS;
    else if (d.texels)
      layout[0] = Cuts::TEXELS;
  }
  // Each of the two planes at half resolution needs its own pair of border columns.
  if (layout[0] == Cuts::PLANE_MAPS && d.image_size && W + 4 > d.image_size) layout[0] = Cuts::BUFFERS;
  if (layout[0] == Cuts::PLANE_MAPS && !half[0].im.i)
    for (PlaneMap& m : half) m = plane_map(H / 2, W / 2, 2);
  make();
  if (timing_maps)
    for (Launch& x : p) x.layer = choose ? layer : "", x.places = H * W;
}

Program Network::encode(int slot, bool full_range, int chroma_location) {
  full_range |= frames.video.rgb != 0;
  Program p = part("reduce " + std::to_string(slot) + (full_range ? " full" : "") + (rgb() ? " chroma " + std::to_string(chroma_location) : ""),
                   [&](Program& q) { rgb() ? reduce_rgb(q, slot, full_range, chroma_location) : reduce(q, slot, full_range); });
  const Program& f = part("features " + std::to_string(slot), [&](Program& q) {
    with_maps(q, Cuts::kEncoder, true, [&] { features(q, slot); });
    if (!weights.model.area_inputs) return;
    average(q, slot, false), q.back().parallel = true;  // beside the encoder it would slow that one down
    average(q, slot, true);
  });
  p.insert(p.end(), f.begin(), f.end());
  return p;
}

const Program& Network::pair_part(int i, int j, const std::string& key, const std::function<void(Program&)>& make) {
  return part(std::to_string(i) + "-" + std::to_string(j) + " " + key, make);
}

Program Network::flow_at(int i, int j, float run, int last) {
  Program p = blocks_at(i, j, run, last);
  const Program end = finish(i, j, run, last);
  p.insert(p.end(), end.begin(), end.end());
  return p;
}

// Only with the correction: then the outputs read what that has stored, and of the blocks no more than the mask
bool Network::splits(float run, int last) const { return vk.d.ahead && corrects(run) && (scales[last] > 1 || weights.model.blocks[last].output_grid() > 1); }

Program Network::blocks_at(int i, int j, float run, int last) {
  Program p;
  const auto add = [&](const std::string& key, const std::function<void(Program&)>& make) {
    const Program& q = pair_part(i, j, key, make);
    p.insert(p.end(), q.begin(), q.end());
  };
  for (int k = 0; k <= last; ++k) {
    if (scales[k] == 1)
      add(at(k), [&](Program& q) { with_maps(q, Cuts::kFull, true, [&] { full_resolution_block(q, k, i, j); }); });
    else
      add(at(k) + (k == last ? "last" : ""), [&](Program& q) { with_maps(q, at(k) + "maps", false, [&] { coarse_block(q, k, k == last, i, j); }); });
  }
  return at_time(p, run);
}

Program Network::finish(int i, int j, float run, int last) {
  Program p = pair_part(i, j, "motion " + std::to_string(last), [&](Program& q) { measure(q, last); });
  if (!corrects(run)) return at_time(p, run);
  const Program& q = pair_part(i, j, "correction " + std::to_string(last), [&](Program& c) {
    correct(c, last, i, j);
    if (!splits(run, last)) return;
    const Img &from = mask[last], &to = shown_mask(last);
    c.push_back(
        vk.launch("keep", "mask", {tex(from), kept_memory[last]}, KeepArgs{from.h, from.w, half_at(to.pitch)}, ::tiles(from.w, 16), ::tiles(from.h, 8)));
  });
  p.insert(p.end(), q.begin(), q.end());
  return at_time(p, run);
}

const Img& Network::shown_mask(int last) {
  if (!kept[last].i) kept[last] = vk.images(mask[last].w, mask[last].h, {{VK_FORMAT_R16_SFLOAT, 2}}, &kept_memory[last])[0];
  return kept[last];
}

Program Network::output(int i, int j, float t, float run, int last, int chroma_location, int columns) {
  const Shown shown{corrects(run), run != t, chroma_location};
  const std::string key = "output " + std::to_string(last) + (shown.corrected ? " corrected" : "") + (shown.moved ? " moved" : "") + " chroma " +
                          std::to_string(chroma_location) + " columns " + std::to_string(columns);
  return at_time(pair_part(i, j, key, [&](Program& q) { output(q, last, i, j, shown, columns); }), t);
}

// The parts are kept and used later. Without what a derived class does when a frame really comes
Program Network::every_kernel(int last) {
  Program all = Network::encode(0, false, 0);
  const auto add = [&](const Program& p) { all.insert(all.end(), p.begin(), p.end()); };
  for (const auto& [t, run] : {std::pair(0.25f, kMiddle), std::pair(0.25f, 0.25f), std::pair(kMiddle, kMiddle)})
    add(Network::flow_at(0, 1, run, last)), add(output(0, 1, t, run, last, 0));
  return all;
}

std::vector<std::vector<Network::Map>> Network::stages(int slot, int last) const {
  const Slot& s = slots[slot];
  std::vector<std::vector<Map>> all = {{{&s.luma_memory, &s.luma}}, {{&s.features_memory, &s.features}}};
  for (int k = 0; k <= last; ++k) all.push_back({{&level[k], &flow[k]}, {&level[k], &mask[k]}});
  all.push_back({{&frames.correction_memory[0], &frames.correction[0]}});
  return all;
}

Program at_time(Program p, float t) {
  for (Launch& l : p)
    if (l.time_at >= 0) std::memcpy(l.args.data() + l.time_at, &t, sizeof(t));
  return p;
}

// ------------------------------------------------------------------------------------------------------------ weights and maps

// Which sums of a matrix step the lanes hold, as bit positions (PLACES in matrix.slang)
void Network::ask_places() {
  const Device& d = vk.d;
  const int N = d.rows() ? 16 : d.N, n = d.M * N;  // the encoder has steps of 16 x 16
  std::vector<float> v;
  // Both signs give 4096 distinct integers exactly representable in half.
  for (int i = 0; i < n; ++i) v.push_back(static_cast<float>(i < 2048 ? i : 2047 - i));
  const size_t bytes = static_cast<size_t>(n) * 4;
  const Buf numbers = vk.buffer(bytes), out = vk.buffer(bytes);
  if (d.lane_is_row())
    vk.upload(numbers, halves(v).data(), bytes / 2);
  else
    vk.upload(numbers, v.data(), bytes);
  const std::string name = eight() ? "places_int8" : "places_" + std::to_string(d.M) + "x" + std::to_string(N);
  vk.run({vk.launch(Kernel(name, {}, d.lanes), "", {numbers, out}, std::vector<char>(), 1)});
  std::vector<int> held(n);
  vk.download(out, held.data(), bytes);
  if (held[0] < 0) vk.refuse("unexpected length or order of a matrix accumulator");
  if (d.lane_is_row()) {
    if (!std::equal(held.begin(), held.end(), v.begin())) vk.refuse("the lanes of its 64 x 64 matrix step do not hold consecutive rows");
    return;
  }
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

// Whether the lanes hold the steps 16 x 8 as their kernels want them; else 16 x 16 x 16 has kernels for every order
void Network::ask_rows() {
  Device& d = vk.d;
  std::vector<float> v;
  for (int i = 0; i < 256; ++i) v.push_back(static_cast<float>(i));
  const Buf numbers = vk.buffer(256 * 4), numbers16 = vk.buffer(256 * 2), out = vk.buffer(32 * 6 * 4);
  vk.upload(numbers, v.data(), 256 * 4), vk.upload(numbers16, halves(v).data(), 256 * 2);
  vk.run({vk.launch(Kernel("places_rows", {}, d.lanes), "", {numbers, out, numbers16}, std::vector<char>(), 1)});
  std::array<int, 32 * 6> held{};
  vk.download(out, held.data(), sizeof held);
  const auto places = held.begin() + 32, second = places + 128;
  d.filter_rows = held[0] == 1;
  std::array<int, 128> all{};
  std::iota(all.begin(), all.end(), 0);
  if (held[0] == 0 || std::any_of(held.begin(), places, [&](int i) { return i != held[0]; })) {
    d.N = 16, d.K = {16}, d.filter_rows = false;
    return;
  }
  std::copy(places, second, d.filter_places.begin());
  d.second_pixel = std::is_permutation(all.begin(), all.end(), places) && std::all_of(second, held.end(), [&](int i) { return i == *second; }) ? *second : 0;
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
const Img& PackedWeights::texels(const std::string& name, const std::function<std::vector<uint16_t>()>& make) {
  const auto it = images_.find(name);
  if (it != images_.end()) return it->second;
  const std::vector<uint16_t> v = make();
  // Two rows at least: of an image with one the Mali's drivers do not tell how long it is
  const size_t row = size_t{8} * FILTER_TEXELS, rows = std::max((v.size() + row - 1) / row, size_t{2});
  Buf& memory = buffers_[name + ".texels"];
  const Img i = vk_.images(FILTER_TEXELS, static_cast<int>(rows), {{VK_FORMAT_R32G32B32A32_UINT, 16}}, &memory)[0];
  std::vector<uint16_t> all((i.at + rows * i.pitch) / 2);
  for (size_t y = 0; y * row < v.size(); ++y)
    std::copy(v.begin() + y * row, v.begin() + std::min((y + 1) * row, v.size()), all.begin() + (i.at + y * i.pitch) / 2);
  vk_.upload(memory, all.data(), all.size() * 2);
  return images_.emplace(name, i).first->second;
}
Layer PackedWeights::layer(const std::string& name) const {
  if (name.size() < 5 || name.compare(name.size() - 5, 5, ".last") != 0) return Layer(model, name);
  // behind the full-resolution block comes no other block that would read its features
  return Layer(model, name, model.blocks[std::stoi(name.substr(6))].scale == 1 ? 5 : 13);
}
#ifdef RIFE_FAULTS
// For tests: RIFE_FAULT is the start of the names of layers, such as "block.2", whose matrix or unpacked uniform filters are wrong
template <class T>
static std::vector<T> damaged(const std::string& name, std::vector<T> filter) {
  if (const char* const fault = std::getenv("RIFE_FAULT"); fault && !name.compare(0, std::strlen(fault), fault)) std::reverse(filter.begin(), filter.end());
  return filter;
}
#else
#define damaged(name, filter) filter
#endif
Bind PackedWeights::constants(const std::string& name, const std::string& part, const std::function<std::vector<float>(const Layer&)>& make, bool pairs) {
  if (!pairs) return Bind::uniform(get<float>(name + part, [&] { return damaged(name, make(layer(name))); }));
  return Bind::uniform(get<uint16_t>(name + part + ".pairs", [&] {
    std::vector<uint16_t> v = halves(make(layer(name)));
    v.resize(static_cast<size_t>(tiles(static_cast<int>(v.size()), 8)) * 8);
    return v;
  }));
}
Bind PackedWeights::fragment(const std::string& name, const Rows& r, const std::vector<int>& steps) {
  if (small(name)) return get<int8_t>(name + ".w" + std::to_string(r.size()), [&] { return fragments8(layer(name), r, vk_.d.N); });
  return get<uint16_t>(name + ".w" + std::to_string(r.size()), [&] { return damaged(name, fragments(layer(name), r, vk_.d.N, steps, vk_.d.filter_rows)); });
}
const Buf& PackedWeights::shared_filter(const std::string& name, const Rows& r, int eights) {
  return get<uint16_t>(name + ".shared" + std::to_string(r.size()),
                       [&] { return damaged(name, ::shared_filter(layer(name), r, eights, vk_.d.filter_places)); });
}
// Where the map that the layer reads has 8 bits too. With maps in fp16 the step takes the filter as fp16, and converting it cost up to half of the kernel's
// time (780M)
bool PackedWeights::small(const std::string& name) const {
  if (!model.int8 || name.compare(0, 6, "block.") != 0) return false;
  return name == "block.4.entry.1" || (name[6] > '1' && name.find(".res.") != std::string::npos);
}
Bind PackedWeights::scale(const std::string& name, const Rows& r) {
  if (r.size() > 1024) vk_.refuse(name + " exceeds the 1024 scale vectors of conv8");
  return Bind::uniform(get<float>(name + ".s" + std::to_string(r.size()), [&] { return scales(layer(name), r, vk_.d.N); }));
}
Bind PackedWeights::bias(const std::string& name, const Rows& r) {
  const auto make = [&] { return biases(layer(name), r, vk_.d.N); };
  if (vk_.d.lane_is_row()) return get<uint16_t>(name + ".b", [&] { return halves(make()); });
  return get<float>(name + ".b" + std::to_string(r.size()), make);
}

Network::ConvMap Network::shape(int hh, int ww, int channels, int margin, bool parity, bool chip, int size, bool plain) const {
  ConvMap m;
  m.size = size, m.plain = plain || vk.d.plain;
  const int M = vk.d.M;
  if (parity) hh /= 2, ww /= 2;
  if (vk.d.rows()) {  // 88 are 11 tiles of 8, which waves cannot share: one more
    const int n = ::tiles(channels, vk.d.N);
    bool shared = n <= MOST_TILES;
    for (int i = 2; i <= MOST_TILES; ++i) shared |= n % i == 0;
    if (!shared) channels = (n + 1) * vk.d.N;
  }
  m.h = hh, m.w = ww, m.values = channels, m.channels = ::tiles(channels, 16) * 16, m.margin = margin, m.parity = parity;
  m.copies = !m.plain && !vk.d.interleaved && !parity && !chip && ::tiles(hh * ww, M) * 4 < ::tiles(hh * (ww + margin) - margin, M) * 3;
  m.pitch = ww + (m.copies ? 0 : margin), m.base = margin * m.pitch + margin;
  m.plane = ::tiles(hh * m.pitch + 2 * m.base + 2 * M, 64) * 64;  // the last matrix load may start anywhere before the last pixel
  if (m.plain && layout[0] == Cuts::TEXELS)
    m.pitch = ::tiles(ww + 2 * margin, 16) * 16, m.base = margin * m.pitch + margin, m.plane = (hh + 2 * margin) * m.pitch;
  const int planes = parity ? 4 : m.copies ? 3 : 1;
  // a lane that holds a whole pixel writes its channels in one piece, 8 at a time; else the 16 x 16 values of a step lie together
  const int pixel = ::tiles(channels, 8) * 8;
  m.ps = vk.d.lane_is_row() ? pixel : 16, m.cs = vk.d.lane_is_row() ? 16 : m.plane * planes * 16;
  // the last chunk has 8 where a step of 8 reads it; the kernels of 16 x 16 also know that of 24 channels
  m.ps1 = vk.d.lane_is_row() ? pixel : channels > 16 && (channels == 24 || vk.d.cut(channels).back() == 8) ? 8 : 16;
  if (m.plain) {  // chunks of 8 channels, what a load of 16 bytes holds
    m.channels = ::tiles(channels, 8) * 8, m.ps = m.ps1 = 8, m.next = m.plane * planes * 8, m.cs = 2 * m.next;
  }
  if (vk.d.interleaved) m.channels = ::tiles(channels, 8) * 8, m.ps = m.ps1 = m.channels, m.cs = 16;  // all of a pixel side by side
  m.bytes = static_cast<size_t>(m.plane) * planes * m.channels * size, m.on_chip = chip;
  return m;
}
Network::PlaneMap Network::plane_map(int hh, int ww, int channel_groups) {
  return {vk.image((ww + 2) * channel_groups, hh + 2, VK_FORMAT_R32G32B32A32_UINT, 16, ROWS), hh, ww, ww + 2};
}
// chip: where in the on-chip memory
const Network::ConvMap& Network::map(const std::string& n, int hh, int ww, int channels, int margin, bool parity, size_t* chip, int size, bool plain) {
  const std::string key = chip ? n + ".chip" : layout[0] == Cuts::TEXELS ? n + ".texels" : n;
  const auto it = maps.find(key);
  if (it != maps.end()) return it->second;
  ConvMap m = shape(hh, ww, channels, margin, parity, chip, size, plain);
  const int high = static_cast<int>(m.bytes / 16) / m.pitch + 8;  // all planes and channels, and a lane may begin at the last row
  if (m.plain && layout[0] == Cuts::TEXELS && std::max(m.pitch, high) <= vk.d.image_size) {
    m.im = vk.images(m.pitch, high, {{VK_FORMAT_R32G32B32A32_UINT, 16}}, &m.buf)[0];
    const int pitch = static_cast<int>(m.im.pitch / 16);
    if (pitch != m.pitch) {
      m.plane = m.plane / m.pitch * pitch, m.next = m.next / m.pitch * pitch, m.cs = m.cs / m.pitch * pitch;
      m.pitch = pitch, m.base = margin * (pitch + 1);
    }
  } else {
    m.buf = chip ? vk.tile_buffer(m.bytes, *chip) : vk.buffer(m.bytes);
  }
  return maps.emplace(key, m).first->second;
}

// ------------------------------------------------------------------------------------------------------------ layers

// One 3x3 layer of planes.slang: on Adreno, whose constant registers hold a part of the filter, launches of parts[i] output channels
void Network::plane_conv(Program& p, const std::string& kernel, const std::string& role, const std::string& name, const PlaneMap& in, const PlaneMap& out,
                         const std::vector<int>& parts, int strip) {
  // In order the strips would wait for each other, which costs more than reading the map again
  strips(p, out.h, vk.d.in_order ? out.h : strip, static_cast<int>(parts.size()), [&](int l, int y, int rows) {
    int first = 0;
    for (int i = 0; i < l; ++i) first += parts[i];
    const PlaneArgs a = {out.h, out.w, y, in.pitch, out.pitch, first / 8};
    const Bind f = weights.constants(name, "." + std::to_string(first), [&](const Layer& x) { return uniform(x, ::rows(first, parts[l])); });
    return vk.launch(kernel + "_" + std::to_string(parts[l]), role, {tex(in.im, Vulkan::NEAREST), out.im, f}, a, ::tiles(out.w, 16), ::tiles(rows, 8));
  });
}

// The frame's luma, resized to the network's picture
void Network::reduce(Program& p, int slot, bool full_range) {
  const Size shown = frames.plane[0].size;
  const auto ratio = [](int a, int b) { return static_cast<float>(a) / static_cast<float>(b); };
  ReduceArgs a = {};
  a.step = {ratio(shown.w, W), ratio(shown.h, H)}, a.size = {static_cast<float>(shown.w), static_cast<float>(shown.h)};
  const auto reach = [&](float step) { return step > 1 ? weights.model.reduction_width * step : 1.f; };
  a.reach = {reach(a.step[0]), reach(a.step[1])};
  // limited range: black is 16 and white 235 of 255
  a.range = full_range ? float2{frames.gain, 0} : float2{frames.gain * frames.codes / static_cast<float>(219 << (frames.video.bits - 8)), -16.f / 219};
  a.h = H, a.w = W, a.pitch = static_cast<int>(slots[slot].luma.pitch / slots[slot].luma.texel);
  a.pairs = static_cast<int>(std::ceil(std::max(a.reach[0], a.reach[1])));  // the triangle covers at most ceil(2 x its reach) centres of texels
  const Img* planes = frames.slot[slot].plane;
  p.push_back(vk.launch(std::string(eight() ? "reduce8" : "reduce") + (frames.video.rgb ? "_rgb" : "_y"), "luma picture",
                        {tex(planes[0]), tex(planes[1]), tex(planes[2]), slots[slot].luma_memory}, a, ::tiles(W, 16), ::tiles(H, 8)));
}

// A frame whose shape is another one than that of the network's picture fills it, stretched. For a network that sees RGB, which is one as its author has
// trained and used it, it keeps its shape and is not enlarged: the picture begins with it, and the rest is black
float2 Network::to_net() const {
  const Size shown = frames.plane[0].size;
  const float2 whole = {static_cast<float>(W) / static_cast<float>(shown.w), static_cast<float>(H) / static_cast<float>(shown.h)};
  const float least = std::min({whole[0], whole[1], 1.f});
  return rgb() ? float2{least, least} : whole;
}

// The frame's colours in the network's picture. Those of video by the matrix of BT.709
void Network::reduce_rgb(Program& p, int slot, bool full_range, int chroma_location) {
  const rife_video& v = frames.video;
  const Size shown = frames.plane[0].size;
  ReduceRgbArgs a = {};
  const float step = 1 / to_net()[0], reach = step > 1 ? weights.model.reduction_width * step : 1.f;
  a.step = {step, step}, a.size = {static_cast<float>(shown.w), static_cast<float>(shown.h)}, a.reach = {reach, reach};
  a.per_colour = {1.f / static_cast<float>(1 << frames.plane[1].sub_x), 1.f / static_cast<float>(1 << frames.plane[1].sub_y)};
  a.shift = frames.chroma_shift(chroma_location);
  if (v.rgb) {
    a.red[0] = a.green[1] = a.blue[2] = frames.gain;
  } else {
    // Limited range: black is 16 and white 235 of 255, colours go from 16 to 240. y, cb, cr = sample * scale - offset
    const auto unit = static_cast<float>(1 << (v.bits - 8));
    const float y = full_range ? frames.gain : frames.gain * frames.codes / (219 * unit),
                c = full_range ? frames.gain : frames.gain * frames.codes / (224 * unit), black = full_range ? 0 : 16.f / 219,
                grey = full_range ? 128 * unit / frames.codes : 128.f / 224;
    constexpr float kRed = 0.2126f, kBlue = 0.0722f, kGreen = 1 - kRed - kBlue, cr = 2 * (1 - kRed), cb = 2 * (1 - kBlue);
    const auto row = [&](float u, float w) { return float4{y, u * c, w * c, -black - (u + w) * grey}; };
    a.red = row(0, cr), a.green = row(-kBlue * cb / kGreen, -kRed * cr / kGreen), a.blue = row(cb, 0);
  }
  a.h = H, a.w = W, a.pitch = static_cast<int>(slots[slot].luma.pitch / slots[slot].luma.texel), a.pairs = static_cast<int>(std::ceil(reach));
  const Img* planes = frames.slot[slot].plane;
  p.push_back(
      vk.launch("rgb_reduce", "colour picture", {tex(planes[0]), tex(planes[1]), tex(planes[2]), slots[slot].luma_memory}, a, ::tiles(W, 16), ::tiles(H, 8)));
}

// What the blocks above full resolution read of a new frame: its luma picture or its features on their grids
void Network::average(Program& p, int slot, bool of_features) {
  const Slot& s = slots[slot];
  const int grids = static_cast<int>(std::count_if(scales.begin(), scales.end(), [](int n) { return n > 1; }));
  AverageArgs a = {};
  a.h = H / scales[grids - 1], a.w = W / scales[grids - 1], a.side = scales[grids - 1] / (of_features ? weights.model.feature_stride : 1);
  std::vector<Bind> binds = {tex(of_features ? s.features : s.luma)};
  for (int i = 0; i < 4; ++i) {
    const Slot::Means& m = s.means[std::max(grids - 1 - i, 0)];  // the kernel does not touch those that it does not need
    const Img& to = of_features ? m.features : m.luma;
    a.pitch[i] = static_cast<int>(to.pitch / to.texel);
    binds.emplace_back(of_features ? m.features_memory : m.luma_memory);
  }
  p.push_back(vk.launch(Kernel(of_features ? "average_features" : "average_luma", {grids}), "averages", binds, a, ::tiles(a.w, 8), ::tiles(a.h, 8)));
}

void Network::features(Program& p, int slot) {
#if defined(RIFE_CUDA) || defined(RIFE_METAL)
  return tensor_features(p, slot);
#endif
  const int stride = weights.model.feature_stride;
  if (vk.d.fused_encoder() && layout[0] != Cuts::PLANE_MAPS) {
    const EncoderArgs a = {H / 2, W / 2, static_cast<int>(slots[slot].features.pitch / (eight() ? 1 : 2))};
    const bool rows = vk.d.filter_rows;  // on A40 and L40S the driver fills the lanes faster
    const Buf& f = weights.get<uint16_t>("encoder.w", [&] {
      std::vector<uint16_t> all = encoder_filters(weights.layer("encoder.1"), weights.layer("encoder.2"), weights.layer("encoder.3"));
      if (!rows) return all;
      std::vector<uint16_t> held(size_t{3} * 10 * 256, 0);
      for (int i = 0; i < static_cast<int>(all.size()); ++i)  // [layer][tap][output][input]
        held[i / 2304 * 2560 + lane_order(i / 256 % 9, i % 16, i / 16 % 16)] = all[i];
      return held;
    });
    const Buf& k = weights.get<uint32_t>("encoder.b", [&] {
      const std::vector<float> cnn0 = uniform(weights.layer("encoder.0"), ::rows(0, 16));
      std::vector<uint32_t> v(cnn0.size() / (vk.d.fp32 ? 1 : 2));
      std::memcpy(v.data(), vk.d.fp32 ? static_cast<const void*>(cnn0.data()) : halves(cnn0).data(), v.size() * 4);
      for (const char* n : {"encoder.1", "encoder.2", "encoder.3"}) {
        const std::vector<float> b = biases(weights.layer(n), ::rows(0, 16), 16);
        v.resize(v.size() + 16);
        std::memcpy(&v[v.size() - 16], b.data(), 64);
      }
      return v;
    });
    const bool small = vk.d.group_memory < 32768 || (rows && rgb() && vk.d.group_lanes < 256);
    const std::string kernel = rows ? of_input("encoder_rows") : (eight() ? "encoder8" : of_input("encoder")) + arithmetic();
    p.push_back(vk.launch(Kernel(small ? kernel + "_small" : kernel, {static_cast<int>(vk.d.places), stride}, vk.d.lanes), "encoder",
                          {tex(slots[slot].luma, Vulkan::NEAREST_BORDER), slots[slot].features_memory, f, Bind::uniform(k)}, a,
                          ::tiles(W / 2, small ? SMALL_W : ENCODER_W), ::tiles(H / 2, small ? SMALL_H : ENCODER_H)));
    return;
  }
  if (layout[0] != Cuts::PLANE_MAPS) {
    const auto half_map = [&](const char* n) { return &map(n, H / 2, W / 2, 16, 1, false, nullptr, 2, true); };
    const ConvMap* m[2] = {half_map("encoder a"), half_map("encoder b")};
    const PlaneArgs a = {H / 2, W / 2, 0, 0, m[0]->pitch, 0, m[0]->base, m[0]->next / 8};
    const Bind first = weights.constants("encoder.0", "", [](const Layer& x) { return uniform(x, rows(0, 16)); }, !vk.d.fp32);
    p.push_back(vk.launch(of_input("enc0_conv") + arithmetic(), "encoder", {tex(slots[slot].luma, Vulkan::NEAREST_BORDER), m[0]->buf, first}, a,
                          ::tiles(W / 2, 16), ::tiles(H / 2, 8)));
    for (int i = 0; i < 2; ++i) conv(p, "lrelu", "encoder", "encoder." + std::to_string(i + 1), *m[i], m[1 - i], rows(0, 16), taps(*m[i], 1));
    conv(p, "features", "encoder", "encoder.3", *m[0], nullptr, rows(0, stride == 1 ? 16 : 4), stride == 1 ? parity_taps(*m[0]) : taps(*m[0], 1), slot);
    return;
  }
  const PlaneArgs a = {H / 2, W / 2, 0, half[0].pitch, half[0].pitch, 0};
  const uint32_t gx = ::tiles(W / 2, 16), gy = ::tiles(H / 2, 8);
  const Bind first = weights.constants("encoder.0", "", [](const Layer& x) { return uniform(x, rows(0, 16)); });
  p.push_back(vk.launch(of_input("enc0"), "encoder", {tex(slots[slot].luma, Vulkan::NEAREST_BORDER), half[0].im, first}, a, gx, gy));
  for (int i = 0; i < 2; ++i)
    plane_conv(p, "enc_conv", "encoder", "encoder." + std::to_string(i + 1), half[i], half[1 - i], {8, 8}, layout[1] ? layout[1] : STRIP_ENC);
  const Bind last = weights.constants("encoder.3", "", [&](const Layer& x) { return stride == 1 ? uniform_transposed(x) : uniform(x, rows(0, 4)); });
  p.push_back(vk.launch(stride == 1 ? "enc3" : "enc3_half", "encoder", {tex(half[0].im, Vulkan::NEAREST), slots[slot].features, last}, a, gx, gy));
}

// A layer without matrix steps (plain.slang)
void Network::plain(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out, const Rows& r,
                    ConvArgs a, int k) {
  const int CO = mode == "features" ? 4 : 8;
  // Blocks that read means of the features see what fp16 sums lose in this layer: 59 instead of 62 dB (4K film, 720 lines), for 2% of a frame
  const bool wide = vk.d.fp16 && weights.model.area_inputs && name == "encoder.1";
  a.chunks = in.channels / 8, a.cs = in.next / 8;
  // Lanes share a sum, so that none has more than about 9 steps in a row, each of which waits for the one before, and small layers get more lanes still. Where
  // the taps are neighbours and the map keeps the whole GPU busy, a lane walks the filter alone: the pixels of a column share what they load
  const bool texels = in.im.i;
  constexpr int kRows = 4;  // P in plain.slang
  const int steps = a.taps * a.chunks, tiles = ::tiles(a.cout, CO), lanes = ::tiles(a.h, kRows) * a.w * tiles, enough = vk.d.busy * 64;
  const bool dense = !texels && a.taps == 9 && a.off[0][0] == -1 && a.off[0][1] == 1 && a.off[0][2] == -a.pitch && a.off[0][3] == a.pitch;
  int parts = 1;
  if (texels)  // a Mali has other waves to compute while one waits: lanes only share a sum where there are too few of them
    while (parts < 32 && lanes * parts * 5 < enough * 3) parts *= 2;
  else
    while (!(dense && lanes >= enough) && parts < 32 && (steps >= parts * 12 || lanes * parts * 5 < enough * 2)) parts *= 2;
  int across = parts == 1 && !texels ? 32 : a.w <= 16 ? a.w : 8, outs = 1;
  if (given[0] && given[1]) across = given[0], parts = given[1];
  constexpr int kLargest = 256;  // lanes of a group: 8 pixels, 32 parts
  const bool fits = given[2] >= std::max(4, vk.d.least_lanes) && given[2] <= vk.d.most_lanes && given[2] * vk.d.most_waves >= kLargest;
  const int wave = vk.d.sets_lanes && fits ? given[2] : 0;
  const bool pointers = in.buf.address && !texels && (given[2] == 2 || ((!given[2] || wave) && vk.d.pointers));
  while (parts > 1 &&
         (across * parts > vk.d.group_lanes || static_cast<size_t>(across) * parts * kRows * CO * (wide || !vk.d.fp16 ? 4 : 2) > vk.d.group_memory))
    parts /= 2;
  // Apply this after tuning and the device limits so that the partition of the sum stays exactly the same.
  const bool residual = mode == "res";
  if (residual) across = residual_width(across, parts);
  // Tiles of outputs that read the same pixels. AMD's waves load a filter once for all lanes, if the group has only one tile and the lanes do not share it
  for (int i = 2; (parts > 1 || pointers || texels) && across * parts * i <= 128; i += residual ? i : 1)
    if (tiles % i == 0) outs = i;
  const std::string filter = name + ".plain" + std::to_string(r.size());
  const auto pack = [&] { return plain_filter(weights.layer(name), r, CO, vk.d.fp16 && !wide); };
  const Buf& b = weights.get<float>(name + ".b" + std::to_string(r.size()), [&] { return biases(weights.layer(name), r, CO); });
  std::vector<Bind> binds;
  if (texels) {  // places as row * 65536 + column
    const auto place = [&](int i) {
      const int row = static_cast<int>(std::floor(static_cast<double>(i) / in.pitch + 0.5));
      return row * 65536 + i - row * in.pitch;
    };
    for (int i = 0; i < 4; ++i) a.off[0][i] = place(a.off[0][i]);
    a.base = place(a.base), a.pitch = 65536, a.cs = place(a.cs);
    binds = {tex(in.im, Vulkan::NEAREST), tex(weights.texels(filter, pack), Vulkan::NEAREST), b};
  } else {
    const Buf& f = weights.get<uint16_t>(filter, pack);
    a.x_at = in.buf.address, a.f_at = f.address;
    binds = {in.buf, f, b};
  }
  if (out) {
    a.obase = out->base, a.opitch = out->pitch, a.oplane = out->parity ? out->plane : 0, a.ocs = out->next / 8;
    binds.emplace_back(out->buf);
  } else if (mode == "features") {
    a.level_pitch[0] = half_at(slots[k].features.pitch);
    binds.emplace_back(slots[k].features_memory);
  } else {
    a.level_pitch[0] = half_at(flow[k].pitch), a.level_pitch[1] = half_at(mask[k].pitch);
#if defined(__EMSCRIPTEN__) || defined(RIFE_CUDA) || defined(RIFE_METAL)
    for (const Img* to : {&flow[k], &mask[k]}) binds.push_back(Bind::part(level[k], to->at, to->pitch * to->h));
    if (mode == "last")
      for (const Img& to : g[k]) binds.push_back(Bind::part(level[k], to.at, to.pitch * to.h));
#else
    a.level_at = {half_at(flow[k].at), half_at(g[k][0].at), half_at(g[k][1].at), half_at(mask[k].at)};
    binds.emplace_back(level[k]);
#endif
  }
  const int shared_sums = parts == 1 ? 1 : across * parts * outs * kRows * CO / 4, gx = ::tiles(a.w, across), gy = ::tiles(a.h, kRows), gz = tiles / outs;
  const bool in_buffer = parts > 1 && vk.d.shared_in_buffer;
  if (in_buffer) {
    const size_t bytes = size_t{16} * shared_sums * gx * gy * gz;  // the kernel may have to sum in fp32 (web/src/rife.ts)
    if (shared.size < bytes) shared = vk.buffer(bytes);
    binds.resize(7, binds[0]);  // the kernel does not name those between
    binds.emplace_back(shared);
  }
  p.push_back(
      vk.launch(Kernel("plain_" + mode + (wide ? "_wide" : "") + (pointers ? "_pointers" : "") + (texels ? "_texels" : "") + (in_buffer ? "_in_buffer" : ""),
                       {a.chunks, across * parts * outs, across, parts, outs, dense && parts == 1, shared_sums}, wave),
                role, binds, a, gx, gy, gz));
}

// One layer. rows: the output channels in the order of the kernel. out: nullptr for a `last`, which writes the maps of block k
void Network::conv(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out, const Rows& r,
                   const std::vector<int>& off, int k, [[maybe_unused]] int next_dilation) {
  const std::string layer =
      (in.plain && !vk.d.plain ? "plain " : "") + mode + " " + std::to_string(in.values) + " " + std::to_string(r.size()) + " " + std::to_string(off.size());
  const int places = in.h * in.w;
  const size_t first = p.size();
  given = eight() ? Cuts::Cut{} : cut(layer, places, false);  // timed with fp16
#if defined(RIFE_CUDA) || defined(RIFE_METAL)
  tensor(p, mode, role, name, in, out, r, off, k);
#else
  matrix(p, mode, role, name, in, out, r, off, k, next_dilation);
#endif
  for (size_t i = first; i < p.size() && !eight(); ++i) p[i].layer = layer, p[i].places = places;
}

// With conv_shared.slang, if it can compute the layer and is the faster way. Limits and shapes are measured inside of frames, on a
// Quadro RTX 6000 (busy 360) and an A40 (420)
bool Network::through_group_memory(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out,
                                   const Rows& given_rows, const std::vector<int>& off, int k) {
  const Device& d = vk.d;
  const bool res = mode == "res", flow_only = mode == "flow";
  if (!d.rows() || !d.second_pixel || !d.addresses || eight() || given[0] || in.copies || in.parity || !(res || flow_only || mode == "last")) return false;
  if (res && (off.back() != in.pitch + 1 || out->copies || out->parity)) return false;  // dilated
  constexpr int kColumns = 18, kLanes = 32;                                             // conv_shared.slang
  const int eights = in.channels / 8 - (in.ps1 == 8 ? 1 : 0);
  Rows r = flow_only ? close_rows(given_rows) : given_rows;
  if (res) r.resize(static_cast<size_t>(eights) * 8, -1);
  const int tiles_out = static_cast<int>(r.size()) / 8, across = ::tiles(in.w, 16);
  const int all = across * in.h * tiles_out;  // tiles of 16 pixels and 8 output channels
  const float load = static_cast<float>(all) / static_cast<float>(d.busy);
  if (load < (!res ? 10 : eights > 16 ? 5 : tiles_out % 3 ? 3 : 2)) return false;
  // Rows per group, rows and tiles of output channels per wave, waves side by side. Few tiles: smaller groups, which still fill the GPU
  auto [high, mt, nt, wide] = res && load < 3      ? std::array{4, 2, 1, 3}
                              : res && load < 5    ? std::array{4, 4, 1, 4}
                              : res && eights > 16 ? std::array{2, 1, 2, 2}
                              : flow_only          ? std::array{2, 2, 2, 4}
                                                   : std::array{4, 4, 2, 4};
  if (nt == 2 && tiles_out % 3 == 0) nt = 3;
  if (tiles_out % nt) nt = 1;
  if (!res && load > 30) wide = 8;
  while (tiles_out % (nt * wide)) --wide;
  if (wide == 1) mt = std::max(1, high / 2);  // at least two waves share a window
  const int window = (high + 2) * kColumns * (eights | 1), lanes = high / mt * wide * kLanes;
  if (static_cast<size_t>(window) * 16 > d.group_memory || lanes > d.group_lanes) return false;
  ConvArgs a = {};
  a.h = in.h, a.w = in.w, a.pitch = in.pitch, a.base = in.base, a.cs = in.cs;
  const Buf& f = weights.shared_filter(name, r, eights);
  a.x_at = in.buf.address, a.f_at = f.address;
  std::vector<Bind> binds = {weights.bias(name, r)};
  if (res) {
    a.obase = out->base, a.opitch = out->pitch, a.ocs = out->cs;
    binds.insert(binds.end(), 2, out->buf);
  } else {
    const Img* const to[] = {&flow[k], &g[k][0], &g[k][1], &mask[k]};
    for (int i = 0; i < 4; ++i) a.level_at[i] = half_at(to[i]->at);
    a.level_pitch[0] = half_at(flow[k].pitch), a.level_pitch[1] = half_at(mask[k].pitch);
    binds.insert(binds.end(), 2, level[k]);
  }
  const auto narrow = [](const ConvMap& m) { return m.ps1 == 8 ? m.channels / 16 - 1 : 0; };
  p.push_back(vk.launch(Kernel("conv_shared_" + mode, {lanes, nt, mt, high, eights, narrow(in), res ? narrow(*out) : 0, window, d.second_pixel}, kLanes), role,
                        binds, a, across, ::tiles(in.h, high), tiles_out / (nt * wide)));
  return true;
}

void Network::matrix(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out,
                     const Rows& r, const std::vector<int>& off, int k, int next_dilation) {
  if (through_group_memory(p, mode, role, name, in, out, r, off, k)) return;
  const Device& d = vk.d;
  const bool rows = d.rows();
  const int cout = static_cast<int>(r.size()), taps = off.size() == 9 ? 9 : 4;
  if (in.plain) {
    ConvArgs a = {};
    a.h = in.h, a.w = in.w, a.pitch = in.pitch, a.base = in.base, a.cout = cout, a.taps = taps;
    a.off[0] = taps == 9 ? int4{off[3], off[5], off[1], off[7]} : int4{off[2], off[13], off[1], off[14]};
    return plain(p, mode, role, name, in, out, r, a, k);
  }
  const int chunks = in.channels / 16 + (in.rest.b ? 1 : 0);
  const int mtiles = in.tiles(d.M), ntiles = ::tiles(out && rows ? out->values : cout, d.N);
  const int steps = taps * chunks, waves = mtiles * ntiles;
  const int parts = d.lane_is_row() ? std::min(steps, ((given[0] ? given[0] : WAVES) + waves - 1) / waves) : 1;
  const std::vector<int> inputs = d.cut(std::max(in.values, 16));  // a map has at least one chunk of 16
  const int rest = std::count(inputs.begin(), inputs.end(), 8);
  int nt = 1, split = 1, across = 1;  // Cuts
  if (!d.lane_is_row()) {
    // A layer that is too small to keep the GPU busy has the steps of its tiles spread over up to 8 waves
    const bool large = d.busy > 300;  // the shapes of smaller GPUs are measured on a Radeon 780M (busy 144)
    const int same_taps = mode == "last" ? 64 / d.N : mode == "flow" ? 32 / d.N : ntiles;  // tiles of channels
    const float load = static_cast<float>(waves) / static_cast<float>(d.busy);
    if (rows && load < 2) {  // measured inside of frames, on a Quadro RTX 6000 (busy 360, filter_rows), an A40 and an L40S (420 and 710)
      nt = load < 0.6f ? 1 : 2, split = d.filter_rows && load >= 1.4f ? 4 : 8, across = 8 / split;
    } else if (rows && d.filter_rows) {
      nt = load < 4.4f ? 2 : load < 10 || !out ? 4 : 8, across = 4;
    } else if (rows) {
      nt = ntiles % 4 ? 3 : 4, split = chunks == 1 ? 2 : rest || load >= 12 ? 1 : 3, across = 2;  // one chunk: too few steps for three
    } else {
      nt = ntiles % 2 == 0 && waves * 3 >= d.busy * 2 ? 2 : 1;
      if (waves * 3 < d.busy)
        split = 8;
      else if (waves * 3 < d.busy * 2)
        split = 6;
      else if (waves / nt * 4 < d.busy * (large ? 5 : 12))
        split = 3, across = 2;
      else if (!large)
        across = 2;
    }
    // the waves share the tiles evenly: some more per wave if that makes it so, else fewer
    const int most = rows ? MOST_TILES : 4;  // acc in conv.slang and conv8.slang
    int more = nt;
    while (more <= most && same_taps % more) ++more;
    if (more <= most) nt = more;
    while (same_taps % nt) --nt;
    if (nt > 4) across = 1;
    if (given[0] && given[0] <= most && same_taps % given[0] == 0) nt = given[0], split = given[1], across = given[2];
    const int max_waves = d.group_lanes / d.lanes;
    const int shared_waves = static_cast<int>(d.group_memory / (sizeof(float) * nt * d.M * d.N));
    // A map of 1024 x 1024 pixels plus margins takes more than 65535 groups of two 8-row steps.
    const int least = std::min(max_waves, ::tiles(mtiles, 65535));
    split = std::min(split, std::max(1, std::min(max_waves, shared_waves) / least));
    across = std::clamp(across, least, (split > 1 ? std::min(max_waves, shared_waves) : max_waves) / split);
  }
  Rows padded = r;
  padded.resize(static_cast<size_t>(ntiles) * d.N, -1);
  const int target = !out ? 0 : out->parity ? 1 : out->copies ? 2 : out->pitch == in.pitch && !in.copies && !d.lane_is_row() ? 3 : 0;
  // constants that the 64-wide kernels do not use stay the same: every other set of values is one more pipeline, 0.4 s of compiling on a phone
  std::vector<int> shape = d.lane_is_row() ? std::vector<int>{d.lanes, 1, 1, 0, target, 0, 1, 1}
                                           : std::vector<int>{split * across * d.lanes,
                                                              nt,
                                                              chunks - rest,
                                                              rows ? int{d.filter_rows} : static_cast<int>(d.places),
                                                              target,
                                                              !out || out->ps1 == 16 ? 0 : out->channels / 16 - 1,
                                                              split,
                                                              split > 1 ? split * across * nt * d.M * d.N : 1};
  if (rows) shape.insert(shape.end(), {rest});
  const std::string step = "_" + d.shape();
  const Bind f = weights.fragment(name, padded, eight() ? std::vector<int>() : inputs), b = eight() ? weights.scale(name, padded) : weights.bias(name, padded);
  MatrixArgs args = {};
  for (size_t i = 0; i < off.size(); ++i) args.off[i / 4][i % 4] = off[i];
  args.h = in.h, args.w = in.w, args.pitch = in.pitch, args.inv_pitch = 1.f / static_cast<float>(in.pitch);
  args.base = in.base, args.taps = taps, args.mtiles = mtiles, args.ps1 = in.ps1;
  args.map.cs = in.cs, args.map.parts = parts, args.map.cout = cout;
  if (parts > 1)  // it writes no map, so that one pipeline does for all layers
    p.push_back(vk.launch(Kernel("conv_partial" + step, {d.lanes}, d.lanes), role, {in.buf, f, sums}, args, mtiles, ntiles, parts));
  // The reduction reads the partial sums in place of the filter. Only the mixed 8/16-bit input needs another buffer.
  std::vector<Bind> binds = {in.buf, parts > 1 ? Bind(sums) : f, b};
  if (in.rest.b) binds.emplace_back(in.rest);
  if (out) {
    args.map.obase = out->base, args.map.opitch = out->pitch, args.map.oplane = out->parity || out->copies ? out->plane : 0,
    args.map.ocopies = out->copies ? next_dilation : 0, args.map.stride = d.lane_is_row() ? out->ps : out->cs;
    binds.emplace_back(out->buf);
  } else if (d.lane_is_row()) {
    for (const Img* i : {&flow[k], &mask[k], &g[k][0], &g[k][1]}) binds.emplace_back(*i);
  } else {
    args.level = {};
    args.level.cs = in.cs;
    const Img* to[] = {&flow[k], &g[k][0], &g[k][1], &mask[k]};
    for (int i = 0; i < 4; ++i) args.level.level_at[i] = half_at(to[i]->at);
    args.level.level_pitch[0] = half_at(flow[k].pitch), args.level.level_pitch[1] = half_at(mask[k].pitch);
    binds.emplace_back(level[k]);
    if (eight() && mode == "last") {
      binds.emplace_back(level[k]);
      args.level.level_at[1] = static_cast<int>(g[k][0].at), args.level.level_at[2] = static_cast<int>(g[k][1].at),
      args.level.feature_pitch = static_cast<int>(g[k][0].pitch);
    }
  }
  std::string kernel = (parts > 1 ? "sum_" : "conv_") + mode + step;
  if (eight())  // conv8.slang: bits of the map, the filter, the output
    kernel = "conv8_" + mode + "_" +
             (in.rest.b      ? "24"
              : in.size == 1 ? "8"
                             : "16") +
             "_" + (weights.small(name) ? "8" : "16") + "_" +
             (out              ? out->size == 1 ? "8" : "16"
              : mode == "last" ? "8"
                               : "16");
  p.push_back(vk.launch(Kernel(kernel, shape, d.lanes), role, binds, args, ::tiles(mtiles, across), ntiles / nt, parts == 1 ? 1 : mode == "last" ? 4 : 8));
  p.back().same_submit = parts > 1 && maps_begin;
}

// ------------------------------------------------------------------------------------------------------------ blocks

// The maps whose sum is the flow behind block `k` above full resolution, each times its scale
std::vector<std::pair<const Img*, float>> Network::flows(int k) const {
  std::vector<std::pair<const Img*, float>> all;
  if (weights.model.area_inputs && k > 0) all.emplace_back(&before[k], static_cast<float>(scales[k]));
  for (int j = weights.model.area_inputs ? std::max(k, 0) : 0; j <= k; ++j) all.emplace_back(&flow[j], static_cast<float>(scales[j]));
  return all;
}

void Network::input(Program& p, int k, int slot0, int slot1, const ConvMap& cat) {
  const bool area = weights.model.area_inputs;
  const Slot &s0 = slots[slot0], &s1 = slots[slot1];
  const int s = scales[k], hk = H / s, wk = W / s;
  InputArgs a = {{}, s, hk, wk, cat.pitch, cat.plane, cat.base, cat.ps, cat.cs, cat.ps1, cat.next, 0, 0};
  std::vector<Bind> binds;
  if (area)
    binds = {tex(s0.means[k].luma), tex(s1.means[k].luma), tex(s0.means[k].features), tex(s1.means[k].features)};
  else
    binds = {tex(s0.luma), tex(s1.luma), tex(s0.features), tex(s1.features)};
  binds.emplace_back(eight() ? cat.rest : cat.buf);
  if (k)
    for (const Img* i : {&mask[k - 1], &g[k - 1][0], &g[k - 1][1]}) binds.push_back(tex(*i));
  const auto read = flows(k - 1);
  for (size_t j = 0; j < read.size(); ++j) binds.push_back(tex(*read[j].first)), a.sj[static_cast<int>(j)] = read[j].second;
  if (area && k) binds.emplace_back(before_memory[k]), a.before_pitch = static_cast<int>(before[k].pitch / before[k].texel);
  if (eight()) binds.emplace_back(cat.buf);
  const Kernel kernel((area ? "input_area_n" : eight() ? "input8_n" : of_input("input_n")) + std::to_string(read.size()), {weights.model.feature_stride});
  p.push_back(vk.launch(kernel, block(k, "input"), binds, a, ::tiles(wk, 16), ::tiles(hk, 8)));
  p.back().time_at = offsetof(InputArgs, tstep);
}

// What the full-resolution block reads, in the order of warped.slang: the pictures, mask and features of the block before it, its flows and their four scales
std::vector<Bind> Network::warped(int k, int slot0, int slot1, float* scale) {
  const Slot &s0 = slots[slot0], &s1 = slots[slot1];
  std::vector<Bind> binds = {tex(s0.luma), tex(s1.luma), tex(s0.features), tex(s1.features), tex(mask[k - 1]), tex(g[k - 1][0]), tex(g[k - 1][1])};
  const auto read = flows(k - 1);
  for (int j = 0; j < 4; ++j) {
    const auto& [map, its_scale] = read[std::min<size_t>(j, read.size() - 1)];  // the kernel does not touch those that it does not need
    binds.push_back(tex(*map)), scale[j] = its_scale;
  }
  return binds;
}

#ifndef RIFE_CUDA
// Input and entry.0 for a picture with three colours, with conv_shared.slang if the lanes are right for it. Above full resolution a block that reads the flows
// of the blocks before it; block 0 reads little and is small
bool Network::shared_head(Program& p, const std::string& role, const std::string& name, int k, int slot0, int slot1, const ConvMap& out) {
  const int s = scales[k], tiles_out = out.channels / 8;
  if (!vk.d.rows() || !vk.d.second_pixel || eight() || !rgb() || !k || (s > 1 && weights.model.area_inputs)) return false;
  constexpr int kLanes = 32, kHigh = 4, kInputs = 4, kWindow = (2 * kHigh + 1) * 33 * (kInputs + 1);  // [row][column][8 channels], one place unused
  constexpr int wide = 2;
  if (wide * kHigh * kLanes > vk.d.group_lanes || kWindow * 16 > vk.d.group_memory) return false;
  const int nt = tiles_out / wide;  // all of them in one group: what it computes for its window serves once
  // A small map leaves the GPU short of groups: then two kernels are as fast or faster (block 1 with the released scales, on a Quadro RTX 6000)
  if (layout[0] == Cuts::SEPARATE || tiles_out % wide || nt > 4 ||
      (layout[0] != Cuts::FUSED && s > 1 && ::tiles(W / s / 2, 16) * (H / s / 2) * tiles_out < 5 * static_cast<int>(vk.d.busy)))
    return false;
  HeadArgs a = {{}, H / s / 2, W / s / 2, out.pitch, 0, out.plane, out.base, 0, 0, s, out.cs};
  std::vector<Bind> binds = warped(k, slot0, slot1, &a.sj[0]);
  binds.insert(binds.begin() + 4, {out.buf, weights.shared_filter(name, rows(0, out.channels), kInputs)});
  binds.push_back(weights.bias(name, rows(0, out.channels)));
  const Kernel kernel(
      s == 1 ? "conv_shared_head" : "conv_shared_cells",
      {wide * kHigh * kLanes, nt, 1, kHigh, kInputs, weights.model.feature_stride, static_cast<int>(flows(k - 1).size()), kWindow, vk.d.second_pixel}, kLanes);
  p.push_back(vk.launch(kernel, role, binds, a, ::tiles(a.w, 16), ::tiles(a.h, kHigh)));
  p.back().time_at = offsetof(HeadArgs, tstep);
  return true;
}
#endif

// Input and entry.0 of the full-resolution block, or `count` rows of its output from y0. pitch, plane, base: HeadArgs
void Network::head(Program& p, int k, int slot0, int slot1, const std::string& kernel, const Bind& out, int pitch, int plane, int base, int y0, int count,
                   int next) {
  HeadArgs a = {{}, H / 2, W / 2, pitch, 0, plane, base, next, y0};
  const Bind filter = weights.constants(
      at(k) + "entry.0", "",
      [&](const Layer& l) {
        std::vector<float> f;
        uniform_filter(f, l, rows(0, 12));
        if (weights.model.blocks[k].image_stem) uniform_filter(f, weights.layer(at(k) + "maps"), rows(0, 12));
        for (int i = 0; i < 12; ++i) f.push_back(l.bias(i));
        return f;
      },
      plane && !vk.d.fp32);
  std::vector<Bind> binds = warped(k, slot0, slot1, &a.sj[0]);
  binds.insert(binds.begin() + 4, {out, filter});
  // A lane passes nine vectors of four halves to its neighbours in head.slang, or only two for an image stem.
  const int height = vk.d.group_lanes < 256 || (!weights.model.blocks[k].image_stem && vk.d.group_memory < 256 * 9 * 8) ? 8 : 16;
  p.push_back(
      vk.launch(Kernel(kernel + (plane ? arithmetic() : ""), {weights.model.feature_stride, static_cast<int>(flows(k - 1).size()), height, 16 * height}),
                block(k, "input + entry.0"), binds, a, ::tiles(W / 2, 15), ::tiles(count ? count : H / 2, height - 1)));
  p.back().time_at = offsetof(HeadArgs, tstep);
}

void Network::coarse_block(Program& p, int k, bool last, int slot0, int slot1) {  // last: only its flow and mask are read
  const Block& b = weights.model.blocks[k];
  const int in = vk.d.plain ? 8 : vk.d.K.back();  // channels that the smallest step reads
  const int s = scales[k], hk = H / s, wk = W / s, mid = ::tiles(b.entry, in) * in, c = b.width, n = static_cast<int>(b.dilations.size());
  const int margin = n ? *std::max_element(b.dilations.begin(), b.dilations.end()) : 1;
  // Maps larger than the 1 MB cache go to the on-chip memory if they fit, where a frame overwrites them block by block
  const int layers = eight() && k > 1 ? 1 : 2;  // bytes per value: blocks 0 and 1 keep fp16, their maps are small and need the precision
  struct {
    std::string name;
    int h, w, channels, margin;
    bool parity;
    int size;
  } const wanted[] = {{at(k) + "cat", hk, wk,
                       !k || eight()        ? 16
                       : rgb()              ? 32
                       : vk.d.lane_is_row() ? 32
                                            : 24,
                       1, true, eight() ? 1 : 2},
                      {at(k) + "mid", hk / 2, wk / 2, mid, 1, true, 2},
                      {at(k) + "x", hk / 4, wk / 4, c, margin, false, layers},
                      {at(k) + "y", hk / 4, wk / 4, c, margin, false, layers},
                      {at(k) + "z", hk / 4, wk / 4, c, margin, false, 2}};
  const int count = layers == 1 && n ? 5 : 4;  // z: what `last` reads has 16 bits in every block
  size_t bytes = maps_begin, from = maps_begin;
  for (int i = 0; i < count; ++i)
    bytes += shape(wanted[i].h, wanted[i].w, wanted[i].channels, wanted[i].margin, wanted[i].parity, true, wanted[i].size).bytes + kChipAlignment;
  const bool local = layout[0] == Cuts::ON_CHIP || (!layout[0] && static_cast<size_t>(hk) * wk * 64 > (2 << 20));
  // margins writes whole groups of eight halves. A row has ps channels, a plain map has separate planes of eight.
  const bool fits = !eight() && (vk.d.lane_is_row() || (vk.d.plain && layout[0] != Cuts::TEXELS)) && bytes <= vk.tile_heap();
  size_t* const chip = local && fits ? &from : nullptr;
  const size_t first = p.size();
  const ConvMap* made[5];
  for (int i = 0; i < count; ++i)
    made[i] = &map(wanted[i].name, wanted[i].h, wanted[i].w, wanted[i].channels, wanted[i].margin, wanted[i].parity, chip, wanted[i].size);
  if (eight() && !made[0]->rest.b) maps.at(wanted[0].name + (chip ? ".chip" : "")).rest = vk.buffer(static_cast<size_t>(made[0]->plane) * 4 * 16);
  const ConvMap &cat = *made[0], &m = *made[1], *const x[2] = {made[2], made[3]}, &end = count == 5 ? *made[4] : *x[n & 1];
  for (const ConvMap* i : {&cat, &m, x[0], x[1]})
    if (i->on_chip) {
      const MarginArgs a = {i->h, i->w, i->pitch, i->base, i->plane, i->parity ? 4 : 1, i->plain ? i->channels : i->ps, i->ps, i->next};
      p.push_back(vk.launch("margins", block(k, "margins"), {i->buf}, a, ::tiles(a.plane * a.planes, 128)));
      p.back().parallel = i != x[1];
    }
  if (!shared_head(p, block(k, "input + entry.0"), at(k) + "entry.0", k, slot0, slot1, m)) {
    input(p, k, slot0, slot1, cat);
    conv(p, "lrelu", block(k, "entry.0"), at(k) + "entry.0", cat, &m, rows(0, mid), stride2(cat));
  }
  conv(p, "lrelu", block(k, "entry.1"), at(k) + "entry.1", m, x[0], rows(0, c), stride2(m), k, n ? b.dilations[0] : 1);
  for (int j = 0; j < n; ++j) {
    conv(p, "res", block(k, "resconv"), at(k) + "res." + std::to_string(j), *x[j & 1], j + 1 == n ? &end : x[~j & 1], rows(0, c), taps(*x[0], b.dilations[j]),
         k, j + 1 < n ? b.dilations[j + 1] : 1);
  }
  const bool flow_only = last && !vk.d.lane_is_row();
  conv(p, flow_only ? "flow" : "last", block(k, "last"), at(k) + "last", end, nullptr, flow_only ? flow_rows(13) : level_rows(), parity_taps(*x[0]), k);
  if (chip)
    for (size_t i = first + 1; i < p.size(); ++i) p[i].same_submit = true;
}

void Network::full_resolution_block(Program& p, int k, int slot0, int slot1) {
  if (layout[0] != Cuts::PLANE_MAPS) return full_resolution_matrix(p, k, slot0, slot1);
  if (!quarter[0].im.i)
    for (PlaneMap& m : quarter) m = plane_map(H / 4, W / 4, 3);
  const PlaneMap &m = half[0], *x = quarter;
  const Block& b = weights.model.blocks[k];
  head(p, k, slot0, slot1, b.image_stem ? "b4_stem" : of_input("b4_head"), m.im, m.pitch, 0, 0);
  plane_conv(p, "b4_conv1", block(k, "entry.1"), at(k) + "entry.1", m, x[0], {16, 8}, layout[1] ? layout[1] : STRIP_CONV1);
  const int n = static_cast<int>(b.dilations.size());
  for (int j = 0; j < n; ++j)
    plane_conv(p, "b4_res", block(k, "resconv"), at(k) + "res." + std::to_string(j), x[j & 1], x[~j & 1], {8, 8, 8}, layout[2] ? layout[2] : STRIP_RES);
  const PlaneMap& last = x[n & 1];
  const bool cell = b.output_stride == 4;  // one place of the output per place of the map, not 4 x 4 in four launches
  for (int par = 0; par < (cell ? 1 : 4); ++par) {
    const Bind f = weights.constants(at(k) + "last", std::to_string(par), [&](const Layer& l) { return uniform(l, cell ? cell_rows() : frame_rows(par)); });
    p.push_back(vk.launch(cell ? "b4_last_cell" : "b4_last", block(k, "last"), {tex(last.im, Vulkan::NEAREST), f, flow[k], mask[k]},
                          LastArgs{H / 4, W / 4, last.pitch, par}, ::tiles(W / 4, 16), ::tiles(H / 4, 8)));
    p.back().parallel = !cell && par < 3;
  }
}

// The same on 16-wide matrix steps and in plain arithmetic: maps of 24 channels, and flow and mask per frame pixel in images
void Network::full_resolution_matrix(Program& p, int k, int slot0, int slot1) {
  const Block& b = weights.model.blocks[k];
  const int hk = H / 4, wk = W / 4, n = static_cast<int>(b.dilations.size()), size = eight() ? 1 : 2;
  const auto quarter_map = [&](const char* name, int bytes) { return &map(at(k) + name, hk, wk, 24, 1, false, nullptr, bytes, vk.d.lane_is_row()); };
  const ConvMap &m = map(at(k) + "mid", H / 2, W / 2, 16, 1, true, nullptr, size, vk.d.lane_is_row()), *x[2] = {quarter_map("x", size), quarter_map("y", size)},
                &end = eight() && n ? *quarter_map("z", 2) : *x[n & 1];  // what `last` reads has 16 bits
  if (b.image_stem || !shared_head(p, block(k, "input + entry.0"), at(k) + "entry.0", k, slot0, slot1, m))
    head(p, k, slot0, slot1,
         b.image_stem ? "b4_stem_conv"
         : eight()    ? "b4_head8_conv"
                      : of_input("b4_head_conv"),
         m.buf, m.pitch, m.plane, m.base, 0, 0, m.next);
  conv(p, "lrelu", block(k, "entry.1"), at(k) + "entry.1", m, x[0], rows(0, 24), stride2(m));
  const std::vector<int> taps3 = taps(*x[0], 1);
  for (int j = 0; j < n; ++j)
    conv(p, "res", block(k, "resconv"), at(k) + "res." + std::to_string(j), *x[j & 1], j + 1 == n ? &end : x[~j & 1], rows(0, 24), taps3);
  if (b.output_stride == 4)
    conv(p, "cell", block(k, "last"), at(k) + "last", end, nullptr, rows(0, 5), taps3, k);
  else
    conv(p, "flow", block(k, "last"), at(k) + "last", end, nullptr, flow_rows(5), parity_taps(*x[0]), k);
}

// ------------------------------------------------------------------------------------------------------------ output

// The bindings and arguments of flow.slang: the flow after block `last`, from the maps of the blocks or from what the correction has stored of it, with the
// correction of level `level` (0, 1, 2: at 1 / 1, 1 / 2, 1 / 4) or without (-1). Returns its constants
std::vector<int> Network::flow_sources(int last, bool stored, int level, std::vector<Bind>& binds, FlowArgs& a) {
  // The full-resolution block has a place of its own. If its flow comes on the grid of its layers, what is stored has it too, else what is stored does not
  const int grid = weights.model.blocks[last].output_grid(), fine = scales[last] > 1 || (stored && grid > 1) ? 0 : grid;
  const auto coarse = flows(scales[last] == 1 ? last - 1 : last);
  for (int j = 0; j < 4; ++j) {
    const auto& [map, scale] = coarse[j < static_cast<int>(coarse.size()) ? j : 0];  // the kernel does not touch those that it does not need
    binds.push_back(tex(stored ? frames.flow : *map)), a.sj[j] = scale;
  }
  binds.push_back(tex(flow[scales[last] == 1 ? last : 0]));
  binds.push_back(tex(frames.correction[std::max(level, 0)]));
  a.to_net = to_net();
  a.from_net = {1 / a.to_net[0], 1 / a.to_net[1]}, a.last = static_cast<float>(grid);
  if (level >= 0) a.cells = 1.f / static_cast<float>(4 << level);
  return {stored ? 0 : static_cast<int>(coarse.size()), fine, level >= 0};
}

void Network::measure(Program& p, int last) {
  const Size shown = frames.plane[0].size;
  MotionArgs a = {};
  std::vector<Bind> binds = {frames.motion};
  const std::vector<int> constants = flow_sources(last, false, -1, binds, a.flow);
  a.size = {static_cast<float>(shown.w), static_cast<float>(shown.h)};
  p.push_back(vk.launch(Kernel("motion", constants), "motion", binds, a, MOTIONS_W / 16, MOTIONS_H / 4));
  p.back().parallel = true;  // only the host reads it
}

void Network::correct(Program& p, int last, int slot0, int slot1) {
  const Size shown = frames.plane[0].size;
  const int first = coarse() ? 2 : 1;
  for (int l = first; l >= 0; --l) {
    const Img &x = frames.slot[slot0].luma[l], &y = frames.slot[slot1].luma[l];
    CorrectArgs a = {};
    std::vector<Bind> binds = {tex(x), tex(y), frames.correction_memory[l], frames.flow};
    std::vector<int> constants = flow_sources(last, l == 0, l < first ? l + 1 : -1, binds, a.flow);
    constants.insert(constants.end(), {l, l || vk.d.group_lanes < 256 ? 128 : 256});
    binds.emplace_back(frames.left);
    if (vk.d.shared_in_buffer) binds.emplace_back(frames.shared);
    a.across = frames.across,
    a.enough = off & RIFE_LOCAL_CORRECTION ? -1 : kEnough * (frames.video.rgb ? 1 : 219.f / 255);  // codes of video: black is 16 and white 235
    a.size = {static_cast<float>(shown.w), static_cast<float>(shown.h)}, a.h = x.h, a.w = x.w;
    a.pitch = static_cast<int>(frames.correction[l].pitch / 4);
    a.s = static_cast<float>(1 << l), a.per_pixel = 1 / a.s, a.gain = l || frames.video.rgb ? 1 : frames.gain;  // the planes hold codes
    a.damping = kDamping, a.limit = kFarthest[l] / a.s;
    p.push_back(vk.launch(Kernel(vk.d.shared_in_buffer ? "correct_in_buffer" : "correct", constants), "correction 1/" + std::to_string(1 << l), binds, a,
                          ::tiles(::tiles(a.w, 4) * 4, CORRECT_W), ::tiles(::tiles(a.h, 4) * 4, CORRECT_H)));
    p.back().time_at = offsetof(CorrectArgs, flow) + offsetof(FlowArgs, t);
  }
}

// The planes of the output frame, those of the same size in one launch. Those of another size take turns with them, kRows of the frame at a time: flow and mask
// are then still in the cache (docs/vulkan.md). A negative cut takes each plane whole.
void Network::output(Program& p, int last, int slot0, int slot1, Shown shown, int columns) {
  const int slots[] = {slot0, slot1};
  std::vector<std::pair<Launch, const Frames::Plane*>> whole;
  for (int first = 0, count; first < 3; first += count) {
    const Frames::Plane& plane = frames.plane[first];
    count = frames.together(first);
    OutputArgs a = {};
    std::vector<Bind> binds = {frames.output, tex(shown.corrected && splits(kMiddle, last) ? shown_mask(last) : mask[last])};
    const int filter = frames.planes(first, slots, shown.chroma_location, true, binds, a);
    std::vector<int> constants = flow_sources(last, shown.corrected, shown.corrected ? 0 : -1, binds, a.flow);
    constants.insert(constants.end(), {filter, 4 / plane.bytes, count, shown.moved});
    a.h = plane.size.h, a.w = plane.size.w;
    const int words = columns ? std::min(plane.row_words, ::tiles(::tiles(columns, 1 << plane.sub_x), 4 / plane.bytes)) : plane.row_words;
    // One row per wave for the two sets of B-spline samples. The 16 x 8 group needs eight such waves.
    const int lanes =
        filter == kernel_arguments::BSPLINE && vk.d.sets_lanes && vk.d.least_lanes <= 16 && vk.d.most_lanes >= 16 && vk.d.most_waves >= 8 ? 16 : 0;
    whole.emplace_back(vk.launch(Kernel("output", constants, lanes), "output frame", binds, a, ::tiles(words, 16)), &plane);
    whole.back().first.time_at = offsetof(OutputArgs, flow) + offsetof(FlowArgs, t);
  }
  constexpr int kRows = 64;
  const int all = frames.plane[0].size.h, pixels = frames.plane[0].size.w * all;
  const int rows = cut(Cuts::kOutput, pixels, true)[0];
  const bool together = rows < 0 || vk.d.constant_registers || vk.d.in_order;
  const int step = rows > 0 ? rows : together ? all + 1 : kRows;
  for (int y = 0; y < all; y += step)
    for (const auto& [launch, plane] : whole) {
      const int y0 = y >> plane->sub_y;
      p.push_back(launch);
      if (timing_maps && !vk.d.in_order) p.back().layer = Cuts::kOutput, p.back().places = pixels;
      std::memcpy(p.back().args.data() + offsetof(OutputArgs, y0), &y0, sizeof(y0));
      p.back().groups[1] = ::tiles(std::min(step >> plane->sub_y, plane->size.h - y0), 8);
      p.back().parallel = true;
    }
  p.back().parallel = false;
}
