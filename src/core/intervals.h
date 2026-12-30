// Which outputs between two frames have a run of the network for their own time, and which share one in the middle.
#pragma once
#include <algorithm>
#include <cstdint>
#include <deque>
#include <vector>

#include "rife.h"

class Intervals {
 public:
  // Length of the motion between two frames in pixels of a picture with 1080 lines, mean over the picture, from which on a run for every time is worth it
  static constexpr double kFast = 64;

  // off: rife_part; realtime: for playback
  Intervals(int off, bool realtime, const rife_video& v)
      : never_shared_(off & RIFE_SHARED_RUN), realtime_(realtime), scale_(1080. / std::min(v.width, v.height)) {}

  // Whether the output at time t between the frames a and b, one of so many (0: nobody knows), has a run of its own. A single one, as between 50 and 60 frames
  // per second, is best computed at its own time. Never decided by the outputs that were asked for so far: threads ask in any order. In playback fast motion
  // between the last frames whose motion is known speaks for a run per output too; files look at the interval itself (`moved`)
  bool alone(uint64_t a, uint64_t b, float t, int outputs) {
    Interval* now = find(a, b);
    if (!now) {
      if (last_.size() == 8) last_.pop_front();
      last_.push_back({a, b, never_shared_});
      now = &last_.back();
      const Interval* before = realtime_ ? ending(a) : nullptr;
      for (size_t n = last_.size(); n > 0 && before && before->motion < 0; --n)
        before = ending(before->a);  // forwards and backwards at once it would go in circles
      now->alone |= before && before->motion > kFast;
    }
    if (std::find(now->times.begin(), now->times.end(), t) == now->times.end()) now->times.push_back(t);
    return outputs == 1 || now->alone;
  }

  // Whether the outputs of the interval that begins with frame `a` will share a run, as far as one can tell when its later frame has just arrived. The interval
  // before it is still shown then, so the one before that says how many outputs there are
  bool will_share(uint64_t a) const {
    const Interval* const shown = ending(a);
    const Interval* const done = shown ? ending(shown->a) : nullptr;
    return !never_shared_ && done && done->times.size() > 1 && std::max(shown->motion, done->motion) <= kFast;
  }

  // A run has found so much motion, in pixels of the frame. True: in this file the outputs of the interval have runs of their own from now on, and one that has
  // shared this run is made again
  bool moved(uint64_t a, uint64_t b, double pixels) {
    Interval* const i = find(a, b);
    if (i) i->motion = pixels * scale_, i->alone |= !realtime_ && i->motion > kFast;
    return !realtime_ && pixels * scale_ > kFast;
  }

 private:
  struct Interval {
    uint64_t a, b;
    bool alone;
    std::vector<float> times = {};
    double motion = -1;  // not known yet
  };
  Interval* find(uint64_t a, uint64_t b) {
    const auto it = std::find_if(last_.begin(), last_.end(), [&](const Interval& i) { return i.a == a && i.b == b; });
    return it == last_.end() ? nullptr : &*it;
  }
  const Interval* ending(uint64_t frame) const {  // none after a cut or a jump
    const auto it = std::find_if(last_.begin(), last_.end(), [&](const Interval& i) { return i.b == frame && i.a != frame; });
    return it == last_.end() ? nullptr : &*it;
  }

  bool never_shared_, realtime_;
  double scale_;
  std::deque<Interval> last_;
};
