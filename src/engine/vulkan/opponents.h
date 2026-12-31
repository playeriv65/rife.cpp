// The methods that RIFE Kit shows beside the network, from the literature: optical flow (DIS) and motion compensation in blocks (MEMC). Kernels:
// src/engine/shaders/opponents. Only in builds with RIFE_OPPONENTS.
#pragma once
#include <algorithm>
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
  // An area of the output at time t between the frames ids[] in slots[]: what is still missing for it. The motion is found once per pair
  Program beside(rife_method method, const int slots[2], const uint64_t ids[2], float t, bool full_range, int chroma_location, const rife_area& area);
  // How many columns of the frame are left for the network, as in Network::output
  int others(const rife_area& area) const {
    const Size& all = frames_.plane[0].size;
    return area.y <= 0 && area.height >= all.h && area.x + area.width >= all.w ? std::max(area.x, 1) : 0;
  }
  void forget();  // other frames have the same ids now

  // Its steps. The frame in `slot` is new
  Program prepare(int slot) {
    return part("prepare " + std::to_string(slot), [&](Program& p) { smaller(p, slot); });
  }
  // The motion between the frames in the slots i and j, in an area and around it. follows: the last call was for the same area in the two frames before, of
  // which the second is i
  Program motion(rife_method method, int i, int j, bool full_range, bool follows, const rife_area& area);
  // The area of the output at time t, from the last motion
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
  Bind tex(const Img& i) { return Bind(i, vk_.sampler(Vulkan::LINEAR)); }
  const Img& luma(int slot, int level) const { return level < 3 ? frames_.slot[slot].luma[level] : small_[slot][level - 3]; }
  kernel_arguments::float2 range(int level, bool full_range) const;
  // The launches of both directions, which do not wait for each other. make(direction, slot of the frame that it begins with, the other one)
  template <class F>
  void both(Program& p, int i, int j, F make);
  void smaller(Program& p, int slot);
  struct Part {  // of a map, from its pixel or block `begin` to that before `end`
    kernel_arguments::int2 begin, end;
    uint32_t across(int size) const { return static_cast<uint32_t>(::tiles(end[0] - begin[0], size)); }
    uint32_t down(int size) const { return static_cast<uint32_t>(::tiles(end[1] - begin[1], size)); }
  };
  struct LevelParts {
    Part patches, dense, flow;
  };
  Part around(const rife_area& area, int pixels, int step) const;
  std::vector<LevelParts> parts_of_levels(const rife_area& area) const;
  void dis(Program& p, int i, int j, bool full_range, const rife_area& area);
  void memc(Program& p, int i, int j, bool full_range, bool follows, const rife_area& area);
  void between(Program& p, int i, int j, bool full_range, const rife_area& area);
  void write(Program& p, rife_method method, int i, int j, int chroma_location, const rife_area& area);

  static constexpr uint64_t kNone = ~uint64_t{0};
  struct Motion {  // the last one that was found
    rife_method method = {};
    uint64_t a = kNone, b = kNone;
    rife_area area = {};
  } known_;
  uint64_t ready_[Frames::kSlots] = {kNone, kNone, kNone};  // the frames that are prepared
  Vulkan& vk_;
  const Frames& frames_;
  std::map<std::string, Program> parts_;
  int refined_;   // pixels along a side of a group in dis_refine.slang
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
