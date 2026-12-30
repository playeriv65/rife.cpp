#include "network.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <functional>

#include "../../core/check.h"
#include "../../core/compare.h"
#include "../../core/failure.h"

namespace cpu {
namespace {

constexpr float kDamping = 4.f / (255 * 255);     // added to the mean squares of the differences between neighbouring pixels, whose codes go from 0 to 1
constexpr float kEnough = 2.f / 255;              // the correction at 1 / 1 is left out where the one before leaves less difference than this
constexpr float kFarthest[] = {1.5f, 1.5f, 3.f};  // steps of the correction at 1 / 1, 1 / 2, 1 / 4, in pixels of the frame
constexpr int kLevel = 16;                        // values per place of what a block returns
constexpr int kFieldValues = 5;                   // flow and mask

constexpr int kPieces = 30, kSmall = 256;  // squares of a large map that a thread takes at a time; of a map that all threads share
constexpr int kWorthSquares = 100;         // places of a map, else its margins are most of the work

int parts(int n, int size) { return (n + size - 1) / size; }
float ratio(int a, int b) { return static_cast<float>(a) / static_cast<float>(b); }

}  // namespace

// ------------------------------------------------------------------------------------------------------------ memory

Values::Values(int height, int width, int channels, int margin) : Map{nullptr, 0, height, width, channels} {
  pitch = static_cast<ptrdiff_t>(width + 2 * margin) * channels + kPanel;
  memory_ = Memory<float>(static_cast<size_t>(pitch) * (height + 2 * margin) + kPanel);
  at = memory_.data() + margin * pitch + static_cast<ptrdiff_t>(margin) * channels;
}

Lattice::Lattice(int height, int width, int values, float step_x, float step_y, float first_place)
    : Field{nullptr, 0, parts(width, 8) * 8 + 8, height, width, {step_x, step_y}, first_place} {
  pitch = apart * values, memory_ = Memory<float>(static_cast<size_t>(pitch) * height), at = memory_.data();
}

Pixels::Pixels(int height, int width) : Plane{nullptr, 0, height, width} {
  pitch = static_cast<ptrdiff_t>(parts(width + 2 * kEdge, 32)) * 32 + 32;
  memory_ = Memory<int16_t>(static_cast<size_t>(pitch) * (height + 2 * kEdge));
  at = memory_.data() + kEdge * pitch + kEdge;
}
void Pixels::repeat_sides(int y) const {
  int16_t* const row = at + y * pitch;
  std::fill(row - kEdge, row, row[0]), std::fill(row + w, row + w + kEdge, row[w - 1]);
}
void Pixels::repeat_ends() const {
  const size_t bytes = static_cast<size_t>(w + 2 * kEdge) * sizeof(int16_t);
  for (int i = 1; i <= kEdge; ++i)
    std::memcpy(at - i * pitch - kEdge, at - kEdge, bytes), std::memcpy(at + (h - 1 + i) * pitch - kEdge, at + (h - 1) * pitch - kEdge, bytes);
}

Places::Places(const Positions& p, int count, float step, float first) {
  for (const float at : p.all()) {
    const float u = std::clamp(at / step - first, 0.f, static_cast<float>(count - 1));
    place.push_back(std::clamp(static_cast<int>(u), 0, std::max(count - 2, 0)));
    part.push_back(u - static_cast<float>(place.back()));
  }
  for (size_t i = 7; i < place.size(); ++i) wide |= place[i] - place[i - 7] > 7;
}

// ------------------------------------------------------------------------------------------------------------ weights

Layered::Layered(const Layer& l, const Rows& rows, bool three_by_three) : taps(three_by_three ? 9 : l.taps), inputs(l.k) {
  const int n = static_cast<int>(rows.size());
  constexpr int kHalf = kPanel / 2, kFew = 4, kVector = 8;
  for (int first = 0; first < n;) {
    const int rest = n - first, size = rest > kHalf ? kPanel : rest > kFew || inputs % kVector ? kHalf : kFew;
    Panel p = {Memory<float>(static_cast<size_t>(taps) * inputs * size), Memory<float>(kPanel), size};
    const auto row = [&](int i) { return first + i < n ? rows[first + i] : -1; };
    const auto value = [&](int t, int k, int i) { return half_to_float(three_by_three ? row(i) < 0 ? 0 : l.at3x3(row(i), t, k) : l.at(row(i), t, k)); };
    float* f = p.filter.data();
    const int together = size == kFew ? kVector : 1;  // inputs side by side
    for (int t = 0; t < taps; ++t)
      for (int k = 0; k < inputs; k += together)
        for (int i = 0; i < size; ++i)
          for (int j = 0; j < together; ++j) *f++ = value(t, k + j, i);
    for (int i = 0; i < size; ++i) p.bias.data()[i] = l.bias(row(i));
    panels.push_back(std::move(p)), first += size;
  }
}

Layered::Layered(const Layer& l) : taps(kSums), inputs(l.k), bias(static_cast<size_t>(parts(l.n, kPanel)) * kPanel) {
  static constexpr double kPoints[6][3] = {
      {1. / 4, 0, 0}, {-1. / 6, -1. / 6, -1. / 6}, {-1. / 6, 1. / 6, -1. / 6}, {1. / 24, 1. / 12, 1. / 6}, {1. / 24, -1. / 12, 1. / 6}, {0, 0, 1}};
  for (int first = 0; first < l.n; first += kPanel) {
    Panel p = {Memory<float>(static_cast<size_t>(kSums) * inputs * kPanel), {}, kPanel};
    for (int i = 0; i < std::min(kPanel, l.n - first); ++i) {
      bias.data()[first + i] = l.bias(first + i);
      for (int k = 0; k < inputs; ++k) {
        double f[9];
        for (int t = 0; t < 9; ++t) f[t] = half_to_float(l.at(first + i, t, k));
        for (int s = 0; s < kSums; ++s) {
          double sum = 0;
          for (int t = 0; t < 9; ++t) sum += kPoints[s / 6][t / 3] * kPoints[s % 6][t % 3] * f[t];
          p.filter.data()[(static_cast<size_t>(s) * inputs + k) * kPanel + i] = static_cast<float>(sum);
        }
      }
    }
    panels.push_back(std::move(p));
  }
}

// kind: "" all outputs in their order; "squares" the same for Network::in_squares; "3x3" of a transposed one, with 9 taps; "0" to "3" one parity of the last
// layer of a block: 4 places with 16 values each, "flow 0" to "flow 3" with 8, the flow and the mask, so that a panel is two places; "cell" the same of a last
// layer that is not transposed
const Layered& Weights::get(const std::string& name, const std::string& kind) {
  const std::string key = name + " " + kind;
  if (const auto it = layers_.find(key); it != layers_.end()) return it->second;
  constexpr int kValues = 13;  // flow, mask, 8 for the next block
  const Layer l(model, name, !kind.empty() && kind != "3x3" && kind != "squares" ? kValues : 0);
  if (kind == "squares") return layers_.emplace(key, Layered(l)).first->second;
  Rows r;
  if (kind.empty() || kind == "3x3") {
    r = rows(0, l.n);
  } else if (kind == "cell") {
    r = cell_rows();
  } else {
    const int parity = kind.back() - '0', n = kind.size() > 1 ? kLevel / 2 : kLevel;
    const Rows all = level_rows();
    for (int pixel = 0; pixel < 4; ++pixel) {
      const auto first = all.begin() + (parity * 4 + pixel) * kLevel;
      r.insert(r.end(), first, first + n);
    }
  }
  return layers_.emplace(key, Layered(l, r, kind == "3x3")).first->second;
}

// ------------------------------------------------------------------------------------------------------------ frames

namespace {

rife_video computed_of(rife_video v) {
  v.bits = std::min(v.bits, 16);  // floating point: 16 bits hold it as well as anybody can see
  v.order = 0, v.given_width = v.given_height = 0;
  return v;
}

// Output::filter
void polynomials(Model::Filter filter, int16_t o[4][2]) {
  double w[4][2] = {{0, 0.5}, {0, -1}, {0, 0}, {0, 0}};
  if (filter == Model::BSPLINE)
    w[0][0] = 1. / 48, w[1][0] = -0.125, w[2][0] = 0.25, w[3][0] = -1. / 6, w[0][1] = 23. / 48, w[1][1] = -0.625, w[2][1] = -0.25, w[3][1] = 0.5;
  if (filter == Model::CATMULL_ROM)
    w[0][0] = -0.0625, w[1][0] = 0.125, w[2][0] = 0.25, w[3][0] = -0.5, w[0][1] = 0.5625, w[1][1] = -1.375, w[2][1] = -0.25, w[3][1] = 1.5;
  for (int power = 0; power < 4; ++power)
    for (int k = 0; k < 2; ++k) o[power][k] = static_cast<int16_t>(std::lround(w[power][k] * kOne));
}

template <class T>
void unpack(const char* row, int samples, bool blue_first, int w, char* const to[3]) {
  for (int k = 0; k < 3; ++k) {
    const T* const from = reinterpret_cast<const T*>(row) + (blue_first ? 2 - k : k);
    if constexpr (std::is_same_v<T, float>) {
      auto* const o = reinterpret_cast<uint16_t*>(to[k]);
      for (int x = 0; x < w; ++x) o[x] = static_cast<uint16_t>(std::lround(std::clamp(from[x * samples], 0.f, 1.f) * 65535.f));
    } else {
      T* const o = reinterpret_cast<T*>(to[k]);
      for (int x = 0; x < w; ++x) o[x] = from[x * samples];
    }
  }
}
template <class T>
void pack(const char* const from[3], int samples, bool blue_first, int codes, int w, char* row) {
  for (int k = 0; k < samples; ++k) {
    T* const o = reinterpret_cast<T*>(row) + k;
    const char* const plane = k == 3 ? nullptr : from[blue_first ? 2 - k : k];
    if constexpr (std::is_same_v<T, float>)
      for (int x = 0; x < w; ++x) o[x * samples] = plane ? static_cast<float>(reinterpret_cast<const uint16_t*>(plane)[x]) / 65535.f : 1.f;
    else
      for (int x = 0; x < w; ++x) o[x * samples] = plane ? reinterpret_cast<const T*>(plane)[x] : static_cast<T>(codes);
  }
}

}  // namespace

Frames::Frames(Pool& pool, const Kernels& kernels, const rife_video& given, const Model& model)
    : video(computed_of(given)),
      codes(static_cast<float>((1 << video.bits) - 1)),
      pool_(pool),
      kernels_(kernels),
      given_(given),
      bytes_(video.bits > 8 ? 2 : 1),
      bspline_(model.filter == Model::BSPLINE),
      rgb_(model.rgb) {
  polynomials(model.filter, filter_);
  for (int i = 0; i < 3; ++i) {
    const int x = i ? video.subsample_x : 0, y = i ? video.subsample_y : 0;
    size_[i] = {(video.height + y) >> y, (video.width + x) >> x};
    whole_[i] = given.given_width ? Size{(given.given_height + y) >> y, (given.given_width + x) >> x} : size_[i];
    if (given.order)
      unpacked_[i].resize(static_cast<size_t>(whole_[i].h) * whole_[i].w * bytes_), made_[i].resize(static_cast<size_t>(size_[i].h) * size_[i].w * bytes_);
    if (given.given_width) scaled_[i].resize(static_cast<size_t>(size_[i].h) * size_[i].w * bytes_);
    for (Slot& s : slot) s.plane[i] = Pixels(size_[i].h, size_[i].w), s.luma[i] = Pixels(parts(video.height, 1 << i), parts(video.width, 1 << i));
    for (Slot& s : slot)
      if (rgb_) s.colour[i] = Pixels(video.height, video.width);
  }
}

// Where a sample sits: H.273 counts left (0), centre (1), top left (2), top (3), bottom left (4), bottom (5), relative to the 2 x 2 frame pixels that share it
Frames::Shift Frames::chroma_shift(int c) const {
  return {video.subsample_x && (c == 0 || c == 2 || c == 4) ? -0.5f : 0, !video.subsample_y ? 0 : c == 2 || c == 3 ? -0.5f : c == 4 || c == 5 ? 0.5f : 0};
}

Frames::Given Frames::computed(const rife_frame& f) {
  Given g = {};
  for (int i = 0; i < 3; ++i) g.at[i] = static_cast<const char*>(f.plane[i]), g.stride[i] = f.stride[i];
  if (given_.order) {
    const cpu::Frames::Size n = whole_[0];
    const ptrdiff_t row = static_cast<ptrdiff_t>(n.w) * bytes_;
    pool_.ranges(n.h, 32, [&](int first, int last) {
      for (int y = first; y < last; ++y) {
        const char* const from = static_cast<const char*>(f.plane[0]) + y * f.stride[0];
        char* const to[3] = {unpacked_[0].data() + y * row, unpacked_[1].data() + y * row, unpacked_[2].data() + y * row};
        const ::Samples s(given_);
        if (given_.bits == 32)
          unpack<float>(from, s.of_a_pixel, s.blue_first, n.w, to);
        else if (bytes_ == 2)
          unpack<uint16_t>(from, s.of_a_pixel, s.blue_first, n.w, to);
        else
          unpack<uint8_t>(from, s.of_a_pixel, s.blue_first, n.w, to);
      }
    });
    for (int i = 0; i < 3; ++i) g.at[i] = unpacked_[i].data(), g.stride[i] = row;
  }
  if (!given_.given_width) return g;
  scale(g, f.chroma_location);
  for (int i = 0; i < 3; ++i) g.at[i] = scaled_[i].data(), g.stride[i] = static_cast<ptrdiff_t>(size_[i].w) * bytes_;
  return g;
}

// As scale.slang: the mean of the pixels around, with the weights of a Hermite filter that reaches as far as two pixels of the result are apart
void Frames::scale(const Given& from, int chroma_location) {
  struct Taps {
    int count;
    std::vector<int> first;
    std::vector<float> weights;
  };
  const auto taps = [](int n, double step, double shift) {
    Taps t = {static_cast<int>(std::floor(2 * step)) + 1, {}, {}};
    for (int i = 0; i < n; ++i) {
      const double at = (i + 0.5) * step + shift;
      t.first.push_back(static_cast<int>(std::ceil(at - step - 0.5)));
      double sum = 0;
      std::vector<double> w(t.count);
      for (int k = 0; k < t.count; ++k) {
        const double d = std::min(std::abs(t.first.back() + k + 0.5 - at) / step, 1.0);
        sum += w[k] = (2 * d - 3) * d * d + 1;
      }
      for (const double v : w) t.weights.push_back(static_cast<float>(v / sum));
    }
    return t;
  };
  const double sx = static_cast<double>(whole_[0].w) / size_[0].w, sy = static_cast<double>(whole_[0].h) / size_[0].h;
  const Shift shift = chroma_shift(chroma_location);
  for (int p = 0; p < 3; ++p) {
    const Size n = size_[p], m = whole_[p];
    // Samples of colour sit `shift` pixels of the luma beside the centres of their own: in the result that is a longer way of the picture than before
    const Taps x = taps(n.w, sx, p ? shift.x * (sx - 1) / (1 << video.subsample_x) : 0),
               y = taps(n.h, sy, p ? shift.y * (sy - 1) / (1 << video.subsample_y) : 0);
    const auto rows = [&](auto sample, int begin, int end) {
      using T = decltype(sample);
      const int before = x.count, room = m.w + 2 * x.count;
      std::vector<float> line(room);
      for (int j = begin; j < end; ++j) {
        std::fill(line.begin(), line.end(), 0.f);
        for (int k = 0; k < y.count; ++k) {
          const T* const row = reinterpret_cast<const T*>(from.at[p] + std::clamp(y.first[j] + k, 0, m.h - 1) * from.stride[p]);
          const float w = y.weights[static_cast<size_t>(j) * y.count + k];
          float* const l = line.data() + before;
          for (int i = 0; i < m.w; ++i) l[i] += w * static_cast<float>(row[i]);
        }
        std::fill(line.begin(), line.begin() + before, line[before]), std::fill(line.begin() + before + m.w, line.end(), line[before + m.w - 1]);
        T* const o = reinterpret_cast<T*>(scaled_[p].data()) + static_cast<size_t>(j) * n.w;
        for (int i = 0; i < n.w; ++i) {
          const float *const l = line.data() + before + x.first[i], *const w = &x.weights[static_cast<size_t>(i) * x.count];
          float sum = 0;
          for (int k = 0; k < x.count; ++k) sum += l[k] * w[k];
          o[i] = static_cast<T>(std::clamp(sum + 0.5f, 0.f, codes));
        }
      }
    };
    pool_.ranges(n.h, 16, [&](int begin, int end) {
      if (bytes_ == 1)
        rows(uint8_t{}, begin, end);
      else
        rows(uint16_t{}, begin, end);
    });
  }
}

// Red, green and blue of the frame. Those of video by the matrix of BT.709, as Network::reduce_rgb of ../vulkan/network.cpp
void Frames::colours(const Given& g, const rife_frame& f, const Slot& to) const {
  const int w = video.width;
  if (video.rgb) {
    pool_.ranges(video.height, 32, [&](int first, int last) {
      for (int y = first; y < last; ++y)
        for (int p = 0; p < 3; ++p) kernels_.luma({{g.at[p] + y * g.stride[p]}, bytes_, {1 / codes}}, to.colour[p].at + y * to.colour[p].pitch, w);
    });
    return;
  }
  const Shift shift = chroma_shift(f.chroma_location);
  const Positions x(w, [&](int i) { return (static_cast<float>(i) + 0.5f - shift.x) / static_cast<float>(1 << video.subsample_x); }),
      y(video.height, [&](int i) { return (static_cast<float>(i) + 0.5f - shift.y) / static_cast<float>(1 << video.subsample_y); });
  const Places across(x, size_[1].w, 1, 0.5f), down(y, size_[1].h, 1, 0.5f);
  const Axis ax = across, ay = down;
  const auto unit = static_cast<float>(1 << (video.bits - 8));
  const bool full = f.full_range != 0;
  const float scale = full ? 1 / codes : 1 / (219 * unit), black = full ? 0 : 16.f / 219, tint = full ? 1 / codes : 1 / (224 * unit), grey = 128 * unit;
  constexpr float kRed = 0.2126f, kBlue = 0.0722f, kGreen = 1 - kRed - kBlue, kCr = 2 * (1 - kRed), kCb = 2 * (1 - kBlue);
  const auto rows = [&](auto sample, int begin, int end) {
    using T = decltype(sample);
    for (int j = begin; j < end; ++j) {
      const T* const luma = reinterpret_cast<const T*>(g.at[0] + j * g.stride[0]);
      const auto tinted = [&](int p, int i) {
        const T* const upper = reinterpret_cast<const T*>(g.at[p] + ay.place[j] * g.stride[p]);
        const T* const lower = reinterpret_cast<const T*>(g.at[p] + std::min(ay.place[j] + 1, size_[p].h - 1) * g.stride[p]);
        const int a = ax.place[i], b = std::min(a + 1, size_[p].w - 1);
        const auto between = [&](const T* row) { return static_cast<float>(row[a]) + ax.part[i] * (static_cast<float>(row[b]) - static_cast<float>(row[a])); };
        const float above = between(upper);
        return (above + ay.part[j] * (between(lower) - above) - grey) * tint;
      };
      for (int i = 0; i < w; ++i) {
        const float v = static_cast<float>(luma[i]) * scale - black, cb = tinted(1, i), cr = tinted(2, i);
        const float rgb[3] = {v + kCr * cr, v - (kRed * kCr * cr + kBlue * kCb * cb) / kGreen, v + kCb * cb};
        for (int c = 0; c < 3; ++c) to.colour[c].at[j * to.colour[c].pitch + i] = static_cast<int16_t>(std::lrint((rgb[c] - kMiddle) * kUnit));
      }
    }
  };
  pool_.ranges(video.height, 16, [&](int begin, int end) { bytes_ == 1 ? rows(uint8_t{}, begin, end) : rows(uint16_t{}, begin, end); });
}

void Frames::take(int s, const rife_frame& f) {
  const Given g = computed(f);
  Slot& to = slot[s];
  if (rgb_) colours(g, f, to);
  constexpr int kRows = 32;
  static constexpr float kLuma[] = {0.2126f, 0.7152f, 0.0722f};
  const float gain = 1 / codes;
  pool_.ranges(video.height, kRows, [&](int first, int last) {
    for (int y = first; y < last; ++y) {
      cpu::Samples row = {{g.at[0] + y * g.stride[0]}, bytes_, {gain}};
      for (int i = 0; i < 3 && video.rgb; ++i) row.rows[i] = g.at[i] + y * g.stride[i], row.scale[i] = kLuma[i] * gain;
      kernels_.luma(row, to.luma[0].at + y * to.luma[0].pitch, video.width), to.luma[0].repeat_sides(y);
    }
  });
  to.luma[0].repeat_ends();
  for (int l = 1; l < 3; ++l) {
    const Pixels &from = to.luma[l - 1], &o = to.luma[l];
    pool_.ranges(o.h, kRows, [&](int first, int last) {
      for (int y = first; y < last; ++y) {
        const int16_t* const row = from.at + 2 * y * from.pitch;
        kernels_.halve(row, row + from.pitch, o.at + y * o.pitch, o.w), o.repeat_sides(y);
      }
    });
    o.repeat_ends();
  }
  for (int p = 0; p < 3; ++p) {
    const Pixels& o = to.plane[p];
    pool_.ranges(o.h, kRows, [&](int first, int last) {
      std::vector<float> line(o.w + 32);
      const auto row = [&](int y) { return g.at[p] + std::clamp(y, 0, o.h - 1) * g.stride[p]; };
      for (int y = first; y < last; ++y) {
        int16_t* const at = o.at + y * o.pitch;
        if (bspline_) {
          const void* rows[9];
          for (int k = 0; k < 9; ++k) rows[k] = row(y + k - 4);
          kernels_.coefficients(rows, bytes_, gain, line.data(), at, o.w);
        } else {
          kernels_.luma({{row(y)}, bytes_, {gain}}, at, o.w);
        }
        o.repeat_sides(y);
      }
    });
    o.repeat_ends();
  }
}

Cells Frames::cells(const rife_frame& f) {
  const Given g = computed(f);
  rife_frame first = {};
  first.plane[0] = g.at[0], first.stride[0] = g.stride[0];
  return cells_of(video, first);
}

void Frames::pass(const rife_frame& f, const rife_output& out) {
  const Given g = computed(f);
  if (given_.order) {
    write(g, out);
    return;
  }
  for (int p = 0; p < 3; ++p)
    for (int y = 0; y < size_[p].h; ++y)
      std::memcpy(static_cast<char*>(out.plane[p]) + y * out.stride[p], g.at[p] + y * g.stride[p], static_cast<size_t>(size_[p].w) * bytes_);
}

// The planes as one with the samples of a pixel side by side
void Frames::write(const Given& g, const rife_output& out) const {
  const ::Samples s(given_);
  pool_.ranges(video.height, 32, [&](int first, int last) {
    for (int y = first; y < last; ++y) {
      const char* const from[3] = {g.at[0] + y * g.stride[0], g.at[1] + y * g.stride[1], g.at[2] + y * g.stride[2]};
      char* const to = static_cast<char*>(out.plane[0]) + y * out.stride[0];
      const int most = static_cast<int>(codes);
      if (given_.bits == 32)
        pack<float>(from, s.of_a_pixel, s.blue_first, most, video.width, to);
      else if (bytes_ == 2)
        pack<uint16_t>(from, s.of_a_pixel, s.blue_first, most, video.width, to);
      else
        pack<uint8_t>(from, s.of_a_pixel, s.blue_first, most, video.width, to);
    }
  });
}

// The maps for an output at time t, see Time
Field Frames::moved(const Field& f, float t, Lattice& to) {
  if (to.h != f.h || to.w != f.w) to = Lattice(f.h, f.w, kFieldValues, f.step[0], f.step[1], f.first);
  to.step[0] = f.step[0], to.step[1] = f.step[1], to.first = f.first;
  pool_.ranges(f.h, 32, [&](int first, int last) {
    for (int y = first; y < last; ++y) {
      const float* const from = f.at + y * f.pitch;
      float* const o = to.at + y * to.pitch;
      for (int k = 0; k < 2; ++k) {
        const float *const f0 = from + k * f.apart, *const f1 = f0 + 2 * f.apart;
        float *const step = o + k * f.apart, *const way = step + 2 * f.apart;
        for (int x = 0; x < f.w; ++x) step[x] = (t - 1) * f0[x] - t * f1[x], way[x] = f1[x] - f0[x];
      }
      std::copy_n(from + 4 * f.apart, f.w, o + 4 * f.apart);
    }
  });
  return to;
}

void Frames::output(int a, int b, const Shown& shown, int chroma_location, const rife_output& out) {
  Given made = {};
  if (given_.order)
    for (int p = 0; p < 3; ++p) made.at[p] = made_[p].data(), made.stride[p] = static_cast<ptrdiff_t>(size_[p].w) * bytes_;
  const float run = shown.run, t = shown.t;
  // Where the pixels, or the samples of a plane, or the places of a field are
  const auto position = [&](int plane, int down, int n, auto at) -> const Positions& {
    Positions& p = positions_[{plane, down, plane ? chroma_location : 0}];
    if (p.all().empty()) p = Positions(n, at);
    return p;
  };
  const auto motion_of = [&](const Shown& s, int plane, const Positions& x, const Positions& y, float first, float second) {
    const auto axis = [&](const Field& f, int down) -> Axis {
      if (!f.h) return {};
      const int count = down ? f.h : f.w;
      Places& p = places_[{plane, down, plane ? chroma_location : 0, count, f.step[down], f.first}];
      if (p.place.empty()) p = Places(down ? y : x, count, f.step[down], f.first);
      return p;
    };
    return Motion{s.field, axis(s.field, 0), axis(s.field, 1), s.fine, axis(s.fine, 0), axis(s.fine, 1), s.u, axis(s.u, 0), axis(s.u, 1), {first, second}};
  };

  // For another time than that of the flow the motion is looked up once more, at the places of a field of its own
  const bool other = run != t;
  constexpr int kValues = 3;
  const int step = shown.sparse ? 2 : 1, key = 2 + step;  // pixels from place to place; the first number of its positions, behind those of the planes
  const auto apart = static_cast<float>(step);
  Time time = {{}, t, 0, {static_cast<float>(video.width), static_cast<float>(video.height)}, {}};
  if (other) {
    constexpr float kCertain = 100;  // at t = 0 and 1
    time.odds = std::clamp(3 * std::log((1 - t) / t), -kCertain, kCertain);
    time.to = {nullptr, 0, 0, parts(video.height, step), parts(video.width, step), {apart, apart}, 0.5f};
    time.to.apart = parts(time.to.w, 8) * 8 + 8, time.to.pitch = time.to.apart * kValues;
    const auto middle = [&](int i) { return (static_cast<float>(i) + 0.5f) * apart; };
    const Shown there = {moved(shown.field, t, moved_[0]), shown.fine.at ? moved(shown.fine, t, moved_[1]) : Field{}, shown.u, run, t, false};
    time.motion = motion_of(there, key, position(key, 0, time.to.w, middle), position(key, 1, time.to.h, middle), 2 * (t - run), -2);
  }
  const Shown seen = other ? Shown{time.to, {}, {}, t, t, false} : shown;

  const bool alike = !video.subsample_x && !video.subsample_y;
  std::vector<Output> planes;  // of the same size each
  for (int first = 0, count = 0; first < 3; first += count) {
    count = alike ? 3 : first ? 2 : 1;
    const int sx = first && video.subsample_x ? 2 : 1, sy = first && video.subsample_y ? 2 : 1;
    const Size n = size_[first];
    const Shift shift = first ? chroma_shift(chroma_location) : Shift{0, 0};
    const Positions& x = position(first, 0, n.w, [&](int i) { return (static_cast<float>(i) + 0.5f) * static_cast<float>(sx) + shift.x; });
    const Positions& y = position(first, 1, n.h, [&](int i) { return (static_cast<float>(i) + 0.5f) * static_cast<float>(sy) + shift.y; });
    Output o = {motion_of(seen, first, x, y, 2 * run, 2 * run - 2),
                {other ? -t : 0, other ? 1 - t : 0},
                {},
                count,
                n.w,
                n.h,
                {},
                {1.f / static_cast<float>(sx), 1.f / static_cast<float>(sy)},
                {},
                {},
                bytes_,
                codes};
    std::copy_n(&filter_[0][0], 8, &o.filter[0][0]);
    for (int p = 0; p < count; ++p) {
      o.frame[0][p] = slot[a].plane[first + p], o.frame[1][p] = slot[b].plane[first + p];
      o.out[p] = given_.order ? made_[first + p].data() : out.plane[first + p];
      o.stride[p] = given_.order ? made.stride[first + p] : out.stride[first + p];
    }
    planes.push_back(o);
  }
  constexpr int kRows = 16;  // of the frame; those of the field that they need stay in the second cache
  pool_.ranges(video.height, kRows, [&](int begin, int end) {
    const auto rows = [&](const Output& o, int row) { return row < video.height ? static_cast<int>(static_cast<float>(row) * o.per_pixel[1]) : o.h; };
    thread_local std::vector<float> mine;
    Time field = time;
    if (other) {
      int first = field.to.h, last = 0;
      for (const Output& o : planes)
        if (rows(o, begin) < rows(o, end))
          first = std::min(first, o.motion.y.place[rows(o, begin)]), last = std::max(last, o.motion.y.place[rows(o, end) - 1] + 2);
      last = std::min(last, field.to.h);
      const size_t needed = static_cast<size_t>(last - first) * field.to.pitch;
      if (mine.size() < needed) mine.resize(needed);
      field.to.at = mine.data() - first * field.to.pitch;  // only these rows are there
      for (int row = first; row < last; ++row) kernels_.move(field, row);
    }
    for (Output o : planes) {
      if (other) o.motion.field = field.to;
      for (int row = rows(o, begin); row < rows(o, end); ++row) kernels_.output(o, row);
    }
  });
  if (given_.order) write(made, out);
}

// ------------------------------------------------------------------------------------------------------------ network

Picture picture_of(const rife_video& v, int level_lines, int limit, int multiple) {
  const int shorter = std::min(v.width, v.height);
  int most = shorter;
  for (const int n : {level_lines, limit})
    if (n) most = std::min(most, n);
  const auto scaled = [&](int n) { return parts(static_cast<int>(std::floor(static_cast<double>(n) * most / shorter + 0.5)), multiple) * multiple; };
  return {scaled(v.height), scaled(v.width)};
}

// n pixels, `step` for each of the m new ones, with a triangle `width` times as wide as two of the new pixels, where those are fewer
Network::Triangle Network::triangle(int n, int m, double step, float width, int multiple) {
  Triangle t;
  const double reach = step > 1 ? width * step : 1;
  t.taps = parts(std::min(static_cast<int>(std::ceil(2 * reach)) + 1, n), multiple) * multiple;
  for (int i = 0; i < m; ++i) {
    const double centre = (i + 0.5) * step;
    const int first = std::clamp(static_cast<int>(std::ceil(centre - reach - 0.5)), 0, n - 1);
    std::vector<double> w(t.taps);
    double sum = 0;
    for (int k = 0; k < t.taps && first + k < n; ++k) sum += w[k] = std::max(0., 1 - std::abs(first + k + 0.5 - centre) / reach);
    t.first.push_back(first);
    for (const double v : w) t.weights.push_back(static_cast<float>(sum > 0 ? v / sum : 0));  // none behind the end
  }
  t.first.resize(m + 7), t.weights.resize(t.first.size() * t.taps);  // eight are computed at a time
  return t;
}

Network::Network(Pool& pool, const Kernels& kernels, Weights& weights, const Frames& frames, Picture size, int off)
    : pool_(pool), kernels_(kernels), weights_(weights), model_(weights.model), frames_(frames), h_(size.h), w_(size.w), off_(off) {
  constexpr size_t kMost = sizeof(Flows::level) / sizeof(Level);
  if (model_.blocks.size() > kMost) throw Failure(RIFE_BAD_MODEL, "the engine for the processor computes networks of up to 8 blocks");
  for (size_t k = 0; k < model_.blocks.size(); ++k) {
    const Block& b = model_.blocks[k];
    if ((b.scale != 1 && b.scale % 2) || (b.image_stem && (!k || b.scale != 1)))
      throw Failure(RIFE_BAD_MODEL, "block " + std::to_string(k) + " has a scale or an image stem that the engine for the processor does not know");
    if (b.output_grid() == 1 && k + 1 < model_.blocks.size())
      throw Failure(RIFE_BAD_MODEL, "block " + std::to_string(k) + " returns maps at full resolution and is not the last one");
    scales_.push_back(b.scale), grids_.push_back(b.output_grid());
    levels_.emplace_back(h_ / b.output_grid(), w_ / b.output_grid(), kLevel);
  }
  const int stride = model_.feature_stride;
  for (Slot& s : slots_) {
    s.picture = Values(h_, w_, model_.rgb ? 4 : 1, 1), s.sampled = model_.rgb ? Pixels() : Pixels(h_, w_), s.features = Values(h_ / stride, w_ / stride, 4, 1);
    for (const int n : scales_)
      if (model_.area_inputs && n > 1) s.means.push_back({Values(h_ / n, w_ / n, 1), Values(h_ / n, w_ / n, 4)});
  }
  const rife_video& v = frames_.video;
  constexpr int kVector = 8;
  to_net_[0] = ratio(w_, v.width), to_net_[1] = ratio(h_, v.height), from_net_[0] = ratio(v.width, w_), from_net_[1] = ratio(v.height, h_);
  double x = static_cast<double>(v.width) / w_, y = static_cast<double>(v.height) / h_;
  if (model_.rgb) {  // the frame keeps its shape, and black lies behind it: Network::to_net of ../vulkan/network.cpp
    x = y = std::max({x, y, 1.});
    std::fill_n(from_net_, 2, static_cast<float>(x)), std::fill_n(to_net_, 2, static_cast<float>(1 / x));
  }
  across_ = triangle(v.width, w_, x, model_.reduction_width, kVector), down_ = triangle(v.height, h_, y, model_.reduction_width, 1);
}

const Values& Network::map(const std::string& name, int h, int w, int c, int margin) {
  const auto it = maps_.find(name);
  return it != maps_.end() ? it->second : maps_.emplace(name, Values(h, w, c, margin)).first->second;
}

void Network::layer(const Task& t) {
  const Layered& l = *t.layer;
  const Map &in = *t.in, &out = *t.out;
  constexpr int kFilter = 16 << 10, kMap = 12 << 10, kCycles = 60000;  // see below
  // Taps side by side are one with more inputs, if they are so in memory too
  const int side = l.taps == 9 ? 3 : l.taps == 4 ? 2 : 1;
  const bool joined = t.dilation == 1 && in.c == l.inputs && side * l.inputs * kPanel * static_cast<int>(sizeof(float)) <= kFilter;
  const int inputs = joined ? side * l.inputs : l.inputs, count = joined ? l.taps / side : l.taps;
  std::vector<ptrdiff_t> taps;
  for (int i = 0; i < l.taps; i += l.taps / count) {
    const int y = l.taps == 4 ? (t.parity >> 1) - 1 + (i >> 1) : l.taps == 9 ? (i / 3 - 1) * t.dilation : 0;
    const int x = l.taps == 4 ? (t.parity & 1) - 1 + (i & 1) : l.taps == 9 ? (i % 3 - 1) * t.dilation : 0;
    taps.push_back(y * in.pitch + static_cast<ptrdiff_t>(x) * in.c + t.from);
  }
  // Without a parity the panels lie one behind the other in a place. With it they are the places of 2 x 2, or two of them each, of which 2 x 2 belong to a
  // place of the map
  const bool transposed = t.parity >= 0;
  const int h = transposed ? in.h : out.h, w = transposed ? in.w : out.w, panels = static_cast<int>(l.panels.size());
  const bool pairs = transposed && panels == 2;
  std::vector<ptrdiff_t> to(panels);
  for (int p = 0, at = 0; p < panels; ++p) {
    const int place = pairs ? 2 * p : p;
    to[p] = transposed ? ((t.parity >> 1) * 2 + (place >> 1)) * out.pitch + static_cast<ptrdiff_t>((t.parity & 1) * 2 + (place & 1)) * out.c : at;
    at += l.panels[p].outputs;
  }
  const int apart = transposed ? 4 : 1;

  // What the loops read again and again stays in the first cache of a core, which has 32 KB or more: a part of the filter, for all rows of a piece of work, and
  // the places that the next row reads once more. Bytes for both, and cycles of a thread between two looks for more work, which are 20 us
  const int some = std::clamp(kFilter / (inputs * kPanel * static_cast<int>(sizeof(float))), 1, count);  // taps at a time
  const int place = 3 * t.stride * in.c * static_cast<int>(sizeof(float));
  const int across = some == count && place * w > 2 * kMap ? std::max(kMap / place / kPlaces, 4) * kPlaces : w;
  const int rows = std::clamp(kCycles / std::max(1, w * l.taps * l.inputs), 1, h), groups = parts(h, rows);
  static constexpr float kNone[kPanel] = {};
  pool_.each(groups * panels, [&](int i) {
    const int p = i / groups, first = i % groups * rows, last = std::min(first + rows, h);
    const Layered::Panel& panel = l.panels[p];
    Conv c = {};
    c.x_step = static_cast<ptrdiff_t>(t.stride) * in.c, c.inputs = inputs, c.outputs = panel.outputs, c.second = pairs ? out.c : kPanel / 2;
    c.out_step = static_cast<ptrdiff_t>(apart) * out.c;
    for (int x = 0; x < w; x += across)
      for (int tap = 0; tap < count; tap += some)
        for (int y = first; y < last; ++y) {
          c.n = std::min(across, w - x), c.taps = taps.data() + tap, c.tap_count = std::min(some, count - tap);
          c.x = in.at + y * t.stride * in.pitch + x * c.x_step, c.filter = panel.filter.data() + static_cast<ptrdiff_t>(tap) * inputs * panel.outputs;
          c.out = out.at + y * apart * out.pitch + to[p] + x * c.out_step, c.bias = tap ? kNone : panel.bias.data();
          if (tap)  // to the sum of the taps before
            c.add = c.out, c.add_step = c.out_step;
          else if (t.add)
            c.add = t.add->at + y * t.add->pitch + to[p] + static_cast<ptrdiff_t>(x) * t.add->c, c.add_step = t.add->c;
          else
            c.add = nullptr;
          c.leaky = t.leaky && tap + some >= count;
          kernels_.conv(c);
        }
  });
}

void Network::in_squares(const Task& t) {
  const Layered& l = *t.layer;
  const Map &in = *t.in, &out = *t.out;
  const int across = parts(out.w, kSquare), down = parts(out.h, kSquare), panels = static_cast<int>(l.panels.size()), outputs = panels * kPanel;
  // A small map in one piece, every step of it by all threads, so that the filters come from memory once; of a large one every thread takes pieces of its own,
  // whose sums stay in its second cache
  const bool whole = across * down <= kSmall;
  const int rows = whole ? down : 1, columns = whole ? across : kPieces;
  const auto piece = [&](int row, int column, float* sums, const auto& each) {
    const int h = std::min(rows, down - row), w = std::min(columns, across - column), n = h * w;
    // A line of the cache more than they need from sum to sum: at a power of two all of them would share a few places of the cache
    const ptrdiff_t in_step = static_cast<ptrdiff_t>(n) * l.inputs + kPanel, out_step = static_cast<ptrdiff_t>(n) * outputs + kPanel;
    float* const made = sums + kSums * in_step;
    const auto squares = [&](int y) {
      Squares s = {};
      const ptrdiff_t first = static_cast<ptrdiff_t>(column) * kSquare;
      s.n = w, s.h = std::min(kSquare, out.h - (row + y) * kSquare), s.w = out.w - column * kSquare, s.leaky = t.leaky;
      s.x = in.at + static_cast<ptrdiff_t>(row + y) * kSquare * in.pitch + first * in.c, s.x_pitch = in.pitch;
      s.out = out.at + static_cast<ptrdiff_t>(row + y) * kSquare * out.pitch + first * out.c, s.out_pitch = out.pitch, s.bias = l.bias.data();
      if (t.add) s.add = t.add->at + static_cast<ptrdiff_t>(row + y) * kSquare * t.add->pitch + first * t.add->c, s.add_pitch = t.add->pitch;
      return s;
    };
    each(h, [&](int y) {
      Squares s = squares(y);
      s.channels = l.inputs, s.sums = sums + static_cast<ptrdiff_t>(y) * w * l.inputs, s.sum_step = in_step;
      kernels_.to_sums(s);
    });
    each(kSums, [&](int k) {
      for (int p = 0; p < panels; ++p)
        kernels_.multiply(sums + k * in_step, l.inputs, l.panels[p].filter.data() + static_cast<ptrdiff_t>(k) * l.inputs * kPanel,
                          made + k * out_step + static_cast<ptrdiff_t>(p) * kPanel, outputs, n);
    });
    each(h, [&](int y) {
      Squares s = squares(y);
      s.channels = outputs, s.sums = made + static_cast<ptrdiff_t>(y) * w * outputs, s.sum_step = out_step;
      kernels_.from_sums(s);
    });
  };
  const size_t needed = static_cast<size_t>(kSums) * (static_cast<size_t>(rows) * columns * (l.inputs + outputs) + 2 * kPanel);
  if (whole) {
    if (sums_size_ < needed) sums_ = Memory<float>(needed), sums_size_ = needed;
    piece(0, 0, sums_.data(), [&](int n, const auto& f) { pool_.each(n, f); });
  } else {
    const int columns_of_pieces = parts(across, columns);
    pool_.each(down * columns_of_pieces, [&](int i) {
      thread_local std::vector<float> mine;
      if (mine.size() < needed) mine.resize(needed);
      piece(i / columns_of_pieces, i % columns_of_pieces * columns, mine.data(), [](int n, const auto& f) {
        for (int k = 0; k < n; ++k) f(k);
      });
    });
  }
}

// The colours of the frame in the network's picture
void Network::see_colours(const Slot& s, const Frames::Slot& f) {
  const rife_video& v = frames_.video;
  const auto covered = [](int n, float step, int m) { return std::clamp(static_cast<int>(std::ceil(static_cast<float>(n) / step - 0.5f)), 0, m); };
  const int w = covered(v.width, from_net_[0], w_), h = covered(v.height, from_net_[1], h_);  // the rest stays black
  pool_.ranges(h, 16, [&](int first, int last) {
    std::vector<float> line(v.width + 2 * across_.taps + 16), made(w_ + 8);
    std::vector<int16_t> unused(w_ + 8);
    std::vector<const int16_t*> rows(down_.taps);
    for (int y = first; y < last; ++y)
      for (int c = 0; c < 3; ++c) {
        const Pixels& from = f.colour[c];
        for (int k = 0; k < down_.taps; ++k) rows[k] = from.at + std::min(down_.first[y] + k, from.h - 1) * from.pitch;
        kernels_.reduce(rows.data(), &down_.weights[static_cast<size_t>(y) * down_.taps], down_.taps, line.data(), from.w, across_.first.data(),
                        across_.weights.data(), across_.taps, 1, 0, made.data(), unused.data(), w);
        float* const to = s.picture.at + y * s.picture.pitch + c;
        for (int x = 0; x < w; ++x) to[4 * static_cast<ptrdiff_t>(x)] = made[x];
      }
  });
}

void Network::encode(int slot, bool full_range) {
  const Slot& s = slots_[slot];
  const Frames::Slot& f = frames_.slot[slot];
  // limited range: black is 16 and white 235 of 255
  const int bits = frames_.video.bits;
  const bool limited = !full_range && !frames_.video.rgb;
  const float gain = limited ? frames_.codes / static_cast<float>(219 << (bits - 8)) : 1, offset = limited ? -16.f / 219 : 0;
  if (model_.rgb) see_colours(s, f);
  pool_.ranges(model_.rgb ? 0 : h_, 16, [&](int first, int last) {
    const Pixels& from = f.luma[0];
    std::vector<float> line(from.w + 2 * across_.taps + 16);
    std::vector<const int16_t*> rows(down_.taps);
    for (int y = first; y < last; ++y) {
      for (int k = 0; k < down_.taps; ++k) rows[k] = from.at + std::min(down_.first[y] + k, from.h - 1) * from.pitch;
      kernels_.reduce(rows.data(), &down_.weights[static_cast<size_t>(y) * down_.taps], down_.taps, line.data(), from.w, across_.first.data(),
                      across_.weights.data(), across_.taps, gain, offset, s.picture.at + y * s.picture.pitch, s.sampled.at + y * s.sampled.pitch, w_);
      s.sampled.repeat_sides(y);
    }
  });
  if (!model_.rgb) s.sampled.repeat_ends();

  constexpr int kEncoder = 16;
  const Values &a = map("encoder a", h_ / 2, w_ / 2, kEncoder, kSquare), &b = map("encoder b", h_ / 2, w_ / 2, kEncoder, kSquare);
  layer({&weights_.get("encoder.0", ""), &s.picture, &a, 2});
  in_squares({&weights_.get("encoder.1", "squares"), &a, &b});
  in_squares({&weights_.get("encoder.2", "squares"), &b, &a});
  if (model_.feature_stride == 2) {
    Task last = {&weights_.get("encoder.3", ""), &a, &s.features};
    last.leaky = false;
    layer(last);
  } else {
    Task last = {&weights_.get("encoder.3", "3x3"), &a, &b};  // 2 x 2 places with 4 features each
    last.leaky = false;
    layer(last);
    pool_.ranges(h_, 32, [&](int first, int end) {
      for (int y = first; y < end; ++y) {
        const float* from = b.at + y / 2 * b.pitch + y % 2 * 8;
        float* to = s.features.at + y * s.features.pitch;
        for (int x = 0; x < w_ / 2; ++x, from += kEncoder, to += 8) std::memcpy(to, from, 8 * sizeof(float));
      }
    });
  }
  if (!model_.area_inputs) return;
  const auto mean = [&](const Map& from, const Map& to) {
    const int n = from.h / to.h, c = from.c;
    const float share = 1.f / static_cast<float>(n * n);
    pool_.ranges(to.h, 4, [&](int first, int last) {
      for (int y = first; y < last; ++y)
        for (int x = 0; x < to.w; ++x)
          for (int k = 0; k < c; ++k) {
            float sum = 0;
            for (int i = 0; i < n * n; ++i) sum += from.at[(y * n + i / n) * from.pitch + static_cast<ptrdiff_t>(x * n + i % n) * c + k];
            to.at[y * to.pitch + static_cast<ptrdiff_t>(x) * c + k] = sum * share;
          }
    });
  };
  for (const Slot::Means& m : s.means) mean(s.picture, m.picture), mean(s.features, m.features);
}

// The maps whose sum is the flow after block `last`, in pixels of the picture. With area_inputs the last block above full resolution has the sum of those
// before
Flows Network::flows(int last) const {
  Flows f = {};
  for (int k = 0; k <= last; ++k)
    if (!model_.area_inputs || k == last || scales_[k + 1] == 1)
      f.level[f.count++] = {levels_[k], static_cast<float>(grids_[k]), static_cast<float>(scales_[k])};
  return f;
}

void Network::block(int k, int a, int b, float time, bool flow_only) {
  const Block& block = model_.blocks[k];
  const std::string at = "block." + std::to_string(k) + ".";
  const int s = block.scale, h = h_ / s, w = w_ / s;
  const bool means = model_.area_inputs && s > 1;
  const Slot* const pair[2] = {&slots_[a], &slots_[b]};
  Read r = {};
  r.rgb = model_.rgb, r.time = time, r.step = static_cast<float>(means ? 1 : s), r.shift = r.step / 2, r.four = !means && s > 1;
  r.feature_scale = means ? 1 : 1 / static_cast<float>(model_.feature_stride), r.flow_scale = means ? 1 : 1 / static_cast<float>(s);
  for (int i = 0; i < 2; ++i)
    r.luma[i] = means ? pair[i]->means[k].picture : pair[i]->picture, r.features[i] = means ? pair[i]->means[k].features : pair[i]->features;
  if (k) r.flows = flows(k - 1);
  if (means && k) {  // in places of this block
    r.flows.count = 1;
    r.flows.level[0] = {levels_[k - 1], ratio(grids_[k - 1], s), ratio(scales_[k - 1], s)};
  }
  const int inputs = (k ? 24 : 12) + (model_.rgb ? 4 : 0),
            margin = block.dilations.empty() ? 1 : *std::max_element(block.dilations.begin(), block.dilations.end());
  const auto wide = [](int c) { return parts(c, kPanel / 2) * (kPanel / 2); };
  const Values &mid = map(at + "mid", h / 2, w / 2, wide(block.entry), 1), *const x[2] = {
                                                                               &map(at + "x", h / 4, w / 4, wide(block.width), std::max(margin, kSquare)),
                                                                               &map(at + "y", h / 4, w / 4, wide(block.width), std::max(margin, kSquare))};
  const auto read = [&](const Values& to) {
    pool_.ranges(to.h, parts(500, to.w), [&](int first, int last) {
      for (int y = first; y < last; ++y) kernels_.read(r, to.at + y * to.pitch, y, to.w);
    });
  };
  if (block.image_stem) {
    // Every pixel of the pictures, moved by the flow of a field, and the rest at every second one
    if (!net_field_.at) {
      net_field_ = lattice(k - 1, 1, 1);
      const Field& f = net_field_;
      const auto middle = [](int i) { return static_cast<float>(i) + 0.5f; };
      net_x_ = Places(Positions(w_, middle), f.w, f.step[0], f.first), net_y_ = Places(Positions(h_, middle), f.h, f.step[1], f.first);
    }
    const Motion motion = {net_field_, net_x_, net_y_, {}, {}, {}, {}, {}, {}, {}};
    constexpr float kSame[] = {1, 1};
    pool_.ranges(motion.field.h, 4, [&](int first, int last) {
      for (int y = first; y < last; ++y) kernels_.field(r.flows, motion.field, kSame, y);
    });
    const Values& images = map(at + "images", h_, w_, 2, 1);
    const Plane planes[2] = {pair[0]->sampled, pair[1]->sampled};
    pool_.ranges(h_, 8, [&](int first, int last) {
      std::vector<float> line(2 * static_cast<size_t>(w_) + kPanel);
      for (int y = first; y < last; ++y) {
        kernels_.warp(planes, motion, y, line.data(), w_);
        std::memcpy(images.at + y * images.pitch, line.data(), 2 * static_cast<size_t>(w_) * sizeof(float));
      }
    });
    r.step = 2;  // the middle of pixel 0 of 0 and 1
    const Values& others = map(at + "others", h / 2, w / 2, inputs, 0);
    read(others);
    Task maps = {&weights_.get(at + "maps", ""), &others, &mid};
    maps.leaky = false, maps.from = 2;
    layer(maps);
    Task stem = {&weights_.get(at + "entry.0", ""), &images, &mid, 2};
    stem.add = &mid;
    layer(stem);
  } else {
    const Values& all = map(at + "inputs", h, w, inputs, 1);
    read(all);
    layer({&weights_.get(at + "entry.0", ""), &all, &mid, 2});
  }
  layer({&weights_.get(at + "entry.1", ""), &mid, x[0], 2});
  const int n = static_cast<int>(block.dilations.size());
  for (int j = 0; j < n; ++j) {
    const bool squares = block.dilations[j] == 1 && x[0]->c % kPanel == 0 && x[0]->w * x[0]->h >= kWorthSquares;
    Task t = {&weights_.get(at + "res." + std::to_string(j), squares ? "squares" : ""), x[j & 1], x[~j & 1]};
    t.dilation = block.dilations[j], t.add = x[j & 1];
    squares ? in_squares(t) : layer(t);
  }
  const Map& level = levels_[k];
  Task last = {nullptr, x[n & 1], &level};
  last.leaky = false;
  if (block.output_stride == 4) {
    last.layer = &weights_.get(at + "last", "cell");
    layer(last);
  } else {
    for (last.parity = 0; last.parity < 4; ++last.parity) {
      last.layer = &weights_.get(at + "last", (flow_only ? "flow " : "") + std::to_string(last.parity));
      layer(last);
    }
  }
  if (!means || !k) return;
  // What it returns includes the flow that it has read
  const Values& from = maps_.at(at + "inputs");
  for (int y = 0; y < h; ++y)
    for (int x0 = 0; x0 < w; ++x0)
      for (int i = 0; i < 4; ++i)
        level.at[y * level.pitch + static_cast<ptrdiff_t>(x0) * kLevel + i] += from.at[y * from.pitch + static_cast<ptrdiff_t>(x0) * inputs + 20 + i];
}

// Whether the frame has so many more lines than the network's picture that the correction starts at 1 / 4 of the frame (../vulkan/network.cpp)
bool Network::coarse() const { return frames_.video.height * 5 >= h_ * 9; }

// Where the sum of the maps of the blocks up to `last` is linear in between, without a map at full resolution, for a picture with x and y pixels per pixel of
// the network's. A map has its places in the middle of its squares, and all those middles are multiples of half the finest square
Lattice Network::lattice(int last, float x, float y) const {
  int grid = grids_[0];
  for (int k = 1; k <= last; ++k)
    if (grids_[k] > 1) grid = std::min(grid, grids_[k]);
  const int half = grid / 2;
  return Lattice(h_ / half + 1, w_ / half + 1, kFieldValues, static_cast<float>(half) * x, static_cast<float>(half) * y, 0);
}

double Network::flow_at(int a, int b, float run, int last) {
  const NoTiny none;
  last_ = last, run_ = run;
  for (int k = 0; k <= last; ++k) block(k, a, b, run, k == last);
  const Flows all = flows(last);
  const int w = frames_.video.width, h = frames_.video.height;

  constexpr int kAcross = 64, kDown = 36;
  const Lattice places(kDown, kAcross, kFieldValues, 1, 1, 0.5f);
  const float apart[2] = {ratio(w, kAcross), ratio(h, kDown)}, places_to_net[2] = {apart[0] * to_net_[0], apart[1] * to_net_[1]};
  double motion = 0;
  for (int y = 0; y < kDown; ++y) {
    kernels_.field(all, places, places_to_net, y);
    for (int x = 0; x < kAcross; ++x) {
      const auto f = [&](int k) { return places.at[y * places.pitch + k * places.apart + x]; };
      motion += std::hypot((f(2) - f(0)) * apart[0], (f(3) - f(1)) * apart[1]) / (kAcross * kDown);
    }
  }

  if (last != field_for_) {
    field_for_ = last, field_ = lattice(last, from_net_[0], from_net_[1]), fine_ = Lattice();
    if (grids_[last] == 1) fine_ = Lattice(h_, w_, kFieldValues, from_net_[0], from_net_[1], 0.5f);
    for (Step& s : steps_) s = Step();
  }
  const auto fill = [&](const Flows& maps, const Lattice& to) {
    pool_.ranges(to.h, 4, [&](int first, int end) {
      for (int y = first; y < end; ++y) kernels_.field(maps, to, to_net_, y);
    });
  };
  if (fine_.at) {
    Flows others = all, own = {};
    own.level[own.count++] = all.level[--others.count];
    fill(others, field_), fill(own, fine_);
  } else {
    fill(all, field_);
  }
  // The correction finds how far the frames are apart where the output samples them, and shares that out by the time. In the middle this always helps; at other
  // times only what it adds to the flow of a much smaller picture outweighs the error of the sharing
  corrected_ = !(off_ & RIFE_CORRECTION) && (run == kMiddle || coarse());
  if (corrected_) correct(a, b);
  return motion;
}

void Network::correct(int a, int b) {
  const int w = frames_.video.width, h = frames_.video.height;
  const float share[2] = {2 * run_, 2 * run_ - 2};
  std::vector<char> worth;  // for areas of 15 x 7 windows of the step at 1 / 1
  constexpr int kGroupW = 15, kGroupH = 7;
  int groups = 0;
  for (int l = coarse() ? 2 : 1; l >= 0; --l) {
    Step& step = steps_[l];
    const int s = 1 << l, pw = parts(w, s), ph = parts(h, s), rows = parts(ph, 4), columns = parts(pw, 4);
    const Step* const before = l == 0 ? &steps_[1] : nullptr;  // that of 1 / 4 is part of the field by now
    if (!step.u.at) {
      const auto cell = static_cast<float>(4 * s);
      step.u = Lattice(rows, columns, 2, cell, cell, 0.5f), step.left.resize(static_cast<size_t>(rows) * columns);
      const auto own = [&](int i) { return (static_cast<float>(i) + 0.5f) * static_cast<float>(s); };
      // At full resolution 2 x 2 pixels share the flow of the place where they meet
      const auto met = [&](int n) {
        return [&own, n](int i) {
          const int first = (i + 1) / 2 * 2 - 1;
          return (own(std::max(first, 0)) + own(std::min(first + 1, n - 1))) / 2;
        };
      };
      step.own_x = Positions(pw, own), step.own_y = Positions(ph, own);
      step.x = l ? step.own_x : Positions(pw, met(pw)), step.y = l ? step.own_y : Positions(ph, met(ph));
      const auto places = [](const Field& f, const Positions& x, const Positions& y) {
        return std::pair(Places(x, f.w, f.step[0], f.first), Places(y, f.h, f.step[1], f.first));
      };
      std::tie(step.field_x, step.field_y) = places(field_, step.x, step.y);
      if (fine_.at) std::tie(step.fine_x, step.fine_y) = places(fine_, step.x, step.y);
      if (before) std::tie(step.u_x, step.u_y) = places(before->u, step.x, step.y);
    }
    Motion motion = {field_, step.field_x, step.field_y, fine_, step.fine_x, step.fine_y, {}, {}, {}, {share[0], share[1]}};
    if (before) motion.u = before->u, motion.ux = step.u_x, motion.uy = step.u_y;
    const Fit f = {{frames_.slot[a].luma[l], frames_.slot[b].luma[l]},
                   motion,
                   step.x.data(),
                   step.y.data(),
                   step.own_x.data(),
                   step.own_y.data(),
                   {static_cast<float>(w), static_cast<float>(h)},
                   static_cast<float>(s),
                   run_,
                   kDamping,
                   kFarthest[l] / static_cast<float>(s),
                   step.u,
                   l == 1 ? step.left.data() : nullptr};
    const int gw = l ? kFitW : kGroupW, gh = l ? kFitH : kGroupH, across = parts(columns, gw);
    pool_.each(across * parts(rows, gh), [&](int i) {
      const int x = i % across * gw, y = i / across * gh, x1 = std::min(x + gw, columns), y1 = std::min(y + gh, rows);
      if (l || worth[static_cast<size_t>(i / across) * groups + i % across]) {
        kernels_.fit(f, x, x1, y, y1);
      } else {
        for (int j = y; j < y1; ++j)
          for (int c = 0; c < 2; ++c) std::fill_n(step.u.at + j * step.u.pitch + c * step.u.apart + x, x1 - x, 0.f);
      }
    });
    if (l == 1) {
      // 15 x 7 windows of this step cover 2 x 2 areas of the next one; those in the middle count for both sides
      const float enough = off_ & RIFE_LOCAL_CORRECTION ? -1 : kEnough * (frames_.video.rgb ? 1 : 219.f / 255);
      groups = parts(columns, kGroupW) * 2;
      for (int i = 0; i < parts(rows, kGroupH) * 2; ++i)
        for (int j = 0; j < groups; ++j) {
          const int y = i / 2 * kGroupH + i % 2 * 3, x = j / 2 * kGroupW + j % 2 * 7;
          float sum = 0;
          int count = 0;
          for (int m = y; m < std::min({y + 4, i / 2 * kGroupH + kGroupH, rows}); ++m)
            for (int n = x; n < std::min({x + 8, j / 2 * kGroupW + kGroupW, columns}); ++n) sum += step.left[static_cast<size_t>(m) * columns + n], ++count;
          worth.push_back(count && sum / static_cast<float>(count) > enough);
        }
    }
    if (l == 2)
      pool_.ranges(field_.h, 8, [&](int first, int end) {
        for (int y = first; y < end; ++y) kernels_.add(field_, step.u, share, y);
      });
  }
  // The sum of the last two. A place of the last one lies a quarter of the way from a place of the other one to the next
  const Field &u = steps_[0].u, &v = steps_[1].u;
  pool_.ranges(u.h, 8, [&](int first, int end) {
    for (int y = first; y < end; ++y)
      for (int c = 0; c < 2; ++c) {
        const auto row = [&](int j) { return v.at + std::clamp(j, 0, v.h - 1) * v.pitch + c * v.apart; };
        const float *const near = row(y / 2), *const far = row(y / 2 + y % 2 * 2 - 1);
        float* const o = u.at + y * u.pitch + c * u.apart;
        for (int x = 0; x < u.w; ++x) {
          const int i = std::min(x / 2, v.w - 1), k = std::clamp(x / 2 + x % 2 * 2 - 1, 0, v.w - 1);
          o[x] += (9 * near[i] + 3 * (near[k] + far[i]) + far[k]) / 16;
        }
      }
  });
}

Shown Network::shown(float t) const {
  return {field_, fine_, corrected_ ? static_cast<const Field&>(steps_[0].u) : Field{}, run_, t, !(off_ & RIFE_SPARSE_MOTION)};
}

std::vector<float> Network::stages(int slot) const {
  std::vector<float> values;
  const auto add = [&](const Map& m, int channels, const std::function<float(int, int, int)>& less) {
    for (int i = 0; i < Check::kPlaces; ++i) {
      const auto [y, x] = Check::place(i, m.h, m.w);
      for (int c = 0; c < channels; ++c) values.push_back(m.at[y * m.pitch + static_cast<ptrdiff_t>(x) * m.c + c] - (less ? less(y, x, c) : 0));
    }
  };
  add(slots_[slot].picture, model_.rgb ? 4 : 1, {}), add(slots_[slot].features, 4, {});
  for (int k = 0; k <= last_; ++k) {
    const auto it = maps_.find("block." + std::to_string(k) + ".inputs");
    std::function<float(int, int, int)> read;  // the flow that it includes
    if (model_.area_inputs && k && scales_[k] > 1)
      read = [&](int y, int x, int c) { return c < 4 ? it->second.at[y * it->second.pitch + static_cast<ptrdiff_t>(x) * it->second.c + 20 + c] : 0; };
    add(levels_[k], 5, read);
  }
  const Field& u = steps_[0].u;  // all that was found
  for (int i = 0; i < Check::kPlaces; ++i) {
    const auto [y, x] = corrected_ ? Check::place(i, u.h, u.w) : std::pair(0, 0);
    for (int c = 0; c < 2; ++c) values.push_back(corrected_ ? u.at[y * u.pitch + c * u.apart + x] : 0);
  }
  return values;
}

}  // namespace cpu
