// When a speed test begins to count. Under load a GPU raises its clock in steps, for up to a second after a pause (Quadro RTX 6000: 11.7, 6.3, 5.8 and then
// 0.83 ms for the same frame), so what is timed runs without pauses until its times stay the same. One rule for every speed test: only what is timed differs.
#pragma once
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <vector>

#include "times.h"

// Whether times of the same work belong to a GPU that does nothing else and keeps its clock. tick: ms that they are rounded to
inline bool steady(const std::vector<double>& ms, double tick = 0) {
  constexpr double kNear = 0.05, kMost = 0.2;  // of the middle one; share of those that are farther from it
  const double middle = at_share(ms, 0.5), near = std::max(kNear * middle, 1.01 * tick);
  const auto off = std::count_if(ms.begin(), ms.end(), [&](double t) { return std::abs(t - middle) > near; });
  return !ms.empty() && static_cast<double>(off) <= kMost * static_cast<double>(ms.size());
}

// Is given the times one after the other and says which count
class WarmUp {
 public:
  enum Step { WARM, COUNT, ENOUGH };  // the time does not count; it does; it is the last one that has to

  // first: nothing has kept this GPU busy before. tick: as for `steady`. brief: a few times are enough, and other programs are not waited for
  explicit WarmUp(bool first = true, double tick = 0, bool brief = false) : first_(first), brief_(brief), tick_(tick) {}

  // Something else is timed from now on, for `span` ms and with `enough` times that count, but where it takes long not for more than kLongest. now: ms of any
  // clock
  void begin(double now, double span, int enough) {
    least_ = first_ ? kFirst : paused_ || now - last_ > kPause ? kAfterPause : kNext;
    most_ = settled_ && !brief_ ? 4 * least_ + 2000 : least_;  // somebody waits: other programs will not be gone at the next level
    begun_ = now, span_ = span, enough_ = brief_ ? kFew : enough, counted_ = 0, counts_ = false;
    latest_.clear();
  }
  Step add(double ms, double now) {
    last_ = now, paused_ = false;
    if (counts_) {
      const double passed = now - begun_;
      return ++counted_ >= enough_ ? (passed >= span_ ? ENOUGH : COUNT) : counted_ >= kFew && passed >= std::max(span_, kLongest) ? ENOUGH : COUNT;
    }
    if (latest_.size() == kAlike) latest_.erase(latest_.begin());
    latest_.push_back(ms);
    const bool alike = latest_.size() == kAlike && steady(latest_, tick_);
    if (now - begun_ < (alike ? least_ : most_)) return WARM;
    alike_ = alike, settled_ = settled_ && alike, first_ = false;
    counts_ = true, begun_ = now;
    return WARM;
  }
  // Whether the times stayed the same every time before they counted: else other programs use the GPU
  bool settled() const { return settled_; }
  // The same of what was begun last
  bool steady_now() const { return alike_; }

 private:
  // ms of work at least. The clock stands still on its way too, for up to 0.4 s, so 20 times alike are not enough
  static constexpr double kFirst = 2000, kAfterPause = 1000, kNext = 300;
  static constexpr double kPause = 1000;  // ms without work after which the clock has fallen
  static constexpr size_t kAlike = 20;
  static constexpr int kFew = 8;
  static constexpr double kLongest = 2000;

  bool first_;
  const bool brief_;
  bool paused_ = true, settled_ = true, alike_ = true, counts_ = false;
  const double tick_;
  double least_ = 0, most_ = 0, begun_ = 0, last_ = 0, span_ = 0;
  int enough_ = 0, counted_ = 0;
  std::vector<double> latest_;
};
