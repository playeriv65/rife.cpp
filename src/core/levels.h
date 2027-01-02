// The levels of a model by name, and what people choose among: three presets. Models bring their levels (docs/levels.md); which of them are worth their time,
// and how much of it a preset may take, stands here and nowhere else.
#pragma once
#include <algorithm>
#include <climits>
#include <cmath>
#include <iterator>
#include <numeric>
#include <string>
#include <utility>
#include <vector>

#include "model.h"
#include "timeline.h"

enum Preset { SMOOTH, BALANCED, QUALITY };
constexpr const char* kPresets[] = {"smooth", "balanced", "quality"};

// Of the time that there is for a new frame, for 99 in 100 of them. The rest is for the player, other programs and a GPU that gets warm
constexpr double kShares[] = {0, 0.45, 0.6};  // smooth is always the fastest level, by its time

// The levels that are taken without being asked for, by the measured quality of their pictures, the best one last. More time without a better picture is left
// out: such a level has to be named. `balanced`: this preset where nobody has timed the GPU
struct Worth {
  int frame;  // as Level
  struct Place {
    int lines, block;
  };
  std::vector<Place> levels;
  Place balanced;
};
inline const std::vector<Worth>& worth() {
  static const std::vector<Worth> all = {
      {1080, {{360, 3}, {480, 3}, {720, 3}, {720, 4}}, {720, 3}},
      {1440, {{480, 3}, {720, 3}, {1080, 3}, {1080, 4}}, {720, 3}},
      {0, {{480, 3}, {720, 3}, {1080, 3}, {1080, 4}}, {720, 3}},
  };
  return all;
}

// "720-5": lines of the network's picture and how many of its blocks run
inline std::string name_of(const Level& l) { return std::to_string(l.named_lines()) + "-" + std::to_string(l.block + 1); }

// The two numbers of "720-5", with `between` in place of '-': lines, INT_MAX where `whole` stands, and what follows; -1: no such number
inline std::pair<int, int> numbers_of(const std::string& text, char between, const char* whole) {
  const auto number = [](const std::string& s) {
    return s.empty() || s.size() > 5 || s.find_first_not_of("0123456789") != std::string::npos ? -1 : std::stoi(s);
  };
  const size_t at = text.find(between);
  if (at == std::string::npos) return {-1, -1};
  return {text.substr(0, at) == whole ? INT_MAX : number(text.substr(0, at)), number(text.substr(at + 1))};
}

constexpr const char* kLevelHelp = "smooth, balanced or quality, or the lines of the network's picture and how many of its blocks run, such as 720-5 or full-5";

// Why `name` is no level, of a model with so many blocks (0: of no model in particular). Up to 0.2.3 one was written with a slash and the index of the last
// block: such a name gets the new one
inline std::string no_level(const std::string& name, int blocks = 0) {
  if (blocks && numbers_of(name.substr(name.rfind("max-", 0) == 0 ? 4 : 0), '-', "full").second > blocks)
    return name + " is no level of this model, which has " + std::to_string(blocks) + " blocks";
  const std::string most = name.rfind("max-", 0) == 0 ? "max-" : "";
  const auto [lines, last] = numbers_of(name.substr(most.size()), '/', "all");
  if (lines < 1 || last < 0) return "\"" + name + "\" is no level: " + kLevelHelp;
  return name + " is now written " + most + (lines == INT_MAX ? "full" : std::to_string(lines)) + "-" + std::to_string(last + 1);
}

class Levels {
 public:
  Levels() = default;
  // blocks: of the network, if there is one
  explicit Levels(std::vector<Level> of_a_size, int blocks = 0) : all(std::move(of_a_size)), of_model(blocks) {
    for (const Worth& w : worth()) {
      if (all.empty() || w.frame != all[0].frame) continue;
      for (int l = 0; l < size(); ++l)
        for (const Worth::Place& p : w.levels)
          if (all[l].lines == p.lines && all[l].block == p.block) {
            if (p.lines == w.balanced.lines && p.block == w.balanced.block) balanced_ = l;
            automatic.push_back(l);
          }
    }
    if (!automatic.empty() && automatic.front() == 0) return;
    automatic.resize(all.size());  // a model with levels of its own
    std::iota(automatic.begin(), automatic.end(), 0);
    balanced_ = (size() - 1) / 2;
  }

  std::vector<Level> all;      // the fastest first
  std::vector<int> automatic;  // those of `all` that are worth their time
  int of_model = 0;            // the blocks of the network, 0 without one

