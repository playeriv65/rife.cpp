// The order in which a driver compiles kernels: those that a frame waits for side by side on a few threads, the others behind them, one after the other on a
// thread of low priority. Knows nothing of Vulkan.
#pragma once
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <deque>
#include <exception>
#include <functional>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

class Compiler {
 public:
  struct Job {
    std::function<void()> work;
    bool soon = false;
    std::atomic<bool> done{false};
    std::exception_ptr failed;  // set before `done`
  };
  using Ticket = std::shared_ptr<Job>;

  // save: called by one of the threads when a part is done, and every few seconds before that
  Compiler(int threads, std::function<void()> save);
  ~Compiler();  // waits for what is being compiled
  Compiler(const Compiler&) = delete;
  Compiler& operator=(const Compiler&) = delete;

  Ticket add(std::function<void()> work, bool soon);  // soon: a frame waits for it
  void hurry(const Ticket& t);                        // it does now
  void wait(const Ticket& t);                         // hurries it; throws what its work threw
  int stop();                                         // forgets what has not begun: whoever waits for that gets an error. How many are being compiled

  // Of a computer: enough to be several times as fast, and half of the processors stay with the film
  static int threads_here();

 private:
  void run(bool behind);
  static void finish(Job& job, std::exception_ptr failed);

  const int most_;
  const std::function<void()> save_;
  std::mutex mutex_;
  std::condition_variable change_;
  std::deque<Ticket> soon_, later_;
  int running_soon_ = 0, running_ = 0;
  std::chrono::steady_clock::time_point saved_;  // the last time
  bool stopped_ = false, ended_ = false;
  std::vector<std::thread> threads_;  // the first one is for what comes behind
};
