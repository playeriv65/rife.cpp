// Which level of a model is made ready next while a film plays. Any thread asks, one thread makes the levels ready.
#pragma once
#include <atomic>
#include <vector>

class LevelOrder {
 public:
  static constexpr int kNone = -1, kNotAsked = -2;  // no level is wanted; nobody has said yet which level comes first

  explicit LevelOrder(int levels) : asked_(levels) {}

  void ask(int level) { asked_[level] = true, last_ = level; }
  bool any() const { return last_ >= 0; }
  bool asked(int level) const { return asked_[level]; }

  // Of the levels that are `wanted` the one that is needed next: asked for, else those below the last one that was, whose turn comes when it is too slow, then
  // those above. `last_` is read once: a request may come at any moment, and "not asked" must not turn into "none", which ends the thread
  template <class F>
  int next(const F& wanted) const {
    const int from = last_, levels = static_cast<int>(asked_.size());
    if (from < 0) return kNotAsked;
    if (wanted(from)) return from;
    for (int l = levels - 1; l >= 0; --l)
      if (asked_[l] && wanted(l)) return l;
    for (int l = from - 1; l >= 0; --l)
      if (wanted(l)) return l;
    for (int l = from + 1; l < levels; ++l)
      if (wanted(l)) return l;
    return kNone;
  }

 private:
  std::vector<std::atomic<bool>> asked_;
  std::atomic<int> last_{-1};
};
