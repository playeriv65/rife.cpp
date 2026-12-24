#include "opponents.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstring>
#include <tuple>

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
constexpr int kBlock = 8, kList = 32;              // MEMC: pixels per block; words per list (lists.slang)
constexpr int kHalf = 3, kFine = 1, kChoices = 2;  // its rounds of search for blocks of 16 and 8 pixels, and of choice at time t
constexpr int kMargin = 128;                       // pixels around the area in which the motion is known: as far as MEMC looks
constexpr int kRefined = 40, kBorder = 4;          // pixels of a group of dis_refine.slang, and around them

uint32_t groups(int n, int size) { return static_cast<uint32_t>((n + size - 1) / size); }

std::string key(std::string name, rife_method method, std::initializer_list<int> more, const rife_area& area) {
  for (const int n : {static_cast<int>(method), area.x, area.y, area.width, area.height}) name += ' ' + std::to_string(n);
  for (const int n : more) name += ' ' + std::to_string(n);
  return name;
}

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

void Opponents::forget() { known_ = {}, std::fill(std::begin(ready_), std::end(ready_), kNone); }

Program Opponents::beside(rife_method method, const int slots[2], const uint64_t ids[2], float t, bool full_range, int chroma_location, const rife_area& area) {
  Program all;
  const auto add = [&](const Program& p) { all.insert(all.end(), p.begin(), p.end()); };
  for (const int k : {0, 1}) {
    if (ready_[slots[k]] == ids[k]) continue;
    add(prepare(slots[k]));
    ready_[slots[k]] = ids[k];
  }
  const bool same = known_.method == method &&
                    std::tie(area.x, area.y, area.width, area.height) == std::tie(known_.area.x, known_.area.y, known_.area.width, known_.area.height);
  if (!same || known_.a != ids[0] || known_.b != ids[1]) {
    add(motion(method, slots[0], slots[1], full_range, same && known_.b == ids[0], area));
    known_ = {method, ids[0], ids[1], area};
  }
  add(output(method, slots[0], slots[1], t, full_range, chroma_location, area));
  return all;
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

// Everything within kMargin of an area, in blocks of so many pixels; begins at a multiple of `step` blocks
Opponents::Part Opponents::around(const rife_area& area, int pixels, int step) const {
  Part r = {};
  const int from[] = {area.x, area.y}, size[] = {area.width, area.height}, whole[] = {frames_.plane[0].size.w, frames_.plane[0].size.h};
  for (int k = 0; k < 2; ++k) {
    r.begin[k] = std::max(from[k] - kMargin, 0) / (pixels * step) * step;
    r.end[k] = std::min(::tiles(from[k] + size[k] + kMargin, pixels), ::tiles(whole[k], pixels));
  }
  return r;
}

// From the finest level on: what each needs of the one before
std::vector<Opponents::LevelParts> Opponents::parts_of_levels(const rife_area& area) const {
  std::vector<LevelParts> parts(coarsest_ + 1);
  Part wanted = around(area, 1 << kFinest, 1);
  for (int l = kFinest; l <= coarsest_; ++l) {
    const Img& map = luma(0, l);
    const int size[] = {map.w, map.h};
    LevelParts& p = parts[l];
    for (int k = 0; k < 2; ++k) {
      const int patches = 1 + std::max(size[k] - kPatch, 0) / kStride;
      p.flow.begin[k] = std::max(wanted.begin[k], 0) / kRefined * kRefined, p.flow.end[k] = std::min(wanted.end[k], size[k]);
      p.dense.begin[k] = std::max(p.flow.begin[k] - kBorder, 0) / 8 * 8,
      p.dense.end[k] = std::min(::tiles(p.flow.end[k] - p.flow.begin[k], kRefined) * kRefined + p.flow.begin[k] + kBorder, size[k]);
      p.patches.begin[k] = std::max(p.dense.begin[k] - kPatch, 0) / kStride / 8 * 8, p.patches.end[k] = std::min(p.dense.end[k] / kStride + 1, patches);
      wanted.begin[k] = p.patches.begin[k] * kStride / 2 - 2, wanted.end[k] = (p.patches.end[k] * kStride + kPatch) / 2 + 2;
    }
  }
  return parts;
}

void Opponents::dis(Program& p, int i, int j, bool full_range, const rife_area& area) {
  const std::vector<LevelParts> parts = parts_of_levels(area);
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
        a.reach = reach[r], a.begin = parts[l].patches.begin, a.end = parts[l].patches.end;
        return vk_.launch("dis_search", "DIS search" + at, {tex(luma(x, l)), tex(luma(y, l)), tex(before.flow[d]), patches_[d][1 - r % 2], patches_[d][r % 2]},
                          a, parts[l].patches.across(8), parts[l].patches.down(8));
      });
    a.begin = parts[l].dense.begin, a.end = parts[l].dense.end;
    both(p, i, j, [&](int d, int x, int y) {
      return vk_.launch("dis_dense", "DIS flow of pixels" + at, {tex(luma(x, l)), tex(luma(y, l)), patches_[d][(rounds - 1) % 2], level.dense_memory[d]}, a,
                        parts[l].dense.across(8), parts[l].dense.down(8));
    });
    a.begin = parts[l].flow.begin, a.end = parts[l].flow.end;
    both(p, i, j, [&](int d, int x, int y) {
      return vk_.launch(Kernel("dis_refine", {kFixed, kSweeps}), "DIS refinement" + at,
                        {tex(luma(x, l)), tex(luma(y, l)), tex(level.dense[d]), level.flow_memory[d]}, a, parts[l].flow.across(kRefined),
                        parts[l].flow.down(kRefined));
    });
  }
}

