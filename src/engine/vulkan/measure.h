// Times of launches by the GPU's own timestamps, and the clock of its cores while it works.
#pragma once
#include <algorithm>
#include <chrono>
#include <map>
#include <numeric>
#include <string>
#include <utility>
#include <vector>

#include "../../core/warm_up.h"
#include "vulkan.h"

const std::map<std::string, Spirv>& measuring_kernels();  // of src/engine/shaders/measure

inline double median(std::vector<double> v) {
  std::sort(v.begin(), v.end());
  return v.empty() ? 0 : v[v.size() / 2];
}

inline double mean(const std::vector<double>& v) { return v.empty() ? 0 : std::accumulate(v.begin(), v.end(), 0.0) / static_cast<double>(v.size()); }

// Keeps the GPU busy until its times count. run: does the work and returns its ms, of once or several times
template <class F>
void keep_busy(WarmUp& w, F run) {
  const auto now = [] { return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now().time_since_epoch()).count(); };
  w.begin(now(), 0, 1);
  for (bool counts = false; !counts;)
    for (const double ms : run()) counts = w.add(ms, now()) != WarmUp::WARM;
}

// A program that is recorded once and submitted many times, with timestamps behind the launches for which `mark` says so; without marks, behind every
// launch that others wait for
class Stamped {
 public:
  Stamped(Vulkan& vulkan, const Program& p, const std::vector<char>& mark = {}) : vk_(vulkan), c_(vulkan.commands()), done_(vulkan.fence()) {
    for (size_t i = 0; i < p.size(); ++i) query.push_back((mark.empty() ? !p[i].parallel : mark[i]) ? n_++ : -1);
    pool_ = vk_.timestamps(static_cast<uint32_t>(n_));
    vk_.begin(c_, false);
    vk_.barrier(c_);
    vk_.forget(c_, pool_, static_cast<uint32_t>(n_));
    stamp(0);
    for (size_t i = 0; i < p.size(); ++i) {
      vk_.record(c_, p[i]);
      if (query[i] > 0) stamp(query[i]);
    }
    vk_.end(c_);
  }
  // ms of each launch in its real surroundings; what lies between two timestamps is counted for the last launch, and 0 for the others
  std::vector<double> run() {
    vk_.submit(c_, done_);
    vk_.wait(done_);
    ticks = vk_.ticks(pool_, static_cast<uint32_t>(n_));
    std::vector<double> ms;
    for (const int q : query) ms.push_back(q < 0 ? 0 : static_cast<double>(ticks[q] - ticks[q - 1]) * vk_.d.tick_ns / 1e6);
    return ms;
  }
  std::vector<int> query;       // behind each launch, -1 without
  std::vector<uint64_t> ticks;  // of the last run

 private:
  void stamp(int q) { vk_.stamp(c_, pool_, static_cast<uint32_t>(q)); }
  Vulkan& vk_;
  VkCommandBuffer c_;
  VkFence done_;
  VkQueryPool pool_;
  int n_ = 1;
};

// `times` times the program between two timestamps, ms per repetition
class Timed {
 public:
  Timed(Vulkan& vk, const Program& p, int times) : times_(times), all_(vk, repeated(p, times), last(p.size() * times)) {}
  double ms() { return all_.run().back() / times_; }

  static Program repeated(const Program& p, int times) {
    Program all;
    for (int i = 0; i < times; ++i) all.insert(all.end(), p.begin(), p.end());
    return all;
  }

 private:
  static std::vector<char> last(size_t n) {
    std::vector<char> m(n - 1, 0);
    m.push_back(1);
    return m;
  }
  int times_;
  Stamped all_;
};

// The clock of the cores. Two ways. A wave on a queue of its own runs beside the work, counts cycles and notes the timer of the timestamps (clock.slang):
// the clock at every moment. The driver of the phone has no cycle counter; there a kernel that runs near the peak rate is launched between the frames:
// 7.07 TFLOPS at 1200 MHz (which the kernel driver's own counter showed on 2026-11-28 for an OpenCL program with the same rate then and on 2026-12-22)
class Clock {
 public:
  explicit Clock(Vulkan& vulkan) : vk(vulkan) {
    vk.kernels.insert(measuring_kernels().begin(), measuring_kernels().end());
    if (!follows()) {
      a_ = vk.buffer(1 << 16), k_ = vk.buffer(512);
      const std::vector<float> half(128, 0.5f);
      vk.upload(k_, half.data(), 512);
      return;
    }
    notes_ = vk.buffer(kMarks * 8, true), done_ = vk.fence();
    const VkCommandPoolCreateInfo ci = {VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, nullptr, 0, vk.instruments.family};
    Vulkan::check(vk.CreateCommandPool(vk.dev, &ci, nullptr, &pool_), "command pool");
  }
  ~Clock() {
    if (pool_) vk.DestroyCommandPool(vk.dev, pool_, nullptr);
  }
  Clock(const Clock&) = delete;
  Clock& operator=(const Clock&) = delete;

  bool follows() const { return vk.instruments.cycles && vk.instruments.queue && !vk.d.chip_memory; }  // on the phone this way read 0 MHz
  bool launched() const { return !follows() && vk.d.chip_memory && vk.d.fp16; }

