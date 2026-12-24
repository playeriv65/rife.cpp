#include "compiler.h"

#include <algorithm>
#include <utility>
#ifdef _WIN32
#include <windows.h>
#else
#include <unistd.h>
#endif

#include "../../core/failure.h"

namespace {

// Of this thread. If the system refuses, it works like the others
void lower_priority() {
#ifdef _WIN32
  SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_LOWEST);
#elif defined(__linux__)
  if (nice(10) == -1) return;  // on Linux and Android only of the calling thread
#endif
}

}  // namespace

int Compiler::threads_here() { return std::clamp(static_cast<int>(std::thread::hardware_concurrency()) / 2, 1, 4); }

Compiler::Compiler(int threads, std::function<void()> save) : most_(threads), save_(std::move(save)), saved_(std::chrono::steady_clock::now()) {}

Compiler::~Compiler() {
  stop();
  {
    const std::lock_guard<std::mutex> lock(mutex_);
    ended_ = true;
  }
  change_.notify_all();
  for (std::thread& t : threads_) t.join();
}

Compiler::Ticket Compiler::add(std::function<void()> work, bool soon) {
  auto job = std::make_shared<Job>();
  job->work = std::move(work), job->soon = soon;
  {
    const std::lock_guard<std::mutex> lock(mutex_);
    if (stopped_) {
      finish(*job, std::make_exception_ptr(Failure(RIFE_FAILED, "the network is being closed")));
      return job;
    }
    if (threads_.empty())
      for (int i = 0; i <= most_; ++i) threads_.emplace_back([this, i] { run(i == 0); });
    (soon ? soon_ : later_).push_back(job);
  }
  change_.notify_all();
  return job;
}

void Compiler::hurry(const Ticket& t) {
  if (t->done) return;
  {
    const std::lock_guard<std::mutex> lock(mutex_);
    const auto it = std::find(later_.begin(), later_.end(), t);
    if (it == later_.end()) return;
    later_.erase(it);
    t->soon = true;
    soon_.push_back(t);
  }
  change_.notify_all();
}

void Compiler::wait(const Ticket& t) {
  if (!t->done) {
    hurry(t);
    std::unique_lock<std::mutex> lock(mutex_);
    change_.wait(lock, [&] { return t->done.load(); });
  }
  if (t->failed) std::rethrow_exception(t->failed);
}

int Compiler::stop() {
  int running = 0;
  {
    const std::lock_guard<std::mutex> lock(mutex_);
    stopped_ = true;
    for (std::deque<Ticket>* const jobs : {&soon_, &later_}) {
      for (const Ticket& t : *jobs) finish(*t, std::make_exception_ptr(Failure(RIFE_FAILED, "the network is being closed")));
      jobs->clear();
    }
    running = running_;
  }
  change_.notify_all();
  return running;
}

void Compiler::finish(Job& job, std::exception_ptr failed) { job.work = nullptr, job.failed = std::move(failed), job.done = true; }

void Compiler::run(bool behind) {
  if (behind) lower_priority();
  std::unique_lock<std::mutex> lock(mutex_);
  for (;;) {
    std::deque<Ticket>& jobs = behind ? later_ : soon_;
    if (!jobs.empty() && !(behind && running_soon_ + static_cast<int>(soon_.size()))) {
      const Ticket job = jobs.front();
      jobs.pop_front();
      const bool soon = job->soon;
      ++running_, running_soon_ += soon;
      lock.unlock();
      std::exception_ptr failed;
      try {
        job->work();
      } catch (...) {
        failed = std::current_exception();
      }
      lock.lock();
      --running_, running_soon_ -= soon;
      finish(*job, failed);
      change_.notify_all();
      const auto now = std::chrono::steady_clock::now();
      const bool part_done = soon ? soon_.empty() && !running_soon_ : later_.empty() && !running_;
      if (!part_done && now - saved_ < std::chrono::seconds(5)) continue;
      saved_ = now;
      lock.unlock();
      save_();
      lock.lock();
      continue;
    }
    if (ended_) return;
    change_.wait(lock);
  }
}
