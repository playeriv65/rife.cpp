// One helper per network runs FastRPC while the submitter signals GPU events.
#pragma once
#include <chrono>
#include <condition_variable>
#include <functional>
#include <mutex>
#include <thread>

class DspRelay {
 public:
  DspRelay() : worker_([this] { serve(); }) {
    std::unique_lock<std::mutex> lock(mutex_);
    change_.wait(lock, [&] { return ready_; });
  }
  ~DspRelay() {
    {
      const std::lock_guard<std::mutex> lock(mutex_);
      stop_ = true;
    }
    change_.notify_one();
    worker_.join();
  }
  DspRelay(const DspRelay&) = delete;
  DspRelay& operator=(const DspRelay&) = delete;

  // One frame at a time. Each side handles its own failures and releases the other before returning.
  template <class Call, class Events>
  void run(const Call& call, const Events& events) {
    std::unique_lock<std::mutex> lock(mutex_);
    job_ = std::cref(call);
    lock.unlock();
    change_.notify_one();
    events();
    lock.lock();
    change_.wait(lock, [&] { return !job_; });
  }

 private:
  void serve() {
    std::unique_lock<std::mutex> lock(mutex_);
    ready_ = true;
    change_.notify_one();
    for (;;) {
      change_.wait(lock, [&] { return stop_ || job_; });
      if (stop_) return;
      lock.unlock();
      job_();
      lock.lock();
      job_ = nullptr;
      change_.notify_one();
    }
  }
  std::mutex mutex_;
  std::condition_variable change_;
  bool ready_ = false, stop_ = false;
  std::function<void()> job_;
  std::thread worker_;
};

// The last output word can precede the return from FastRPC. Bound that wait on the thread watching the words.
class DspReturn {
 public:
  void finish() {
    const std::lock_guard<std::mutex> lock(mutex_);
    done_ = true;
    change_.notify_one();
  }

  template <class Cancel>
  void wait(std::chrono::milliseconds limit, const Cancel& cancel) {
    std::unique_lock<std::mutex> lock(mutex_);
    if (change_.wait_for(lock, limit, [&] { return done_; })) return;
    lock.unlock();
    cancel();
  }

 private:
  std::mutex mutex_;
  std::condition_variable change_;
  bool done_ = false;
};
