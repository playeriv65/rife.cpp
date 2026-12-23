// The methods that RIFE Kit shows beside the network, from the literature: optical flow (DIS) and motion compensation in blocks (MEMC). Kernels:
// src/engine/shaders/opponents. Only in builds with RIFE_OPPONENTS.
#pragma once
#include <map>
#include <string>
#include <vector>

#include "network.h"

namespace kernel_arguments {
#include "../shaders/opponents/arguments.h"
}

class Opponents {
 public:
  Opponents(Vulkan& vk, const Frames& frames);
  // The frame in `slot` is new
  Program prepare(int slot) {
    return part("prepare " + std::to_string(slot), [&](Program& p) { smaller(p, slot); });
  }
  // The motion between the frames in the slots i and j. follows: the last call was for the two frames before, of which the second is i
  Program motion(rife_method method, int i, int j, bool full_range, bool follows);
  // An area of the output at time t, from the last motion
  Program output(rife_method method, int i, int j, float t, bool full_range, int chroma_location, const rife_area& area);

 private:
  struct Grid {
    int rows, columns;
    size_t blocks() const { return static_cast<size_t>(rows) * columns; }
  };
  struct Level {  // of DIS, in both directions
    Img dense[2], flow[2];
    Buf dense_memory[2], flow_memory[2];
  };
  Program part(const std::string& key, const std::function<void(Program&)>& make);
  static Program at_time(Program p, float t);
  Bind tex(const Img& i) { return Bind(i, vk_.sampler(Vulkan::LINEAR)); }
  const Img& luma(int slot, int level) const { return level < 3 ? frames_.slot[slot].luma[level] : small_[slot][level - 3]; }
  kernel_arguments::float2 range(int level, bool full_range) const;
  // The launches of both directions, which do not wait for each other. make(direction, slot of the frame that it begins with, the other one)
  template <class F>
  void both(Program& p, int i, int j, F make);
  void smaller(Program& p, int slot);
  void dis(Program& p, int i, int j, bool full_range);
  void memc(Program& p, int i, int j, bool full_range, bool follows);
  void between(Program& p, int i, int j, bool full_range);
  void write(Program& p, rife_method method, int i, int j, int chroma_location, const rife_area& area);

  Vulkan& vk_;
  const Frames& frames_;
  std::map<std::string, Program> parts_;
  int coarsest_;  // level of DIS
  std::vector<Img> small_[Frames::kSlots];
  std::vector<Buf> small_memory_[Frames::kSlots];
  std::vector<Level> levels_;
  Buf patches_[2][2];  // direction, round
  // MEMC, by direction: vectors of blocks of 64, 16 and 8 pixels; found: before the covered blocks get others
  Grid top_, half_grid_, grid_;
  Buf coarse_[2], half_[2][2], fine_[2][2], found_[2], covered_[2], field_[2], model_;
  Buf lists_, chosen_[2], shown_, weights_;  // at time t
};
