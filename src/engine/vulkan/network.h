// The network as launches of the kernels in src/engine/shaders.
#pragma once
#include <array>
#include <functional>
#include <map>
#include <string>
#include <vector>

#include "vulkan.h"
#include "weights.h"

namespace kernel_arguments {
#include "../shaders/args.h"
}

struct Size {
  int h, w;
  bool operator==(const Size& o) const { return h == o.h && w == o.w; }
};

// Of the network's picture: that of the frame, or less if its shorter side has more pixels than the level or the caller wants (0: no limit), and then the next
// multiples of `multiple`. The frame fills it: its width and height may be scaled a little differently
Size picture_size(const rife_video& v, int level_lines, int limit, int multiple);

// The weights on the GPU, in the order of its kernels. Networks for several sizes share them
class PackedWeights {
 public:
  PackedWeights(Vulkan& vk, const Model& model) : model(model), vk_(vk) {}
  template <class T>
  const Buf& get(const std::string& name, const std::function<std::vector<T>()>& make);  // made once per name
  Layer layer(const std::string& name) const;
  // The same as an image, FILTER_TEXELS texels of 16 bytes per row
  const Img& texels(const std::string& name, const std::function<std::vector<uint16_t>()>& make);
  Bind constants(const std::string& layer_name, const std::string& part, const std::function<std::vector<float>(const Layer&)>& make, bool pairs = false);
  Bind fragment(const std::string& layer_name, const Rows& r, const std::vector<int>& steps = {});
  const Buf& shared_filter(const std::string& layer_name, const Rows& r, int eights);
  Bind bias(const std::string& layer_name, const Rows& r);
  Bind scale(const std::string& layer_name, const Rows& r);  // of a model in 8 bit, with the bias
  bool small(const std::string& layer_name) const;           // of a model in 8 bit: whether the kernels take its filter with 8 bits

  const Model& model;

 private:
  Vulkan& vk_;
  std::map<std::string, Buf> buffers_;
  std::map<std::string, Img> images_;
};

// The frames that are kept on the GPU, and the output frame. All have three planes: Y, U, V or R, G, B. What is computed from a frame alone, whatever the size
// of the network's picture, is here too
class Frames {
 public:
  static constexpr int kSlots = 3;
  struct Plane {
    Size size;
    int sub_x, sub_y;   // log2 of its pixels' size
    int bytes;          // per sample
    int row_words, at;  // in the output: 32-bit words per row, first word
    Size given;         // in the host's memory: larger if the frames are scaled down
  };
  Frames(Vulkan& vk, const rife_video& video, Model::Filter filter);
  Program shrink(int s, int which);  // the frame in slot `s` as `cells` (../../core/compare.h), of which there are two
  // The frame in slot `s` is new. `unpack` first, if the samples of a pixel lie side by side, then `scale`, if its planes are in `whole`
  const Program& unpack(int s, int sample, const Buf& from);  // bytes of a sample there: `packed_bytes` or `host_bytes`
  bool scaled() const { return !(plane[0].given == plane[0].size); }
  Program scale(int s, int chroma_location);
  Program prepare(int s);
  static std::string sized(const char* kernel, int bytes);                                           // its name for samples of so many bytes
  kernel_arguments::PackArgs pack_args(int pitch) const;                                             // for `pack`, with so many words per row
  const Program& pack(int sample, const Buf& to);                                                    // `output` with the samples of a pixel side by side
  kernel_arguments::float2 chroma_shift(int location) const;                                         // OutputArgs, for planes 1 and 2
  int together(int first) const { return first || plane[1].size == plane[0].size ? 3 - first : 1; }  // planes from `first` on that have its size

  // For a kernel with sampling.slang: binds the planes of both frames that have the size of plane `first`, and says where they are and how they lie in the
  // frame. with_sampler: it knows the sampler's own Catmull-Rom filter. Returns the kernel's FILTER
  template <class Args>
  int planes(int first, const int (&slots)[2], int chroma_location, bool with_sampler, std::vector<Bind>& binds, Args& a) const;