  void start(double ms) {                                                // follows the work for at least `ms`, unless that takes more than kMarks marks
    const int marks = std::min(kMarks, 64 + static_cast<int>(ms * 40));  // 25 us each at the highest clock and alone on its unit; less often under load
    VkCommandBuffer& c = traces_[marks];
    if (!c) {
      constexpr int kRounds = 1000;
      const int args[2] = {kRounds, marks};
      const Launch l = vk.launch(Kernel("clock", {}, 32), "clock", {notes_}, args, 1);
      const VkCommandBufferAllocateInfo ai = {VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, nullptr, pool_, VK_COMMAND_BUFFER_LEVEL_PRIMARY, 1};
      Vulkan::check(vk.AllocateCommandBuffers(vk.dev, &ai, &c), "command buffer");
      vk.begin(c, false);
      vk.record(c, l);
      vk.end(c);
    }
    std::fill(notes_.host, notes_.host + notes_.size, static_cast<char>(0));
    const VkSubmitInfo si = {VK_STRUCTURE_TYPE_SUBMIT_INFO, nullptr, 0, nullptr, nullptr, 1, &c, 0, nullptr};
    Vulkan::check(vk.QueueSubmit(vk.instruments.queue, 1, &si, done_), "the clock");
  }
  void stop() {
    vk.wait(done_);
    const uint32_t* o = reinterpret_cast<const uint32_t*>(notes_.host);
    trace_.clear();
    for (int m = 1; m < kMarks && o[2 * m]; ++m) {
      const uint32_t cycles = (o[2 * m + 1] - o[2 * m - 1]) & 0xfffff;  // the counter has 20 bits on AMD
      trace_.emplace_back(o[2 * m], cycles / ((o[2 * m] - o[2 * m - 2]) * vk.d.tick_ns) * 1e3);
    }
  }
  double mhz(uint64_t from, uint64_t to) const {  // mean between two timestamps; 0 when the trace does not cover them
    const uint32_t start = static_cast<uint32_t>(from), length = static_cast<uint32_t>(to - from);
    const auto before = [](uint32_t a, uint32_t b) { return b - a < 1u << 31; };
    double sum = 0;
    int n = 0;
    for (const auto& [t, v] : trace_)
      if (t - start <= length) sum += v, ++n;
    if (!n)  // shorter than the distance of two marks: the next one
      for (const auto& [t, v] : trace_)
        if (before(start, t)) return v;
    return n && before(static_cast<uint32_t>(to), trace_.back().first) ? sum / n : 0;
  }

  Launch rate() {
    struct {
      int n, m, w, h;
      float dx, dy;
    } const args = {64, 0, 0, 0, 0, 0};
    return vk.launch("probe_mad16_256", "clock", {a_, a_, Bind::uniform(k_)}, args, kGroups);
  }
  static double mhz_of_rate(double ms) { return kGroups * 256.0 * 64 * 128 * 2 / ms / 1e9 * 1200 / 7.07; }

  Vulkan& vk;

 private:
  static constexpr int kMarks = 1 << 14, kGroups = 384 * 4;
  Buf notes_, a_, k_;
  VkCommandPool pool_ = VK_NULL_HANDLE;
  VkFence done_ = VK_NULL_HANDLE;
  std::map<int, VkCommandBuffer> traces_;
  std::vector<std::pair<uint32_t, double>> trace_;  // {ticks, MHz since the mark before}
};

// A program several times, with the clock beside it
class Sampled {
 public:
  struct Sample {
    double ms, mhz;
  };
  Sampled(Clock& clock, const Program& p, int times, bool every_launch = false)
      : clock_(clock), times_(times), each_(every_launch), launches_(p.size()), all_(clock.vk, with_clock(p), mark_) {}

  std::vector<Sample> run() {  // of each repetition
    if (clock_.follows()) clock_.start(last_);
    const std::vector<double> d = all_.run();
    if (clock_.follows()) clock_.stop();
    last_ = static_cast<double>(all_.ticks.back() - all_.ticks.front()) * clock_.vk.d.tick_ns / 1e6;
    const bool rate = clock_.launched();
    const size_t step = launches_ + rate;
    const auto stamp = [&](size_t l) { return all_.ticks[all_.query[l]]; };
    std::vector<Sample> samples;
    launch.assign(launches_, {0, 0});
    for (int i = 0; i < times_; ++i) {
      const size_t first = i * step + rate;
      double sum = 0;
      for (size_t l = 0; l < launches_; ++l) sum += d[first + l];
      const uint64_t from = first ? stamp(first - 1) : all_.ticks[0];
      const double mhz = rate               ? (Clock::mhz_of_rate(d[first - 1]) + Clock::mhz_of_rate(d[first + launches_])) / 2
                         : clock_.follows() ? clock_.mhz(from, stamp(first + launches_ - 1))
                                            : 0;
      samples.push_back({sum, mhz});
      uint64_t before = from;
      for (size_t l = 0; l < launches_; ++l) {
        launch[l] = {d[first + l], mhz};
        if (each_ && clock_.follows() && all_.query[first + l] > 0) launch[l].mhz = clock_.mhz(before, stamp(first + l)), before = stamp(first + l);
      }
    }
    return samples;
  }
  std::vector<Sample> launch;  // of the last repetition; only the last launch has a time, unless `every_launch`

 private:
  Program with_clock(const Program& p) {
    Program all;
    for (int i = 0; i <= times_; ++i) {
      if (clock_.launched()) all.push_back(clock_.rate()), mark_.push_back(1);
      for (size_t l = 0; i < times_ && l < p.size(); ++l) all.push_back(p[l]), mark_.push_back(l + 1 == p.size() || (each_ && !p[l].parallel));
    }
    return all;
  }
  Clock& clock_;
  int times_;
  bool each_;
  size_t launches_;
  std::vector<char> mark_;
  Stamped all_;
  double last_ = 100;  // ms of the last run, for the length of the next trace
};
