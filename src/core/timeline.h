// Which source frames an output frame lies between.
#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <mutex>
#include <numeric>
#include <optional>
#include <vector>

#include "shown.h"

struct Position {
  int64_t frame;  // the last source frame that is not later
  double t;       // from there to the next one, 0 to 1
};

// The source frame itself where that is shown instead of a new one. seconds: between the two source frames
inline Position settled(const Position& p, double seconds) {
  const Shown shown = shown_at(0, seconds, p.t * seconds);
  return shown == Shown::kNew ? p : Position{p.frame + (shown == Shown::kSecond), 0};
}

// Source frames per output frame, as an exact fraction
struct Step {
  int64_t num, den;
  Step(int64_t n, int64_t d) : num(n / std::gcd(n, d)), den(d / std::gcd(n, d)) {}
  Position at(int64_t n) const { return {n * num / den, static_cast<double>(n * num % den) / static_cast<double>(den)}; }
  // The same, but every source frame is shown once, by the output frame nearest to its time, and new frames divide the gaps evenly
  Position at_keeping(int64_t n) const {
    const auto shown = [&](int64_t k) { return (2 * k * den + num) / (2 * num); };
    int64_t k = n * num / den + 1;
    while (shown(k) > n) --k;
    return {k, static_cast<double>(n - shown(k)) / static_cast<double>(shown(k + 1) - shown(k))};
  }
  int64_t frames(int64_t source) const { return (source * den + num - 1) / num; }  // output frames within `source` source frames
};

// How many new frames lie between the source frames around output frame n, as far as it matters: 0 if n is none, 1 if it is the only one, 2 for more.
// at(n): its Position, or nothing beyond the source frames that are known
template <class At>
int new_frames_beside(int64_t n, const At& at) {
  const auto new_after = [&](int64_t m) -> int64_t {
    const std::optional<Position> p = m < 0 ? std::nullopt : std::optional<Position>(at(m));
    return p && p->t > 0 ? p->frame : -1;
  };
  const int64_t here = new_after(n);
  return here < 0 ? 0 : new_after(n - 1) == here || new_after(n + 1) == here ? 2 : 1;
}

// How long a frame is shown, in seconds
struct Duration {
  int64_t num, den;
  double seconds() const { return static_cast<double>(num) / static_cast<double>(den); }
};

constexpr int64_t kSecond = 900000000;  // ticks of the clock for sums: every duration of `unrounded` is a whole number of them

// Sums and products of durations are exact as long as their reduced fraction has 64 bits, else whole ticks. DirectShow counts in 1e-7 s, and a factor that
// leads to 60 frames per second is one like 1001/400: the product of two denominators has no room, the smallest common one has
inline bool has_room(int64_t a, int64_t b) { return !a || b <= std::numeric_limits<int64_t>::max() / a; }
inline Duration in_ticks(double seconds) { return {std::llround(seconds * kSecond), kSecond}; }

inline Duration times(const Duration& d, int64_t mul, int64_t div) {
  const int64_t g = std::gcd(d.num, d.den), a = std::gcd(d.num / g, div), b = std::gcd(mul, d.den / g);
  if (!has_room(d.num / g / a, mul / b) || !has_room(d.den / g / b, div / a)) return in_ticks(d.seconds() * Duration{mul, div}.seconds());
  return {d.num / g / a * (mul / b), d.den / g / b * (div / a)};
}

inline Duration plus(const Duration& a, const Duration& b) {
  const int64_t common = std::gcd(a.den, b.den), to_a = b.den / common, to_b = a.den / common;
  if (!has_room(a.den, to_a) || !has_room(a.num, to_a) || !has_room(b.num, to_b) || a.num * to_a > std::numeric_limits<int64_t>::max() - b.num * to_b)
    return in_ticks(a.seconds() + b.seconds());
  return times({a.num * to_a + b.num * to_b, a.den * to_a}, 1, 1);
}