  const rife_video video;
  const Model::Filter filter;  // of the output
  Plane plane[3];
  size_t words;  // of the output
  size_t bytes;  // of a frame in the host's memory, planes and rows without gaps
  // With the samples of a pixel side by side (rife_order), else 0: samples of a pixel; bytes of a sample where the caller has it, and on the way through the
  // memory of the engine that the host sees: floating point goes as the 16 bits that are computed with, which halves the way between host and GPU
  int samples = 0, packed_bytes = 0, host_bytes = 0;
  size_t output_bytes = 0;                                                    // of an output on that way
  int packed_pitch(int sample) const, packed_output_pitch(int sample) const;  // words per row of a given frame and of the output
  Buf packed, packed_output;
  struct Slot {
    Img plane[3], coefficients[3];  // args.h; the latter for a B-spline, by the first plane of an image
    Img luma[3];                    // at 1 / 1, 1 / 2, 1 / 4 of the size
    Buf luma_memory[3], coefficients_memory[3];
  } slot[kSlots];
  Img whole[3];  // a frame as it was given, before it is scaled down
  Buf output;
  Buf cells;
  static constexpr int kMotions = kernel_arguments::MOTIONS_H * kernel_arguments::MOTIONS_W;
  Buf motion;  // of the last run: lengths at so many places (motion.slang)
  // The correction of the flow (correct.slang) at these three resolutions, and the flow before the last step, at 1 / 2
  Img correction[3], flow;
  Buf correction_memory[3];
  Buf left;           // what the step at 1 / 2 leaves, per group of the last step
  int across;         // of them
  Buf shared;         // where that is no memory of the group: what the lanes share in the correction, for every group of it
  float gain, codes;  // args.h
  float one;          // the code that a sample of 1 stands for
  bool cubic;         // the sampler has the output's filter for these images

 private:
  Vulkan& vk_;
  Program prepared_[kSlots], shrink_[kSlots][2];
  std::map<std::pair<int, int>, Program> scale_;
  std::map<std::tuple<int, int, VkBuffer>, Program> unpack_;
  std::map<std::pair<int, VkBuffer>, Program> pack_;
};

template <class Args>
int Frames::planes(int first, const int (&slots)[2], int chroma_location, bool with_sampler, std::vector<Bind>& binds, Args& a) const {
  const Plane& p = plane[first];
  const VkSampler sampler = vk_.sampler(with_sampler && cubic ? Vulkan::CUBIC : Vulkan::LINEAR);
  for (const int s : slots)
    for (int i = 0; i < 3; ++i) {
      const int q = first + (i < together(first) ? i : 0);
      binds.push_back(filter == Model::BSPLINE ? Bind(slot[s].coefficients[first], vk_.sampler(Vulkan::LINEAR)) : Bind(slot[s].plane[q], sampler));
      a.at[i] = plane[q].at;
    }
  a.sub = {static_cast<float>(1 << p.sub_x), static_cast<float>(1 << p.sub_y)};
  if (first) a.shift = chroma_shift(chroma_location);
  a.inv = {1.f / static_cast<float>(p.size.w), 1.f / static_cast<float>(p.size.h)};
  a.size = {static_cast<float>(plane[0].size.w), static_cast<float>(plane[0].size.h)};
  a.pitch = p.row_words, a.gain = gain, a.codes = codes;
  if (filter == Model::BSPLINE) return kernel_arguments::BSPLINE;
  if (filter == Model::BILINEAR) return kernel_arguments::BILINEAR;
  return with_sampler && cubic ? kernel_arguments::CATMULL_ROM_SAMPLER : kernel_arguments::CATMULL_ROM;
}

Program at_time(Program p, float t);  // launches that depend on the time of the output, for another one

// The network for one size of its picture
class Network {
 public:
  Network(Vulkan& vk, PackedWeights& weights, const Frames& frames, Size picture, int off);  // of picture_size; rife_options.off
  virtual ~Network() = default;

