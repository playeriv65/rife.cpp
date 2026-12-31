// The network and what the engine adds to it, on the processor: which maps there are, and which loops of kernels.h fill them in which order. What is computed
// is written down in tests/reference.py; how the Vulkan engine does it, in ../vulkan/network.cpp.
#pragma once
#include <algorithm>
#include <map>
#include <memory>
#include <string>
#include <tuple>
#include <vector>

#include "../../core/compare.h"
#include "../../core/model.h"
#include "../storage.h"
#include "../vulkan/weights.h"
#include "kernels.h"
#include "pool.h"
#include "rife.h"

namespace cpu {

template <class T>
class Memory {  // begins at a multiple of 64 bytes, all zero
 public:
  Memory() = default;
  explicit Memory(size_t n) : all_(n + 64 / sizeof(T)) {
    const auto at = reinterpret_cast<uintptr_t>(all_.data());
    first_ = all_.data() + ((64 - at % 64) % 64) / sizeof(T);
  }
  T* data() const { return first_; }

 private:
  CpuStorage<T> all_;
  T* first_ = nullptr;
};

struct Values : Map {  // a map with its memory, and `margin` places of zeros around it, which layers read
  Values() : Map{nullptr, 0, 0, 0, 0} {}
  Values(int height, int width, int channels, int margin = 0);

 private:
  Memory<float> memory_;
};
struct Pixels : Plane {
  Pixels() : Plane{nullptr, 0, 0, 0} {}
  Pixels(int height, int width);
  void repeat_sides(int y) const;  // of a row that is complete
  void repeat_ends() const;        // above and below, when all rows are

 private:
  Memory<int16_t> memory_;
};
// Where pixels are, the outermost ones repeated kEnds times
class Positions {
 public:
  static constexpr int kEnds = 16;
  Positions() = default;
  template <class F>
  Positions(int n, const F& at) {
    for (int i = -kEnds; i < n + kEnds; ++i) all_.push_back(at(std::clamp(i, 0, n - 1)));
  }
  const float* data() const { return all_.data() + kEnds; }
  const std::vector<float>& all() const { return all_; }

 private:
  std::vector<float> all_;
};
struct Places {  // an Axis with its memory
  Places() = default;
  Places(const Positions& p, int count, float step, float first);  // of a field along x or y
  // Of none, as of a field that a step does not read, nothing
  operator Axis() const {
    if (place.empty()) return {};
    return {place.data() + Positions::kEnds, part.data() + Positions::kEnds, wide};
  }
  std::vector<int> place;
  std::vector<float> part;
  bool wide = false;
};
struct Lattice : Field {  // with its memory
  Lattice() : Field{} {}
  Lattice(int height, int width, int values, float step_x, float step_y, float first_place);

 private:
  Memory<float> memory_;
};
struct Shown {  // the flow of an output: both maps as in Motion, for the time `run` of the network
  Field field, fine, u;
  float run, t;
  bool sparse;  // the motion for another time than `run` may be found at every second pixel only
};

// A layer of the model file as the loops read it
struct Layered {
  struct Panel {
    Memory<float> filter, bias;
    int outputs;  // 16, or 8 or 4 for the last ones
  };
  int taps, inputs;
  std::vector<Panel> panels;
  Layered(const Layer& l, const Rows& rows, bool three_by_three = false);
  // The filter of 3 x 3 for the sums of Squares: `taps` are kSums, the panels all have 16 outputs, and their biases are one behind the other in `bias`
  explicit Layered(const Layer& l);
  Memory<float> bias;
};
class Weights {  // of all sizes of pictures
 public:
  explicit Weights(const Model& m) : model(m) {}
  const Model& model;
  const Layered& get(const std::string& name, const std::string& kind);  // made when first asked for

 private:
  std::map<std::string, Layered> layers_;
};

// The frames in a player's or file's format, and the output that is sampled from them
class Frames {
 public:
  static constexpr int kSlots = 3;
  Frames(Pool& pool, const Kernels& kernels, const rife_video& given, const Model& model);
  void take(int slot, const rife_frame& f);
  void pass(const rife_frame& f, const rife_output& out);
  Cells cells(const rife_frame& f);
  void output(int a, int b, const Shown& shown, int chroma_location, const rife_output& out);

  const rife_video video;  // as it is computed: 32 bits as 16, one plane as three
  float codes;             // the largest one
  struct Slot {
    Pixels luma[3];    // of the frame, a half and a quarter of it
    Pixels plane[3];   // what the filter of the output reads
    Pixels colour[3];  // red, green and blue at full size, for a network that sees them
  };
  Slot slot[kSlots];

