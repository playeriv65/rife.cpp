// The network as launches of the kernels in src/engine/shaders.
#pragma once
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

// Of the network's picture: the frame, reduced if its shorter side has more pixels than the level or the caller wants (0: no limit)
Size picture_size(const rife_video& v, int level_lines, int limit);

// The weights on the GPU, in the order of its kernels. Networks for several sizes share them
class PackedWeights {
 public:
  PackedWeights(Vulkan& vk, const Model& model) : model(model), vk_(vk) {}
  template <class T>
  const Buf& get(const std::string& name, const std::function<std::vector<T>()>& make);  // made once per name
  Layer layer(const std::string& name) const;
  Bind constants(const std::string& layer_name, const std::string& part, const std::function<std::vector<float>(const Layer&)>& make);
  Bind fragment(const std::string& layer_name, const Rows& r);
  Bind bias(const std::string& layer_name, const Rows& r);

  const Model& model;

 private:
  Vulkan& vk_;
  std::map<std::string, Buf> buffers_;
};

// The frames that are kept on the GPU, and the output frame. All have three planes: Y, U, V or R, G, B
class Frames {
 public:
  static constexpr int kSlots = 3;
  struct Plane {
    Size size;
    int sub_x, sub_y;   // log2 of its pixels' size
    int bytes;          // per sample
    int row_words, at;  // in the output: 32-bit words per row, first word
  };
  Frames(Vulkan& vk, const rife_video& video);

  const rife_video video;
  Plane plane[3];
  size_t words;  // of the output
  size_t bytes;  // of a frame in the host's memory, planes and rows without gaps
  Img image[kSlots][3];
  Buf output;
  float gain, codes;  // args.h
  bool cubic;         // the sampler has the output's filter for these images
};

// The network for one size of its picture
class Network {
 public:
  Network(Vulkan& vk, PackedWeights& weights, const Frames& frames, Size picture) : Network(vk, weights, frames, picture, true) {}
  virtual ~Network() = default;

  // Launches are prepared once per slot, pair, exit and colour property: a new time needs no new pipeline, buffer or descriptor set.
  // The frame in `slot` is new: its luma picture and features
  virtual Program encode(int slot, bool full_range);
  // The frame at time t (0: slot i, 1: slot j) after block `last`
  virtual Program interpolate(int i, int j, float t, int last, int chroma_location);
  // Call it when the GPU has the launches of the calls above: does what another unit computes of them, and returns when that is done
  virtual void meanwhile() {}

  // How a layer is cut for the 16-wide matrix step, by its role: tiles of output channels per wave, and waves per group, which read the same filters.
  // One that is not named, or cannot be cut so, is cut by its size
  using Tilings = std::map<std::string, std::pair<int, int>>;
  void cut(Tilings t) { tilings = std::move(t), parts.clear(); }

 protected:
  // on_chip: a full-resolution block may keep its output there; else it is in images like that of the other blocks
  Network(Vulkan& vk, PackedWeights& weights, const Frames& frames, Size picture, bool on_chip);
  static constexpr int kMaxBlocks = 5;
  struct ConvMap {  // args.h
    Buf buf;
    int h = 0, w = 0, channels = 0, margin = 0, pitch = 0, base = 0, plane = 0, ps = 0, cs = 0, ps1 = 0;  // plane: pixels per parity
    bool parity = false, on_chip = false, copies = false;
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
  };
  struct Pair {
    int i, j, chroma_location;
  };
  using ConvArgs = kernel_arguments::ConvArgs;

  void ask_places();
  bool packed() const;
  const Program& part(const std::string& key, const std::function<void(Program&)>& make);
  Bind tex(const Img& i, Vulkan::SamplerKind kind = Vulkan::LINEAR) { return Bind(i, vk.sampler(kind)); }
  ConvMap conv_map(int hh, int ww, int channels, int margin, bool parity, size_t* chip);
  PlaneMap plane_map(int hh, int ww, int groups);
  const ConvMap& map(const std::string& n, int hh, int ww, int channels, int margin, bool parity, size_t* chip);

  void reduce(Program& p, int slot, bool full_range);
  virtual void features(Program& p, int slot);
  void plane_conv(Program& p, const std::string& kernel, const std::string& role, const std::string& name, const PlaneMap& in, const PlaneMap& out,
                  const std::vector<int>& parts, int strip);
  void plain(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out, const Rows& r,
             ConvArgs a, int k);
  void conv(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out, const Rows& r,
            const std::vector<int>& off, int k = 0, int next_dilation = 1);
  virtual void coarse_block(Program& p, int k, bool last, Pair pair);
  virtual void full_resolution_block(Program& p, int k, Pair pair);  // with the output frame
  void input(Program& p, int k, Pair pair, const ConvMap& cat);
  void head(Program& p, int k, Pair pair, const std::string& kernel, const Bind& out, const Bind& filter, int pitch, int plane, int base, int y0 = 0,
            int rows = 0);
  void full_resolution_matrix(Program& p, int k, Pair pair);
  void output(Program& p, int last, Pair pair, int y0 = 0, int rows = 0);

  Vulkan& vk;
  PackedWeights& weights;
  const Frames& frames;
  const Size net;  // of the picture
  const bool on_chip;
  int H, W;  // the picture with its padding
  std::vector<int> scales;
  std::map<std::string, Program> parts;
  std::map<std::string, ConvMap> maps;
  Slot slots[Frames::kSlots];
  Img flow[kMaxBlocks], mask[kMaxBlocks], g[kMaxBlocks][2];
  PlaneMap half[2], quarter[2];  // 16 channels at 1/2, 24 at 1/4 resolution
  Buf level[kMaxBlocks];         // the memory of flow, g and mask of a block
  Img full[2];                   // on chip: flow and mask of the full-resolution block for 4 x full_rows rows
  int full_rows = 0;             // rows of cells
  Buf sums;
  Tilings tilings;
};
