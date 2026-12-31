// Threads that share the rows of a loop. The loops of a frame follow each other within microseconds, so whoever has nothing to do looks for new work for a
// moment before it sleeps.
#pragma once
#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <mutex>
#include <thread>
#include <type_traits>
#include <vector>

namespace cpu {

class Pool {
 public:
  explicit Pool(int threads) : Pool() {  // run ~Pool on partial failure to start the threads
    for (int i = 1; i < threads; ++i) others_.emplace_back([this] { live(); });
  }
  ~Pool() {
    {
      const std::lock_guard<std::mutex> lock(mutex_);
      ended_ = true, ++turn_;
    }
    wake_.notify_all();
    for (std::thread& t : others_) t.join();
  }
  Pool(const Pool&) = delete;
  Pool& operator=(const Pool&) = delete;
  int threads() const { return static_cast<int>(others_.size()) + 1; }

  // f(i) for 0 <= i < n, in any order and on any thread; one caller at a time. f does not throw
  template <class F>
  void each(int n, const F& f) {
    if (n < 2 || others_.empty()) {
      for (int i = 0; i < n; ++i) f(i);
      return;
    }
    call_ = [](const void* what, int i) { (*static_cast<const F*>(what))(i); };
    what_ = &f, count_ = n, next_ = 0;
    open_ = true;
    {
      const std::lock_guard<std::mutex> lock(mutex_);  // so that nobody falls asleep between looking and waiting
      ++turn_;
    }
    wake_.notify_all();
    work();
    open_ = false;
    // Those that came are waited for, not those that the system has not let run yet
    for (int i = 0; i < kLooks && inside_; ++i) pause();
    if (inside_) wait_for_rows();
  }
  // The same for ranges of up to `step`: f(first, last)
  template <class F>
  void ranges(int n, int step, const F& f) {
    each((n + step - 1) / step, [&](int i) { f(i * step, i * step + step < n ? i * step + step : n); });
  }

 private:
  Pool() = default;
  static constexpr int kLooks = 4000;
  static void pause();
  void work() {
    for (int i = next_++; i < count_; i = next_++) call_(what_, i);
  }
  void live();
  void wait_for_rows();

  std::vector<std::thread> others_;
  std::mutex mutex_;
  std::condition_variable wake_;
  std::atomic<uint32_t> turn_{0};
  bool ended_ = false;
  std::atomic<bool> open_{false};
  std::atomic<int> inside_{0}, next_{0};
  // Written while nobody is inside
  void (*call_)(const void*, int) = nullptr;
  const void* what_ = nullptr;
  int count_ = 0;
};

// Numbers too small for the usual format count as zero, for as long as this lives: with them the arithmetic takes a hundred times as long
class NoTiny {
 public:
  NoTiny();
  ~NoTiny();
  NoTiny(const NoTiny&) = delete;
  NoTiny& operator=(const NoTiny&) = delete;

 private:
  unsigned before_;
};

}  // namespace cpu
