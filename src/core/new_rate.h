// A file that gets another frame rate, or lasts longer: between which source frames every output frame lies, how many there are, and what is shown.
#pragma once
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <numeric>
#include <optional>
#include <string>

#include "failure.h"
#include "timeline.h"

struct Fraction {
  int64_t num = 0, den = 1;
  double value() const { return static_cast<double>(num) / static_cast<double>(den); }
  std::string text() const { return std::to_string(num) + '/' + std::to_string(den); }
};

inline bool parse(const std::string& s, Fraction& f) {  // 60, 59.94, 24000/1001
  char* end = nullptr;
  const double a = std::strtod(s.c_str(), &end);
  double b = 1;
  if (end == s.c_str()) return false;
  if (*end == '/') {
    const char* const from = end + 1;
    b = std::strtod(from, &end);
    if (end == from) return false;
  }
  if (*end || !(a > 0) || !(b > 0) || a > 1e9 || b > 1e9) return false;
  if (a == std::floor(a) && b == std::floor(b)) {
    f = {std::llround(a), std::llround(b)};
  } else {  // 59.94 means 60000/1001
    const double v = a / b, ntsc = v * 1.001;
    f = std::abs(ntsc - std::round(ntsc)) < 0.002 && std::abs(v - std::round(v)) > 1e-6 ? Fraction{std::llround(ntsc) * 1000, 1001}
                                                                                        : Fraction{std::llround(v * 1000), 1000};
  }
  const int64_t d = std::gcd(f.num, f.den);
  f.num /= d, f.den /= d;
  return f.num > 0;
}

// A rate as `parse` takes it, or 2x of the video's own one
inline Fraction rate_of(const std::string& text, const Fraction& own) {
  Fraction f;
  const bool times = !text.empty() && text.back() == 'x';
  if (!parse(times ? text.substr(0, text.size() - 1) : text, f))
    throw Failure(RIFE_BAD_ARGUMENT, "fps=" + text + " is neither a frame rate nor a multiple like 2x");
  if (times) f = {f.num * own.num, f.den * own.den};
  if (f.value() > 1000) throw Failure(RIFE_BAD_ARGUMENT, "fps=" + text + " is more than 1000 frames per second");
  return f;
}
// Whether a video has other frames with this rate than with its own one. One without a constant rate (NewRate: grid) always gets one
inline bool changes(const Fraction& rate, const Fraction& own, const Fraction& grid) {
  const auto same = [](const Fraction& a, const Fraction& b) { return std::abs(a.value() / b.value() - 1) < 1e-5; };  // 24 and 23.976: 1e-3
  return !same(rate, own) || !same(own, grid);
}

// The caller reads the source frames in order and holds the last two of them; output frames are asked for in order:
//   while (rate.wants(n)) the next source frame ? rate.add(its time) : rate.end();
//   rate.at(n)
class NewRate {
 public:
  // fps: mean of the source; grid: its times are multiples of 1 / grid, unless its frames last arbitrarily long; tick: s to which the file rounds the times.
  // The output has `rate` frames per second and lasts `slowdown` times as long
  NewRate(const Fraction& fps, const Fraction& grid, double tick, const Fraction& rate, double slowdown)
      : fps_(fps.value()), grid_(grid.value()), tick_(tick), rate_(rate.value()), slowdown_(slowdown) {}

  // Output frames of a source that lasts so many seconds, as far as one can tell before it is read
  int64_t expected(double seconds) const { return std::llround(seconds * slowdown_ * rate_); }

  bool wants(int64_t n) const { return !ended_ && (count_ < 2 || last_ <= time(n) + kRounding); }
  // The time of the next source frame, s. Containers round it, Matroska to milliseconds: back to the exact one where the frames follow a rate
  void add(double t) {
    if (!count_) first_ = t;
    const double exact = first_ + std::round((t - first_) * grid_) / grid_;
    before_ = last_, last_ = std::abs(exact - t) <= tick_ ? exact : t;
    ++count_;
  }
  void end() { ended_ = true; }

  // Nothing behind the end. The last frame stays as long as one does in the mean
  std::optional<Position> at(int64_t n) const {
    const double now = time(n);
    if (!count_ || (ended_ && now >= last_ + 1 / fps_ - kRounding)) return std::nullopt;
    if (ended_) return Position{count_ - 1, 0};
    return Position{count_ - 2, (now - before_) / (last_ - before_)};
  }

 private:
  static constexpr double kRounding = 1e-6;
  double time(int64_t n) const { return first_ + static_cast<double>(n) / rate_ / slowdown_; }  // in the source
  double fps_, grid_, tick_, rate_, slowdown_;
  double first_ = 0, before_ = 0, last_ = 0;
  int64_t count_ = 0;
  bool ended_ = false;
};

enum class Shown { kFirst, kNew, kSecond };
constexpr double kNear = 1e-3;  // of the time between two frames: the frame itself is shown
// follows: the second frame is neither another scene nor the same picture again
inline Shown shown_at(double t, bool follows) {
  if (t <= kNear || !follows) return Shown::kFirst;
  return t < 1 - kNear ? Shown::kNew : Shown::kSecond;
}