  int size() const { return static_cast<int>(all.size()); }
  // Where nobody has timed the GPU
  int of(Preset p) const { return p == SMOOTH ? automatic.front() : p == BALANCED ? balanced_ : automatic.back(); }
  // What a program asks for: a preset, which gets faster while the GPU does not keep up; "max-720-5", which does so too, from this level on, for programs that
  // know the GPU; or "720-5", which stays. A size of video without that level takes the best one that is no larger. level -1: it is none of these, or it
  // runs more blocks than the network has
  struct Wish {
    int level;
    bool stays;
  };
  Wish find(const std::string& name) const {
    for (const Preset p : {SMOOTH, BALANCED, QUALITY})
      if (name == kPresets[p]) return {of(p), false};
    const bool most = name.rfind("max-", 0) == 0;
    const auto [lines, blocks] = numbers_of(name.substr(most ? 4 : 0), '-', "full");
    if (lines < 1 || blocks < 1 || (of_model && blocks > of_model)) return {-1, false};
    int found = -1;
    for (int l = size() - 1; l >= 0; --l) {
      const int n = all[l].named_lines();
      if (n == lines && all[l].block == blocks - 1) return {l, !most};
      if (found < 0 && n <= lines && all[l].block < blocks) found = l;
    }
    return {std::max(0, found), !most};
  }

 private:
  int balanced_ = 0;
};

// ms that there are for a new frame when film with 24 frames per second is shown with `fps`: some of these are its own frames
inline double ms_for_a_new_frame(int fps) {
  const Step step(24, fps);
  int made = 0;
  for (int n = 0; n < fps; ++n) made += step.at(n).t > 0;
  return 1e3 / made;
}

// Finds out what the presets are on a GPU, with few levels timed: a better one takes longer, so for each limit the next one is in the middle of those that are
// still in question. Whoever times them asks for `next` until there is none. Other programs on the GPU make times longer, never shorter: a level that takes
// longer than a better one was disturbed, and is timed again
class PresetSearch {
 public:
  static constexpr int kRates[] = {60, 120};

  // hint: `place` of the search for another size of frames, where this one begins; -1: none
  PresetSearch(const Levels& levels, int hint) : some_(levels.automatic), took_(some_.size()), looks_(some_.size()), hint_(hint) {}

  int next() const {  // -1: everything is known
    for (size_t n = 0; n < some_.size(); ++n)
      for (size_t better = n + 1; better < some_.size(); ++better)
        if (took_[better] > 0 && took_[better] < took_[n] && looks_[n] < kLooks) return some_[n];
    for (const double limit : limits()) {
      const auto [fits, fails] = around(limit);
      if (fails - fits > 1) return some_[hint_ > fits && hint_ < fails ? hint_ : (fits + fails) / 2];
    }
    return -1;
  }
  // ms: that 99 in 100 new frames need at most. Whether this counts, being the shortest time of the level so far
  bool took(int level, double ms) {
    const auto n = std::find(some_.begin(), some_.end(), level) - some_.begin();
    if (looks_[n]++ && ms >= took_[n]) return false;
    took_[n] = ms;
    return true;
  }
  // Whether such a time is so near to a limit that a longer look is worth it
  static bool is_close(double ms) {
    const std::vector<double> all = limits();
    return std::any_of(all.begin(), all.end(), [&](double limit) { return std::abs(ms / limit - 1) < 0.15; });
  }

  // Whether the presets would be others if all new frames took as long as the quickest: a limit lies between those times. quick, ms: that 10 and 99 in 100 need
  static bool hangs_on(double quick, double ms) {
    const std::vector<double> all = limits();
    return std::any_of(all.begin(), all.end(), [&](double limit) { return quick <= limit && limit < ms; });
  }

  // Whether no other level can change what `of` says of this one; smooth can still become a better level that turns out to be as fast
  bool settled(Preset p, int fps) const {
    const auto [fits, fails] = around(kShares[p] * ms_for_a_new_frame(fps));
    return p == SMOOTH ? took_[0] > 0 : fails - fits <= 1;
  }
  int of(Preset p, int fps) const {
    const int fits = p == SMOOTH ? -1 : around(kShares[p] * ms_for_a_new_frame(fps)).first;
    return some_[fits < 0 ? fastest() : fits];
  }
  // Whether the fastest level is fast enough. One that nobody had to time is
  bool keeps_up(int fps) const { return took_[fastest()] <= ms_for_a_new_frame(fps); }
  int place() const { return std::max(0, around(limits()[0]).first); }

 private:
  static constexpr int kLooks = 3;  // at a level at most: somebody waits
  static std::vector<double> limits() {
    std::vector<double> all;
    for (const int fps : kRates)
      for (const Preset p : {QUALITY, BALANCED}) all.push_back(kShares[p] * ms_for_a_new_frame(fps));
    return all;
  }
  // By the times, and the best one of those that take the same; the first one as long as nobody has timed it
  int fastest() const {
    int level = 0;
    for (int n = 1; n < static_cast<int>(some_.size()); ++n)
      if (took_[n] > 0 && took_[n] <= took_[level]) level = n;
    return level;
  }
  // The last level that is known to fit and the first one that is known not to
  std::pair<int, int> around(double limit) const {
    int fits = -1, fails = static_cast<int>(some_.size());
    for (int n = 0; n < static_cast<int>(some_.size()); ++n)
      if (took_[n] > 0 && took_[n] <= limit) fits = n;
    for (int n = fails - 1; n > fits; --n)
      if (took_[n] > limit) fails = n;
    return {fits, fails};
  }

  std::vector<int> some_;
  std::vector<double> took_;  // 0: not timed
  std::vector<int> looks_;
  int hint_;
};
