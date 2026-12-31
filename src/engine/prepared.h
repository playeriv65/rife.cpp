// Frames that are given ahead of the calls that need them (rife_prepare), for all engines.
#pragma once
#include <algorithm>
#include <cstring>
#include <deque>
#include <mutex>
#include <string>
#include <vector>

#include "../core/compare.h"
#include "../core/failure.h"
#include "copies.h"
#include "rife.h"
#include "storage.h"

// What the engine has of each, by the numbers of the frames. When one is released, the next one takes its place, so there are as many as there ever were frames
// at the same time. A place does not move
template <class T>
class Prepared {
 public:
  T& add(uint64_t id) {
    const std::lock_guard<std::mutex> lock(mutex_);
    if (at(id)) throw Failure(RIFE_BAD_ARGUMENT, "frame " + std::to_string(id) + " is prepared already");
    const auto free = std::find_if(places_.begin(), places_.end(), [](const Place& p) { return !p.taken; });
    Place& p = free == places_.end() ? places_.emplace_back() : *free;
    p.id = id, p.taken = true;
    return p.what;
  }
  // What a call reads that was given this frame: null where that is the caller's memory
  T* find(const rife_frame& f) {
    if (f.plane[0] || f.buffer) return nullptr;
    const std::lock_guard<std::mutex> lock(mutex_);
    if (Place* const p = at(f.id)) return &p->what;
    throw Failure(RIFE_BAD_ARGUMENT, "frame " + std::to_string(f.id) + " has no planes and is not prepared");
  }
  // The frame as its caller has given it: of one that is named by its number alone, all fields are those of then
  rife_frame as_given(const rife_frame& f) {
    const T* const its = find(f);
    return its ? its->frame : f;
  }
  void release(uint64_t id) {
    const std::lock_guard<std::mutex> lock(mutex_);
    if (Place* const p = at(id)) p->taken = false;
  }

 private:
  struct Place {
    uint64_t id = 0;
    bool taken = false;
    T what;
  };
  Place* at(uint64_t id) {
    for (Place& p : places_)
      if (p.taken && p.id == id) return &p;
    return nullptr;
  }
  std::mutex mutex_;
  std::deque<Place> places_;
};

// A copy as it was given, for an engine that computes from the memory of the computer
struct HostCopy {
  CpuStorage<char> bytes;
  rife_frame frame = {};

  void take(const rife_video& v, const rife_frame& f, Copies& copies) {
    const int w = v.given_width ? v.given_width : v.width, h = v.given_width ? v.given_height : v.height;
    const int sample = (v.bits == 32 ? 4 : v.bits > 8 ? 2 : 1) * Samples(v).of_a_pixel;
    bytes.resize(static_cast<size_t>(w + 1) * (h + 1) * sample * (v.order ? 1 : 3));  // room enough
    frame = f;
    char* to = bytes.data();
    for (int p = 0; p < (v.order ? 1 : 3); ++p) {
      const int row = ((w + (p ? v.subsample_x : 0)) >> (p ? v.subsample_x : 0)) * sample, rows = (h + (p ? v.subsample_y : 0)) >> (p ? v.subsample_y : 0);
      copies.copy(to, row, static_cast<const char*>(f.plane[p]), f.stride[p], row, rows);
      frame.plane[p] = to, frame.stride[p] = row, to += static_cast<size_t>(row) * rows;
    }
  }
};
