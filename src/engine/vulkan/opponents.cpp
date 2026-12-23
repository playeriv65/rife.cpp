#include "opponents.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstring>

const std::map<std::string, Spirv>& opponent_kernels();  // of src/engine/shaders/opponents

using kernel_arguments::BesideArgs;
using kernel_arguments::DisArgs;
using kernel_arguments::float2;
using kernel_arguments::HalfArgs;
using kernel_arguments::MemcArgs;

namespace {

constexpr int kPatch = 8, kStride = 3, kFinest = 1;  // of DIS, as in OpenCV's preset "medium"
// The search of DIS: how far away the neighbours are whose vectors the rounds try, 0 for the coarser flow, at 1 / 2, 1 / 4 and below; the steps of a round, and
// how much longer they are than in OpenCV, which takes 12 of the short ones twice. With neighbours far away a vector spreads as in OpenCV's walk over the
// patches
const std::vector<int> kReach[] = {{0, 1}, {0, 2, 1}, {0, 4, 2, 1}};
constexpr int kSteps = 3, kStepLength = 6;
constexpr int kFixed = 3, kSweeps = 3;             // of its refinement (dis_refine.slang); OpenCV: 5 and 5
constexpr int kBlock = 8, kList = 16;              // MEMC: pixels per block; words per list (memc_land.slang)
constexpr int kHalf = 3, kFine = 2, kChoices = 2;  // its rounds of search for blocks of 16 and 8 pixels, and of choice at time t
constexpr int kRefined = 40;                       // pixels of a group of dis_refine.slang

uint32_t groups(int n, int size) { return static_cast<uint32_t>((n + size - 1) / size); }

}  // namespace

Opponents::Opponents(Vulkan& vk, const Frames& frames) : vk_(vk), frames_(frames) {
  vk.kernels.insert(opponent_kernels().begin(), opponent_kernels().end());
  const int h = frames.plane[0].size.h, w = frames.plane[0].size.w;
  const auto levels_of = [](double n) { return static_cast<int>(std::floor(std::log2(n))); };
  coarsest_ = std::max(kFinest, std::min(levels_of(std::max(h, w) / (4. * kPatch) * std::sqrt(2.)), levels_of(static_cast<double>(std::min(h, w)) / kPatch)));
  levels_.resize(coarsest_ + 1);
  for (int l = kFinest; l <= coarsest_; ++l) {
    const int hl = ::tiles(h, 1 << l), wl = ::tiles(w, 1 << l);
    for (int s = 0; s < Frames::kSlots && l > 2; ++s) {
      small_memory_[s].emplace_back();
      small_[s].push_back(vk.images(wl, hl, {{VK_FORMAT_R16_SFLOAT, 2}}, &small_memory_[s].back())[0]);
    }
    for (int d = 0; d < 2; ++d) {
      levels_[l].dense[d] = vk.images(wl, hl, {{VK_FORMAT_R16G16_SFLOAT, 4}}, &levels_[l].dense_memory[d])[0];
      levels_[l].flow[d] = vk.images(wl, hl, {{VK_FORMAT_R16G16_SFLOAT, 4}}, &levels_[l].flow_memory[d])[0];
    }
  }
  grid_ = {::tiles(h, kBlock), ::tiles(w, kBlock)};
  half_grid_ = {::tiles(::tiles(h, 2), kBlock), ::tiles(::tiles(w, 2), kBlock)};
  top_ = {::tiles(::tiles(h, 8), kBlock), ::tiles(::tiles(w, 8), kBlock)};
  const size_t patches = (static_cast<size_t>(h) / (kStride << kFinest) + 1) * (w / (kStride << kFinest) + 1);
  for (int d = 0; d < 2; ++d) {
    for (int k = 0; k < 2; ++k)
      patches_[d][k] = vk.buffer(patches * 8), half_[d][k] = vk.buffer(half_grid_.blocks() * 4), fine_[d][k] = vk.buffer(grid_.blocks() * 4);
    coarse_[d] = vk.buffer((top_.blocks() + 3) * 4);
    for (Buf* b : {&found_[d], &covered_[d], &field_[d], &chosen_[d]}) *b = vk.buffer(grid_.blocks() * 4);
  }
  model_ = vk.buffer(32), lists_ = vk.buffer(grid_.blocks() * kList * 4), shown_ = vk.buffer(grid_.blocks() * 4), weights_ = vk.buffer(grid_.blocks() * 8);
}

