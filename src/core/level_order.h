// Which level of a model is made ready next while a film plays. Any thread asks, one thread makes the levels ready.
#pragma once
#include <atomic>
#include <vector>

class LevelOrder {
 public:
  static constexpr int kNone = -1;

  explicit LevelOrder(int levels) : asked_(levels), behind_(levels) {}

  void ask(int level) { asked_[level] = true, last_ = level; }
  void ask_behind(int level) { behind_[level] = true; }  // its turn comes when a better one is too slow
  bool any() const { return last_ >= 0; }
  bool asked(int level) const { return asked_[level]; }

  // Of the levels that are `wanted` the one that is needed next: the last one that was asked for, the others, and then those behind them, the best one first.
  // Nobody makes a level ready that nobody has asked for: it would take memory, and time of the processor from the film
  template <class F>
  int next(const F& wanted) const {
    const int from = last_, levels = static_cast<int>(asked_.size());
    if (from < 0) return kNone;
    if (wanted(from)) return from;
    for (const auto* const some : {&asked_, &behind_})
      for (int l = levels - 1; l >= 0; --l)
        if ((*some)[l] && wanted(l)) return l;
    return kNone;
  }

 private:
  std::vector<std::atomic<bool>> asked_, behind_;
  std::atomic<int> last_{-1};
};