void Opponents::memc(Program& p, int i, int j, bool full_range, bool follows, const rife_area& area) {
  const Part large = around(area, 2 * kBlock, 8), small = around(area, kBlock, 16);  // both begin at the same place
  Part first = large;                                                                // blocks of 64 pixels
  for (int k = 0; k < 2; ++k) first.begin[k] /= 4, first.end[k] = ::tiles(first.end[k], 4);
  MemcArgs a = {};
  a.h = frames_.plane[0].size.h, a.w = frames_.plane[0].size.w, a.rows = top_.rows, a.columns = top_.columns, a.before = follows;
  a.range = range(2, full_range), a.begin = first.begin, a.end = first.end;
  both(p, i, j, [&](int d, int x, int y) {
    return vk_.launch("memc_top", "MEMC first vectors", {tex(luma(x, 2)), tex(luma(y, 2)), coarse_[d]}, a, first.across(1), first.down(1));
  });
  both(p, i, j, [&](int d, int, int) { return vk_.launch("memc_common", "MEMC common vectors", {coarse_[d]}, a, 1); });
  a.coarse_rows = a.rows, a.coarse_columns = a.columns, a.rows = half_grid_.rows, a.columns = half_grid_.columns, a.begin = large.begin, a.end = large.end;
  for (a.round = 0; a.round < kHalf; ++a.round)
    both(p, i, j, [&](int d, int x, int y) {
      const int r = a.round % 2;
      const Buf& before = a.round ? half_[d][1 - r] : found_[1];
      MemcArgs b = a;
      b.before = follows && d == 0;  // the field of the frames before that begins at the first frame
      return vk_.launch("memc_search_half", "MEMC search, blocks of 16",
                        {tex(luma(x, 2)), tex(luma(y, 2)), coarse_[d], before, half_[1 - d][1 - r], half_[d][r]}, b, large.across(8), large.down(8));
    });
  a.range = range(1, full_range), a.coarse_rows = a.rows, a.coarse_columns = a.columns, a.rows = grid_.rows, a.columns = grid_.columns, a.begin = small.begin,
  a.end = small.end;
  const uint32_t across = small.across(8), down = small.down(8);
  for (a.round = 0; a.round < kFine; ++a.round)
    both(p, i, j, [&](int d, int x, int y) {
      const Buf &coarse = half_[d][(kHalf - 1) % 2], &before = fine_[d][1 - a.round % 2];
      return vk_.launch("memc_search", "MEMC search, blocks of 8", {tex(luma(x, 1)), tex(luma(y, 1)), coarse, before, before, fine_[d][a.round % 2]}, a, across,
                        down);
    });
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
void Opponents::between(Program& p, int i, int j, bool full_range, const rife_area& area) {
  const Part part = around(area, kBlock, 16);
  MemcArgs a = {};
  a.h = frames_.plane[0].size.h, a.w = frames_.plane[0].size.w, a.rows = grid_.rows, a.columns = grid_.columns, a.range = range(1, full_range),
  a.begin = part.begin, a.end = part.end;
  const Bind x = tex(luma(i, 1)), y = tex(luma(j, 1));
  const size_t first = p.size();
  const auto add = [&](const char* kernel, const char* role, const std::vector<Bind>& binds) {
    p.push_back(vk_.launch(kernel, role, binds, a, part.across(8), part.down(8)));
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
    if (method == RIFE_DIS) {
      const Part known = parts_of_levels(area)[kFinest].flow;
      a.known = {known.begin[0] + 0.5f, known.begin[1] + 0.5f, known.end[0] - 0.5f, known.end[1] - 0.5f};
    }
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

Program Opponents::motion(rife_method method, int i, int j, bool full_range, bool follows, const rife_area& area) {
  follows &= method == RIFE_MEMC;
  return part(key("motion", method, {i, j, full_range, follows}, area), [&](Program& p) {
    if (method == RIFE_MEMC)
      memc(p, i, j, full_range, follows, area);
    else
      dis(p, i, j, full_range, area);
  });
}

Program Opponents::output(rife_method method, int i, int j, float t, bool full_range, int chroma_location, const rife_area& area) {
  return at_time(part(key("output", method, {i, j, full_range, chroma_location}, area),
                      [&](Program& p) {
                        if (method == RIFE_MEMC) between(p, i, j, full_range, area);
                        write(p, method, i, j, chroma_location, area);
                      }),
                 t);
}