// mpv rounds the duration of every frame to a microsecond: 41708 for the 41708.33 of film. Added up over two hours that is 58 ms, and the picture would run
// away from the sound by as much. Durations of the usual frame rates, and multiples of the clock of MPEG, 1/90000 s, are taken for what they were
inline Duration unrounded(const Duration& d) {
  constexpr int64_t kMicro = 1000000;
  if (d.den != kMicro || d.num <= 0) return d;
  const auto fits = [&](int64_t num, int64_t den) { return (2 * num * kMicro + den) / (2 * den) == d.num; };
  for (const int64_t fps : {24, 25, 30, 48, 50, 60, 72, 75, 90, 96, 100, 120, 144, 240, 12, 15}) {
    if (fits(1, fps)) return {1, fps};
    if (fits(1001, 1000 * fps)) return {1001, 1000 * fps};
  }
  constexpr int64_t kMpeg = 90000;
  const int64_t ticks = (2 * d.num * kMpeg + kMicro) / (2 * kMicro);
  return fits(ticks, kMpeg) ? Duration{ticks, kMpeg} : d;
}

// Start times of the source frames of a clip whose rate is not constant, from the durations read so far. In whole ticks: sums of floating point numbers would
// drift
class Starts {
 public:
  void add(int64_t frame, const Duration& d) {
    const std::lock_guard<std::mutex> lock(mutex_);
    if (frame == static_cast<int64_t>(start_.size()) - 1) start_.push_back(start_.back() + ticks(d.num, d.den));
  }
  int64_t next() const {  // the frame whose duration is needed next
    const std::lock_guard<std::mutex> lock(mutex_);
    return static_cast<int64_t>(start_.size()) - 1;
  }
  Duration before(int64_t frame) const {  // how long the frame before it lasts, 0 without one
    const std::lock_guard<std::mutex> lock(mutex_);
    return {frame > 0 ? start_[frame] - start_[frame - 1] : 0, kSecond};
  }
  // Output frame n of those that are shown for `step` each; nothing while durations are missing
  std::optional<Position> at(int64_t n, const Duration& step) const {
    const std::lock_guard<std::mutex> lock(mutex_);
    const int64_t now = ticks(n * step.num, step.den);
    const std::optional<int64_t> k = last_not_after(now);
    if (!k) return std::nullopt;
    const int64_t from = start_[*k], to = start_[*k + 1];
    return settled({*k, static_cast<double>(now - from) / static_cast<double>(to - from)}, Duration{to - from, kSecond}.seconds());
  }
  std::optional<Position> at_keeping(int64_t n, const Duration& step) const {  // as Step::at_keeping
    const std::lock_guard<std::mutex> lock(mutex_);
    // Source frame k is shown by the output frame in whose span it starts: from half a step before its time to half a step after it. Every second frame of film
    // starts exactly between two output frames of 60 per second: always take the later one, also when its time was rounded down
    const auto span = [&](int64_t i) { return ticks((2 * i - 1) * step.num, 2 * step.den) - kRounding; };
    const auto shown = [&](int64_t k) {
      int64_t i = start_[k] / std::max<int64_t>(ticks(step.num, step.den), 1);
      while (span(i + 1) <= start_[k]) ++i;
      while (i > 0 && span(i) > start_[k]) --i;
      return i;
    };
    const std::optional<int64_t> k = last_not_after(span(n + 1) - 1);
    if (!k) return std::nullopt;
    const int64_t first = shown(*k);
    return first == n ? Position{*k, 0} : Position{*k, static_cast<double>(n - first) / static_cast<double>(shown(*k + 1) - first)};
  }

 private:
  static constexpr int64_t kRounding = kSecond * 6 / 10000;  // files round their times to milliseconds, by half of one; and a little more
  static int64_t ticks(int64_t num, int64_t den) {
    const int64_t whole = num / den, rest = num % den;
    if (!has_room(kSecond + 1, den)) return whole * kSecond + in_ticks(Duration{rest, den}.seconds()).num;
    return whole * kSecond + (rest * kSecond + den / 2) / den;
  }

  std::optional<int64_t> last_not_after(int64_t now) const {
    if (now >= start_.back()) return std::nullopt;
    return std::upper_bound(start_.begin(), start_.end(), now) - start_.begin() - 1;
  }
  mutable std::mutex mutex_;
  std::vector<int64_t> start_{0};
};