Program Opponents::part(const std::string& key, const std::function<void(Program&)>& make) {
  Program& p = parts_[key];
  if (p.empty()) make(p);
  return p;
}

Program Opponents::at_time(Program p, float t) {
  for (Launch& l : p)
    if (l.time_at >= 0) std::memcpy(&l.args[l.time_at], &t, sizeof(t));
  return p;
}

// Grey levels 0 to 255 from the samples of a level
float2 Opponents::range(int level, bool full_range) const {
  const float gain = level || frames_.video.rgb ? 1 : frames_.gain;
  if (full_range || frames_.video.rgb) return {gain * 255, 0};
  return {gain * frames_.codes / static_cast<float>(219 << (frames_.video.bits - 8)) * 255, -16.f / 219 * 255};
}

template <class F>
void Opponents::both(Program& p, int i, int j, F make) {
  p.push_back(make(0, i, j));
  p.back().parallel = true;
  p.push_back(make(1, j, i));
}

void Opponents::smaller(Program& p, int slot) {
  for (size_t k = 0; k < small_[slot].size(); ++k) {
    const Img& to = small_[slot][k];
    p.push_back(vk_.launch("luma_half", "smaller luma", {tex(luma(slot, static_cast<int>(k) + 2)), small_memory_[slot][k]},
                           HalfArgs{to.h, to.w, static_cast<int>(to.pitch / 2)}, groups(to.w, 16), groups(to.h, 4)));
  }
}

void Opponents::dis(Program& p, int i, int j, bool full_range) {
  for (int l = coarsest_; l >= kFinest; --l) {
    const std::string at = " 1/" + std::to_string(1 << l);
    const Level& level = levels_[l];
    const Level& before = levels_[std::min(l + 1, coarsest_)];
    DisArgs a = {};
    a.range = range(l, full_range), a.h = luma(i, l).h, a.w = luma(i, l).w, a.rows = 1 + std::max(a.h - kPatch, 0) / kStride,
    a.columns = 1 + std::max(a.w - kPatch, 0) / kStride;
    a.pitch = static_cast<int>(level.flow[0].pitch / 4), a.first = l == coarsest_, a.steps = kSteps, a.stride = kStepLength;
    const std::vector<int>& reach = kReach[std::min(l - kFinest, 2)];
    const int rounds = static_cast<int>(reach.size());
    for (int r = 0; r < rounds; ++r)
      both(p, i, j, [&](int d, int x, int y) {
        a.reach = reach[r];
        return vk_.launch("dis_search", "DIS search" + at, {tex(luma(x, l)), tex(luma(y, l)), tex(before.flow[d]), patches_[d][1 - r % 2], patches_[d][r % 2]},
                          a, groups(a.columns, 8), groups(a.rows, 8));
      });
    both(p, i, j, [&](int d, int x, int y) {
      return vk_.launch("dis_dense", "DIS flow of pixels" + at, {tex(luma(x, l)), tex(luma(y, l)), patches_[d][(rounds - 1) % 2], level.dense_memory[d]}, a,
                        groups(a.w, 8), groups(a.h, 8));
    });
    both(p, i, j, [&](int d, int x, int y) {
      return vk_.launch(Kernel("dis_refine", {kFixed, kSweeps}), "DIS refinement" + at,
                        {tex(luma(x, l)), tex(luma(y, l)), tex(level.dense[d]), level.flow_memory[d]}, a, groups(a.w, kRefined), groups(a.h, kRefined));
    });
  }
}

