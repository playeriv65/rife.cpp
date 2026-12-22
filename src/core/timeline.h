// Which source frames an output frame lies between.
#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <mutex>
#include <numeric>
#include <optional>
#include <vector>

struct Position {
  int64_t frame;  // the last source frame that is not later
  double t;       // from there to the next one, 0 to 1
};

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

// Start times of the source frames of a clip whose rate is not constant, from the durations read so far
class Starts {
 public:
  void add(int64_t frame, double seconds) {
    const std::lock_guard<std::mutex> lock(mutex_);
    if (frame == static_cast<int64_t>(start_.size()) - 1) start_.push_back(start_.back() + seconds);
  }
  int64_t next() const {  // the frame whose duration is needed next
    const std::lock_guard<std::mutex> lock(mutex_);
    return static_cast<int64_t>(start_.size()) - 1;
  }
  double before(int64_t frame) const {  // how long the frame before it lasts, 0 without one
    const std::lock_guard<std::mutex> lock(mutex_);
    return frame > 0 ? start_[frame] - start_[frame - 1] : 0;
  }
  // Output frame n at `rate` frames per second; nothing while durations are missing
  std::optional<Position> at(int64_t n, double rate) const {
    const std::lock_guard<std::mutex> lock(mutex_);
    const double seconds = static_cast<double>(n) / rate;
    const std::optional<int64_t> k = last_not_after(seconds);
    if (!k) return std::nullopt;
    const double from = start_[*k], to = start_[*k + 1];
    return seconds - from < kNear ? Position{*k, 0} : to - seconds < kNear ? Position{*k + 1, 0} : Position{*k, (seconds - from) / (to - from)};
  }
  std::optional<Position> at_keeping(int64_t n, double rate) const {  // as Step::at_keeping
    const std::lock_guard<std::mutex> lock(mutex_);
    // Every second frame of film lies in the middle between two output frames of 60 per second: always take the later one
    const auto shown = [&](int64_t k) { return static_cast<int64_t>(std::floor((start_[k] + kNear) * rate + 0.5)); };
    std::optional<int64_t> k = last_not_after((static_cast<double>(n) + 0.5) / rate - kNear);
    if (!k) return std::nullopt;
    if (shown(*k) > n) --*k;
    if (shown(*k) == n) return Position{*k, 0};
    return Position{*k, static_cast<double>(n - shown(*k)) / static_cast<double>(shown(*k + 1) - shown(*k))};
  }

 private:
  static constexpr double kNear = 1e-3;  // files round their times to milliseconds
  std::optional<int64_t> last_not_after(double seconds) const {
    if (seconds >= start_.back()) return std::nullopt;
    return std::upper_bound(start_.begin(), start_.end(), seconds) - start_.begin() - 1;
  }
  mutable std::mutex mutex_;
  std::vector<double> start_{0};
};
