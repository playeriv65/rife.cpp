// Which level of a model playback uses, by the time that the new frames took.
//
// What counts is the mean over the new frames between the same two frames: the first of them pays for the network, the others share it, and a player asks some
// frames ahead. Of these means the slow end is looked at, nine in ten.
//
// Times alone do not say how much more a GPU could do: with little work it lowers its clock until every level takes most of the time. So a better level is
// tried when the present one has kept to the time for a while, and a level stays until it takes a quarter more than that. When one fails, the next try waits,
// twice as long each time.
#pragma once
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <deque>
#include <vector>

#include "times.h"

class LevelChoice {
 public:
  using Time = std::chrono::steady_clock::time_point;

  // alone: milliseconds of a new frame at every level when the GPU does nothing else, without anything shared
  explicit LevelChoice(const std::vector<double>& alone) {
    for (const double ms : alone) levels_.push_back({ms, {}, {}, kFirstWait});
  }

  // A new frame between the frames a and b took so long
  void add(int level, uint64_t a, uint64_t b, double ms, Time now) {
    if (level == used_ && now - since_ < kRamp) return;  // the clock of the GPU is still that of the level before
    std::deque<Pair>& pairs = levels_[level].pairs;
    const auto known = std::find_if(pairs.begin(), pairs.end(), [&](const Pair& p) { return p.a == a && p.b == b; });
    if (known == pairs.end())
      pairs.push_back({a, b, now, ms, 1});
    else
      known->at = now, known->ms += ms, ++known->frames;  // now: after a pause it may be the only one that is not too old
    while (now - pairs.front().at > kWindow) pairs.pop_front();
  }

  // What a new frame of the level takes, nine in ten
  double milliseconds(int level) const {
    if (measured(level)) return slow_end(level);
    return levels_[level].alone * (measured(used_) ? slow_end(used_) / levels_[used_].alone : 1);
  }

  // The best level up to `best` that takes at most about so long; 0 if none does
  int pick(double most, int best, Time now) {
    if (used_ < 0 || used_ > best) {
      int level = best;
      while (level && milliseconds(level) > most) --level;
      use(level, now);
    }
    if (!measured(used_)) return used_;
    Level& used = levels_[used_];
    const double now_takes = milliseconds(used_);
    if (now_takes > most * kMore) {
      if (!used_) return 0;
      used.not_before = now + used.wait, used.wait = std::min(used.wait * 2, kLongestWait);
      int lower = used_ - 1;
      while (lower && milliseconds(lower) > most) --lower;
      use(lower, now);
    } else if (used_ < best && now_takes <= most && now - since_ > kSettled && now > levels_[used_ + 1].not_before) {
      if (now - since_ > kProven) used.wait = kFirstWait;
      if (now_takes * levels_[used_ + 1].alone / used.alone < most * kMore) use(used_ + 1, now);
    }
    return used_;
  }

 private:
  using Duration = std::chrono::steady_clock::duration;
  // A change of the picture may be seen: seldom up, at once down
  static constexpr Duration kWindow = std::chrono::seconds(3), kRamp = std::chrono::milliseconds(500), kSettled = std::chrono::seconds(10),
                            kProven = std::chrono::seconds(30), kFirstWait = std::chrono::seconds(20), kLongestWait = std::chrono::minutes(5);
  static constexpr size_t kEnough = 24;  // pairs, a second of film
  static constexpr double kMore = 1.25;

  struct Pair {
    uint64_t a, b;
    Time at;
    double ms;
    int frames;
  };
  struct Level {
    double alone;
    std::deque<Pair> pairs;
    Time not_before;
    Duration wait;
  };
  bool measured(int level) const { return level >= 0 && levels_[level].pairs.size() >= kEnough; }
  double slow_end(int level) const {
    std::vector<double> means;
    for (const Pair& p : levels_[level].pairs) means.push_back(p.ms / p.frames);
    return at_share(std::move(means), 0.9);
  }
  void use(int level, Time now) {
    levels_[level].pairs.clear();  // those of an earlier time are of no use
    used_ = level, since_ = now;
  }

  std::vector<Level> levels_;
  int used_ = -1;
  Time since_;
};