void Opponents::memc(Program& p, int i, int j, bool full_range, bool follows) {
  MemcArgs a = {};
  a.h = frames_.plane[0].size.h, a.w = frames_.plane[0].size.w, a.coarse_rows = top_.rows, a.coarse_columns = top_.columns, a.before = follows;
  a.range = range(2, full_range);
  both(p, i, j, [&](int d, int x, int y) {
    return vk_.launch("memc_top", "MEMC first vectors", {tex(luma(x, 2)), tex(luma(y, 2)), coarse_[d]}, a, top_.columns, top_.rows);
  });
  both(p, i, j, [&](int d, int, int) { return vk_.launch("memc_common", "MEMC common vectors", {coarse_[d]}, a, 1); });
  a.range = range(2, full_range), a.rows = half_grid_.rows, a.columns = half_grid_.columns;
  for (a.round = 0; a.round < kHalf; ++a.round)
    both(p, i, j, [&](int d, int x, int y) {
      const int r = a.round % 2;
      const Buf& before = a.round ? half_[d][1 - r] : found_[1];
      MemcArgs b = a;
      b.before = follows && d == 0;  // the field of the frames before that begins at the first frame
      return vk_.launch("memc_search_half", "MEMC search, blocks of 16",
                        {tex(luma(x, 2)), tex(luma(y, 2)), coarse_[d], before, half_[1 - d][1 - r], half_[d][r]}, b, groups(a.columns, 8), groups(a.rows, 8));
    });
  a.range = range(1, full_range), a.coarse_rows = a.rows, a.coarse_columns = a.columns, a.rows = grid_.rows, a.columns = grid_.columns;
  for (a.round = 0; a.round < kFine; ++a.round)
    both(p, i, j, [&](int d, int x, int y) {
      const Buf &coarse = half_[d][(kHalf - 1) % 2], &before = fine_[d][1 - a.round % 2];
      return vk_.launch("memc_search", "MEMC search, blocks of 8", {tex(luma(x, 1)), tex(luma(y, 1)), coarse, before, before, fine_[d][a.round % 2]}, a,
                        groups(a.columns, 8), groups(a.rows, 8));
    });
  const uint32_t across = groups(a.columns, 8), down = groups(a.rows, 8);
  both(p, i, j, [&](int d, int x, int y) {
    return vk_.launch("memc_median", "MEMC median", {tex(luma(x, 1)), tex(luma(y, 1)), fine_[d][(kFine - 1) % 2], found_[d]}, a, across, down);
  });
  both(p, i, j, [&](int d, int, int) {
    a.back = d;
    return vk_.launch("memc_model", "MEMC pan and zoom", {found_[d], model_}, a, 1);
  });
  p.back().parallel = true;
  both(p, i, j, [&](int d, int, int) { return vk_.launch("memc_covered", "MEMC covered", {found_[d], found_[1 - d], covered_[d]}, a, across, down); });
  both(p, i, j, [&](int d, int, int) {
    a.back = d;
    return vk_.launch("memc_background", "MEMC background", {found_[d], covered_[d], model_, field_[d]}, a, across, down);
  });
}

// The field of the new frame
void Opponents::between(Program& p, int i, int j, bool full_range) {
  MemcArgs a = {};
  a.h = frames_.plane[0].size.h, a.w = frames_.plane[0].size.w, a.rows = grid_.rows, a.columns = grid_.columns, a.range = range(1, full_range);
  const Bind x = tex(luma(i, 1)), y = tex(luma(j, 1));
  const size_t first = p.size();
  const auto add = [&](const char* kernel, const char* role, const std::vector<Bind>& binds) {
    p.push_back(vk_.launch(kernel, role, binds, a, groups(a.columns, 8), groups(a.rows, 8)));
  };
  for (a.round = 0; a.round < 2; ++a.round) add("memc_land", "MEMC vectors at t", {field_[0], field_[1], lists_});
  for (a.round = 0; a.round < kChoices; ++a.round)
    add("memc_choose", "MEMC choice", {x, y, lists_, field_[0], a.round ? chosen_[0] : field_[0], chosen_[a.round]});
  add("memc_median_between", "MEMC median at t", {x, y, chosen_[kChoices - 1], shown_});
  add("memc_weigh", "MEMC weights", {x, y, shown_, weights_});
  for (size_t k = first; k < p.size(); ++k) p[k].time_at = offsetof(MemcArgs, t);
}

