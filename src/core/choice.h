// Which level of a model playback uses, by the time that the new frames took.
//
// What counts is the mean over the new frames between the same two frames: the first of them pays for the network, the others share it, and a player asks some
// frames ahead. Of these means the slow end is looked at, nine in ten.
//
// Times alone do not say how much more a GPU could do: with little work it lowers its clock until every level takes most of the time. So a better level is
// tried when the present one has kept to the time for a while, and a level stays until it takes a quarter more than that. When one fails, the next try waits,
// twice as long each time.
//
// These times are not all that the GPU does: the picture of a browser and other programs come on top. A player that shows frames as they get ready says of
// every turn whether there was one in time (`turn`). A level at which more than a few are late takes too long, whatever its times say.
//
// Levels become ready one after the other while the film plays. Only those are used; one that is wanted and has just become ready is used at once if it fits.
// Not every level is worth its time: only those of Levels::automatic are chosen, whatever a film can also be told to use.
#pragma once
#include <algorithm>
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <utility>
#include <vector>

#include "times.h"

class LevelChoice {
 public:
  using Time = std::chrono::steady_clock::time_point;

  // alone: milliseconds of a new frame at every level when the GPU does nothing else, without anything shared
  // or 0 if it is not ready; automatic: the levels that may be chosen, the fastest first
  // used: a level that is ready and known to do from an earlier time; it goes on from there and not from the best one that may fit
  LevelChoice(const std::vector<double>& alone, std::vector<int> automatic, int used = -1, Time now = {})
      : automatic_(std::move(automatic)), used_(used), since_(now) {
    for (const double ms : alone) levels_.push_back({ms, {}, {}, kFirstWait});
  }

  void ready(int level, double alone) { levels_[level].alone = alone, changed_ = true; }
  bool is_ready(int level) const { return levels_[level].alone > 0; }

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

  // It was time for a picture. late: there was none, because the GPU still worked
  void turn(bool late, Time now) {
    if (now - since_ < kRamp) return;
    turns_.push_back({now, late});
    while (now - turns_.front().first > kTurns) turns_.pop_front();
  }

  // What a new frame of the level takes, nine in ten; 0 before it is ready
  double milliseconds(int level) const {
    if (measured(level)) return slow_end(level);
    return levels_[level].alone * (measured(used_) ? slow_end(used_) / levels_[used_].alone : 1);
  }

  // The levels that are chosen among, up to `best`; the fastest one always
  std::vector<int> up_to(int best) const {
    std::vector<int> some = automatic_;
    while (some.size() > 1 && some.back() > best) some.pop_back();
    return some;
  }

  // The best level up to `best` that takes at most about so long; the fastest one if none does, -1 if one that is not ready yet may
  int pick(double most, int best, Time now) {
    best = up_to(best).back();
    if (used_ < 0 || used_ > best || changed_) {
      const int level = std::max(fitting(most, best), used_ > best ? -1 : used_);
      changed_ = false;
      if (level < 0) return used_ = -1;
      if (level != used_) use(level, now);
    }
    const bool leaves_out = left_out(now);
    if (!measured(used_) && !leaves_out) return used_;
    Level& used = levels_[used_];
    const double now_takes = milliseconds(used_);
    if (now_takes > most * kMore || leaves_out) {
      if (used_ == automatic_.front()) return used_;
      const int lower = fitting(most, used_ - 1);
      if (lower < 0) return -1;
      used.not_before = now + used.wait, used.wait = std::min(used.wait * 2, kLongestWait);
      use(lower, now);
    } else if (used_ < best && now_takes <= most && now - since_ > kSettled) {
      const int better = *std::upper_bound(automatic_.begin(), automatic_.end(), used_);
      if (!is_ready(better) || now <= levels_[better].not_before) return used_;
      if (now - since_ > kProven) used.wait = kFirstWait;
      if (now_takes * levels_[better].alone / used.alone < most * kMore) use(better, now);
    }
    return used_;
  }

 private:
  using Duration = std::chrono::steady_clock::duration;
  // A change of the picture may be seen: seldom up, at once down
  static constexpr Duration kWindow = std::chrono::seconds(3), kRamp = std::chrono::milliseconds(500), kSettled = std::chrono::seconds(10),
                            kProven = std::chrono::seconds(30), kFirstWait = std::chrono::seconds(20), kLongestWait = std::chrono::minutes(5);
  static constexpr size_t kEnough = 24;  // pairs, a second of film
  static constexpr Duration kTurns = std::chrono::seconds(1);
  static constexpr size_t kEnoughTurns = 24;
  static constexpr double kFew = 0.1;  // of the turns: one that is late now and then, as when a window changes, says nothing of the level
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
  int fitting(double most, int best) const {
    const std::vector<int> some = up_to(best);
    const auto fits = std::find_if(some.rbegin(), some.rend(), [&](int l) { return is_ready(l) && milliseconds(l) <= most; });
    return fits != some.rend() ? *fits : is_ready(some.front()) ? some.front() : -1;
  }
  bool measured(int level) const { return level >= 0 && levels_[level].pairs.size() >= kEnough; }
  double slow_end(int level) const {
    std::vector<double> means;
    for (const Pair& p : levels_[level].pairs) means.push_back(p.ms / p.frames);
    return at_share(std::move(means), 0.9);
  }
  bool left_out(Time now) const {
    const auto recent = std::find_if(turns_.begin(), turns_.end(), [&](const auto& t) { return now - t.first <= kTurns; });
    const auto late = std::count_if(recent, turns_.end(), [](const auto& t) { return t.second; });
    const auto all = turns_.end() - recent;
    return all >= static_cast<std::ptrdiff_t>(kEnoughTurns) && late > kFew * all;
  }
  void use(int level, Time now) {
    levels_[level].pairs.clear();  // those of an earlier time are of no use
    turns_.clear();
    used_ = level, since_ = now;
  }

  std::vector<Level> levels_;
  const std::vector<int> automatic_;
  int used_;
  bool changed_ = false;  // a level has become ready
  Time since_;
  std::deque<std::pair<Time, bool>> turns_;  // of the level in use: whether they were late
};

// Time the same new frame on the GPU alone and with Hexagon. Alternate who starts,
// discard one warm-up each and compare medians so a single stall cannot decide.
template <class Measure>
bool faster_with_hexagon(const Measure& measure) {
  double gpu[3], both[3];
  measure(true);
  measure(false);
  for (int i = 0; i < 3; ++i) {
    if (i == 1) {
      both[i] = measure(true);
      gpu[i] = measure(false);
    } else {
      gpu[i] = measure(false);
      both[i] = measure(true);
    }
  }
  std::sort(gpu, gpu + 3);
  std::sort(both, both + 3);
  return both[1] < gpu[1];
}