  // Launches are prepared once per slot, pair, exit and colour property: a new time needs no new pipeline, buffer or descriptor set.
  // The frame in `slot` is new: its luma picture and features
  virtual Program encode(int slot, bool full_range, int chroma_location);
  // The frame at time t (0: slot i, 1: slot j) after block `last`: a run of the network for the time `run`, which leaves flow and mask, and the output from
  // them. Outputs at several times can follow one run in the middle, until the next one or that of another network. It costs 1 to 3% LPIPS, all of it in fast
  // motion
  static constexpr float kMiddle = 0.5f;
  virtual Program flow_at(int i, int j, float run, int last);
  // The same in two parts, where `splits` says so (Device::ahead). While the first one computes and until the second one, outputs of the run before may follow
  bool splits(float run, int last) const;
  Program blocks_at(int i, int j, float run, int last);
  Program finish(int i, int j, float run, int last);
  // columns: only so many of the frame are needed, 0: all; a few more may be written
  Program output(int i, int j, float t, float run, int last, int chroma_location, int columns = 0);
  // Launches with all kernels that a new frame and an output after block `last` may need, only to have them compiled before
  Program every_kernel(int last);
  // Call it when the GPU has the launches of the calls above: does what another unit computes of them, and returns when that is done
  virtual void meanwhile() {}
  // Where a run has left what Check::stages names: the maps of every stage
  struct Map {
    const Buf* memory;
    const Img* map;
  };
  std::vector<std::vector<Map>> stages(int slot, int last) const;
  virtual bool only_gpu() const { return true; }  // else its launches wait for that unit, and belong into one submission

  static std::vector<Cuts::Cut> ways(const Device& d, bool rgb, const std::string& layer, bool layouts);
  void cut_again(bool layouts = false) { parts.clear(), timing_maps = layouts; }  // the launches made from now on are cut as Device::cuts says
  const int off;                                                                  // parts of the engine that are turned off, rife_part

 protected:
  static constexpr int kMaxBlocks = 5;
  struct ConvMap {  // args.h
    Buf buf;
    int h = 0, w = 0, channels = 0, margin = 0, pitch = 0, base = 0, plane = 0, ps = 0, cs = 0, ps1 = 0, next = 8;  // plane: pixels per parity
    int values = 0;                                                       // channels without what `channels` is padded with
    bool parity = false, on_chip = false, copies = false, plain = false;  // plain: for plain.slang
    size_t bytes = 0;
    int size = 2;  // bytes per value
    Img im;        // the memory of `buf` as texels of 8 channels, with Device::texels
    Buf rest;      // 8 more channels in fp16: what a block of a network in 8 bit reads
    // Pixel offset of the tap (dy, dx) of a 3x3 or 2x2 filter from the output pixel, for an output of the same grid
    int tap(int dy, int dx) const { return dy * pitch + dx + (copies ? (dx < 0 ? 0 : dx > 0 ? 2 : 1) * plane : 0); }
    int tiles(int size) const { return ::tiles(h * pitch - (copies ? 0 : margin), size); }  // of consecutive pixels
  };
  struct PlaneMap {
    Img im;
    int h = 0, w = 0, pitch = 0;
  };
  struct Slot {  // what the network knows about a frame
    Img luma, features;
    Buf luma_memory, features_memory;
    struct Means {  // over the pixels of a block's grid (Model::area_inputs)
      Img luma, features;
      Buf luma_memory, features_memory;
    } means[kMaxBlocks];
  };
  struct Shown {
    bool corrected, moved;  // moved: the run was for another time
    int chroma_location;
  };
  using ConvArgs = kernel_arguments::ConvArgs;
  using FlowArgs = kernel_arguments::FlowArgs;