void Opponents::write(Program& p, rife_method method, int i, int j, int chroma_location, const rife_area& area) {
  enum { kBilinear, kCatmullRom, kCatmullRomSampler, kBspline };  // sampling.slang
  const bool bspline = frames_.filter == Model::BSPLINE;
  for (int first = 0, count; first < 3; first += count) {
    const Frames::Plane& plane = frames_.plane[first];
    count = frames_.together(first);
    BesideArgs a = {};
    std::vector<Bind> binds = {frames_.output};
    for (const int slot : {i, j})
      for (int k = 0; k < 3; ++k) {
        const Frames::Slot& s = frames_.slot[slot];
        const int q = first + (k < count ? k : 0);
        binds.push_back(tex(bspline ? s.coefficients[first] : s.plane[q]));
        a.at[k] = frames_.plane[q].at;
      }
    if (method == RIFE_MEMC)
      binds.insert(binds.end(), {shown_, weights_});
    else
      binds.insert(binds.end(), {tex(levels_[kFinest].flow[0]), tex(levels_[kFinest].flow[1])});
    a.range = {static_cast<float>(1 << kFinest), 1.f / static_cast<float>(1 << kFinest)};
    a.area = {(area.x + plane.sub_x) >> plane.sub_x, std::min((area.x + area.width + plane.sub_x) >> plane.sub_x, plane.size.w),
              (area.y + plane.sub_y) >> plane.sub_y, std::min((area.y + area.height + plane.sub_y) >> plane.sub_y, plane.size.h)};
    a.sub = {static_cast<float>(1 << plane.sub_x), static_cast<float>(1 << plane.sub_y)};
    if (first) a.shift = frames_.chroma_shift(chroma_location);
    a.inv = {1.f / static_cast<float>(plane.size.w), 1.f / static_cast<float>(plane.size.h)};
    a.size = {static_cast<float>(frames_.plane[0].size.w), static_cast<float>(frames_.plane[0].size.h)};
    a.pitch = plane.row_words, a.gain = frames_.gain, a.codes = frames_.codes, a.rows = grid_.rows, a.columns = grid_.columns;
    const int pixels = 4 / plane.bytes, words = groups(a.area[1], pixels) - a.area[0] / pixels;
    p.push_back(vk_.launch(Kernel(method == RIFE_MEMC ? "beside_memc" : "beside_dis", {0, 0, 0,
                                                                                       bspline                             ? kBspline
                                                                                       : frames_.filter == Model::BILINEAR ? kBilinear
                                                                                                                           : kCatmullRom,
                                                                                       pixels, count}),
                           method == RIFE_MEMC ? "MEMC output" : "DIS output", binds, a, groups(words, 8), groups(a.area[3] - a.area[2], 8)));
    p.back().time_at = offsetof(BesideArgs, t), p.back().parallel = true;
  }
  p.back().parallel = false;
}

Program Opponents::motion(rife_method method, int i, int j, bool full_range, bool follows) {
  follows &= method == RIFE_MEMC;
  const std::string key =
      "motion " + std::to_string(method) + " " + std::to_string(i) + "-" + std::to_string(j) + (full_range ? " full" : "") + (follows ? " follows" : "");
  return part(key, [&](Program& p) { method == RIFE_MEMC ? memc(p, i, j, full_range, follows) : dis(p, i, j, full_range); });
}

Program Opponents::output(rife_method method, int i, int j, float t, bool full_range, int chroma_location, const rife_area& area) {
  std::string key = "output";
  for (const int n : {static_cast<int>(method), i, j, static_cast<int>(full_range), chroma_location, area.x, area.y, area.width, area.height})
    key += " " + std::to_string(n);
  return at_time(part(key,
                      [&](Program& p) {
                        if (method == RIFE_MEMC) between(p, i, j, full_range);
                        write(p, method, i, j, chroma_location, area);
                      }),
                 t);
}
