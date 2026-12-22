// The network as launches of the kernels in src/engine/shaders, for one size of frames.
#pragma once
#include <functional>
#include <map>
#include <string>
#include <utility>
#include <vector>

#include "vulkan.h"
#include "weights.h"

namespace kernel_arguments {
#include "../shaders/args.h"
}

class Network {
 public:
  static constexpr int kSlots = 2;  // frames that are kept with their features

  Network(Vulkan& vk, const Model& model, int height, int width);
  void encode(Program& p, int slot);                     // frame -> features
  void interpolate(Program& p, int a, int b, int last);  // the frame between those in the slots a and b, stopping after block `last`
  static void set_time(Program& p, float t);

  Img frame[kSlots];  // RGBA8: B, G, R and an unused byte, zero in the padding: height and width are multiples of the model's padding
  Img output;         // the same, without padding

 private:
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
  using ConvArgs = kernel_arguments::ConvArgs;

  uint32_t ask_places();
  template <class T>
  const Buf& weight(const std::string& n, const std::function<std::vector<T>()>& make);
  Layer layer(const std::string& name) const;
  Bind constants(const std::string& name, const std::string& part, const std::function<std::vector<float>(const Layer&)>& make);
  Bind fragment(const std::string& name, const Rows& r);
  Bind bias(const std::string& name, const Rows& r);
  ConvMap conv_map(int hh, int ww, int channels, int margin, bool parity, size_t* chip);
  PlaneMap plane_map(int hh, int ww, int groups);
  const ConvMap& map(const std::string& n, int hh, int ww, int channels, int margin, bool parity, size_t* chip);
  Bind tex(const Img& i, Vulkan::SamplerKind kind = Vulkan::LINEAR) { return Bind(i, vk.sampler(kind)); }

  void plane_conv(Program& p, const std::string& kernel, const std::string& role, const std::string& name, const PlaneMap& in, const PlaneMap& out,
                  const std::vector<int>& parts, int strip);
  void plain(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out, const Rows& r,
             ConvArgs a, int k);
  void conv(Program& p, const std::string& mode, const std::string& role, const std::string& name, const ConvMap& in, const ConvMap* out, const Rows& r,
            const std::vector<int>& off, int k = 0, int next_dilation = 1);
  static std::vector<int> stride2(const ConvMap& in);
  static std::vector<int> taps(const ConvMap& x, int dilation);
  static std::vector<int> parity_taps(const ConvMap& x);
  void coarse_block(Program& p, int k, bool last);
  void full_resolution_block(Program& p, int k);
  void full_resolution_matrix(Program& p, int k);
  Launch make_output(int last, int y0, int rows);

  Vulkan& vk;
  const Model& model;
  int H, W, h, w;
  std::vector<int> scales;
  int now[2] = {0, 1};  // the slots of the two frames that the launches are made for
  std::map<std::string, Buf> weights;
  std::map<std::string, ConvMap> maps;
  Img F[kSlots], flow[kMaxBlocks], mask[kMaxBlocks], g[kMaxBlocks][2];
  PlaneMap half[2], quarter[2];  // 16 channels at 1/2, 24 at 1/4 resolution
  Buf features[kSlots];          // the memory of F
  Buf level[kMaxBlocks];         // the memory of flow, g and mask of a block
  Img full[2];                   // on chip: flow and mask of the full-resolution block for 4 x full_rows rows
  int full_rows = 0;             // rows of cells
  Buf sums;
};