  void with_maps(Program& p, const std::string& layer, bool large, const std::function<void()>& make);
  Cuts::Cut cut(const std::string& layer, int places, bool layouts) const;
  void ask_places();
  void ask_rows();
  bool coarse() const;
  bool corrects(float run) const;
  const Img& shown_mask(int last);                                                                  // what the outputs read: with Device::ahead a copy
  bool eight() const { return weights.model.int8; }                                                 // luma, features and maps with 8 bit
  bool rgb() const { return weights.model.rgb; }                                                    // the picture has three colours
  std::string of_input(const std::string& kernel) const { return (rgb() ? "rgb_" : "") + kernel; }  // the kernels that read the picture
  kernel_arguments::float2 to_net() const;                                                          // pixels of the picture per pixel of the frame
  std::string arithmetic() const { return vk.d.fp32 ? "_fp32" : "_pairs"; }                         // common.slang
  const Program& part(const std::string& key, const std::function<void(Program&)>& make);
  const Program& pair_part(int i, int j, const std::string& key, const std::function<void(Program&)>& make);
  Bind tex(const Img& i, Vulkan::SamplerKind kind = Vulkan::LINEAR) { return Bind(i, vk.sampler(kind)); }
  ConvMap shape(int hh, int ww, int channels, int margin, bool parity, bool chip, int size = 2, bool plain = false) const;  // without its memory
  PlaneMap plane_map(int hh, int ww, int groups);
  const ConvMap& map(const std::string& n, int hh, int ww, int channels, int margin, bool parity, size_t* chip, int size = 2, bool plain = false);

  void reduce(Program& p, int slot, bool full_range);
  void reduce_rgb(Program& p, int slot, bool full_range, int chroma_location);
  virtual void features(Program& p, int slot);
  void average(Program& p, int slot, bool of_features);
  std::vector<std::pair<const Img*, float>> flows(int k) const;
  void plane_conv(Program& p, const std::string& kernel, const std::string& role, const std::string& name, const PlaneMap& in, const PlaneMap& out,
                  const std::vector<int>& parts, int strip);
  void plain(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out, const Rows& r,
             ConvArgs a, int k);
  // The same for CUDA, ../cuda/layers.cpp, and for Metal, ../metal/layers.cpp
  void tensor(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out, const Rows& r,
              const std::vector<int>& off, int k);
  void tensor_features(Program& p, int slot);
  void conv(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out, const Rows& r,
            const std::vector<int>& off, int k = 0, int next_dilation = 1);
  bool through_group_memory(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out,
                            const Rows& r, const std::vector<int>& off, int k);
  void matrix(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out, const Rows& r,
              const std::vector<int>& off, int k, int next_dilation);
  virtual void coarse_block(Program& p, int k, bool last, int slot0, int slot1);
  virtual void full_resolution_block(Program& p, int k, int slot0, int slot1);
  void input(Program& p, int k, int slot0, int slot1, const ConvMap& cat);
  std::vector<Bind> warped(int k, int slot0, int slot1, float* scale);
  bool shared_head(Program& p, const std::string& role, const std::string& name, int k, int slot0, int slot1, const ConvMap& out);
  void head(Program& p, int k, int slot0, int slot1, const std::string& kernel, const Bind& out, int pitch, int plane, int base, int y0 = 0, int count = 0,
            int next = 8);
  void full_resolution_matrix(Program& p, int k, int slot0, int slot1);
  std::vector<int> flow_sources(int last, bool stored, int level, std::vector<Bind>& binds, FlowArgs& a);
  void measure(Program& p, int last);
  void correct(Program& p, int last, int slot0, int slot1);
  void output(Program& p, int last, int slot0, int slot1, Shown shown, int columns);

  Vulkan& vk;
  PackedWeights& weights;
  const Frames& frames;
  const int H, W;  // of the picture
  std::vector<int> scales;
  std::map<std::string, Program> parts;
  std::map<std::string, ConvMap> maps;
  Slot slots[Frames::kSlots];
  Img flow[kMaxBlocks], mask[kMaxBlocks], g[kMaxBlocks][2];
  Img kept[kMaxBlocks];  // a copy of the mask, shown_mask
  Buf kept_memory[kMaxBlocks];
  PlaneMap half[2], quarter[2];  // 16 channels at 1/2, 24 at 1/4 resolution
  Buf level[kMaxBlocks];         // the memory of flow, g and mask of a block
  Img before[kMaxBlocks];        // args.h
  Buf before_memory[kMaxBlocks];
  Buf sums;
  size_t maps_begin = 0;  // after partial sums in the tile heap
  Buf shared;             // where that is no memory of the group: the sums that the lanes share, for every group of a launch of plain.slang
  bool timing_maps = false;
  Cuts::Cut layout{};
  Cuts::Cut given{};  // of the layer that is being prepared
};