 private:
  struct Size {
    int h, w;
  };
  struct Given {
    const char* at[3];
    ptrdiff_t stride[3];
  };
  Given computed(const rife_frame& f);  // the planes of `video`
  void write(const Given& planes, const rife_output& out) const;
  void scale(const Given& from, int chroma_location);
  void colours(const Given& planes, const rife_frame& f, const Slot& to) const;
  Field moved(const Field& f, float t, Lattice& to);
  struct Shift {
    float x, y;
  };
  Shift chroma_shift(int location) const;  // pixels of the frame from the middle of a sample of colour

  Pool& pool_;
  const Kernels& kernels_;
  const rife_video given_;
  Size size_[3], whole_[3];
  int bytes_;
  bool bspline_, rgb_;
  int16_t filter_[4][2];
  Lattice moved_[2];
  CpuStorage<char> unpacked_[3], scaled_[3], made_[3];
  // Where the samples of a plane lie in a field: by plane, axis, chroma location, and the places of the field, their distance and the first one
  std::map<std::tuple<int, int, int, int, float, float>, Places> places_;
  std::map<std::tuple<int, int, int>, Positions> positions_;  // and in the frame: by plane, axis, chroma location
};

struct Picture {  // of the network
  int h, w;
  bool operator==(const Picture& o) const { return h == o.h && w == o.w; }
};
Picture picture_of(const rife_video& v, int level_lines, int limit, int multiple);

class Network {
 public:
  Network(Pool& pool, const Kernels& kernels, Weights& weights, const Frames& frames, Picture size, int off);
  void encode(int slot, bool full_range);
  // Flow and mask for the time `run` after block `last`; returns how far everything moves, in pixels of the frame
  double flow_at(int a, int b, float run, int last);
  // The same for an output at time t
  Shown shown(float t) const;
  std::vector<float> stages(int slot) const;  // of the last run, see Check::stages
  static constexpr float kMiddle = 0.5f;

 private:
  struct Slot {
    Values picture, features;
    Pixels sampled;  // the picture once more
    struct Means {
      Values picture, features;
    };
    std::vector<Means> means;  // over the places of the blocks, with area_inputs
  };
  struct Task {  // one layer, with maps
    const Layered* layer;
    const Map *in, *out;
    int stride = 1, dilation = 1;
    const Map* add = nullptr;
    bool leaky = true;
    int parity = -1;  // of a transposed one, whose rows of the output are 4 apart
    int from = 0;     // inputs that are left out at the start of a place
  };
  void see_colours(const Slot& s, const Frames::Slot& f);
  void layer(const Task& t);
  void in_squares(const Task& t);  // the same for filters of 3 x 3, in fewer multiplications
  void block(int k, int a, int b, float time, bool flow_only);
  Flows flows(int last) const;
  bool coarse() const;
  void correct(int a, int b);
  const Values& map(const std::string& name, int h, int w, int c, int margin);

  Pool& pool_;
  const Kernels& kernels_;
  Weights& weights_;
  const Model& model_;
  const Frames& frames_;
  const int h_, w_, off_;
  float to_net_[2], from_net_[2];  // pixels of the picture per pixel of the frame, along x and y, and the reverse
  std::vector<int> scales_, grids_;
  Slot slots_[Frames::kSlots];
  std::map<std::string, Values> maps_;
  Memory<float> sums_;  // of in_squares
  size_t sums_size_ = 0;
  std::vector<Values> levels_;  // what the blocks return
  int last_ = 0;
  float run_ = 0;

  // Reduction of a frame to the picture
  struct Triangle {
    std::vector<int> first;
    std::vector<float> weights;
    int taps;
  };
  Triangle across_, down_;
  static Triangle triangle(int n, int m, double step, float width, int multiple);

  // Flow and mask of the run in pixels of the frame, or of another picture, so many of which are one of the network's
  Lattice lattice(int last, float x, float y) const;
  Lattice field_, fine_, net_field_;  // the last one of the picture, for a block with an image stem
  int field_for_ = -1;                // the last block of field_
  struct Step {                       // of the correction
    Lattice u;
    std::vector<float> left;
    Positions x, y, own_x, own_y;
    Places field_x, field_y, fine_x, fine_y, u_x, u_y;
  };
  Step steps_[3];
  bool corrected_ = false;  // the last run was
  Places net_x_, net_y_;    // pixels of the picture in its field
};

}  // namespace cpu
