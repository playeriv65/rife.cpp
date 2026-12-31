// The network on the processor of the computer, for those without a GPU that runs it: the same pictures, and the same rules for levels, runs and kept frames as
// the engine for Vulkan (../vulkan/engine.cpp).
#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <exception>
#include <memory>
#include <mutex>
#include <set>
#include <thread>
#include <tuple>

#include "../../core/choice.h"
#include "../../core/failure.h"
#include "../../core/intervals.h"
#include "../../core/level_order.h"
#include "../../core/levels.h"
#include "../engine.h"
#include "../prepared.h"
#include "network.h"
#include "processor.h"

namespace {

using Clock = std::chrono::steady_clock;
constexpr uint64_t kNone = ~uint64_t{0};
constexpr int kMostThreads = 16;  // more wait for each other longer than they help

// Of four cores and more one is left to the player and the system: they have work for every frame too, and all threads wait for the one that they interrupt
int threads_of(int cores) { return std::min(cores < 4 ? cores : cores - 1, kMostThreads); }

double ms_since(Clock::time_point begin) { return std::chrono::duration<double, std::milli>(Clock::now() - begin).count(); }

const cpu::Kernels& kernels_or_refuse() {
  if (const cpu::Kernels* const k = cpu::kernels()) return *k;
  throw Failure(RIFE_NO_DEVICE, cpu::processor().name + ": " + describe_cpu().missing);
}

class CpuEngine : public Engine {
 public:
  CpuEngine(const Model& model, const rife_options& options, const rife_video& video)
      : kernels_(kernels_or_refuse()),
        pool_(threads_of(cpu::processor().cores)),
        weights_(model),
        frames_(pool_, kernels_, video, model),
        given_(video),
        intervals_(options.off, options.realtime, video),
        off_(options.off) {
    if (model.int8) throw Failure(RIFE_BAD_ARGUMENT, "the engine for the processor computes in fp32 only, not with the arithmetic int8");
    const Levels levels(model.levels_for(video.width, video.height));
    for (const Level& l : levels.all) {
      const cpu::Picture size = cpu::picture_of(video, l.lines, options.network_height, model.padding());
      auto it = std::find_if(sized_.begin(), sized_.end(), [&](const auto& s) { return s->size == size; });
      if (it == sized_.end()) it = sized_.insert(it, std::unique_ptr<Sized>(new Sized{size, nullptr}));
      speeds_.push_back({it->get(), l.block});
    }
    std::fill(std::begin(held_), std::end(held_), kNone);
    requests_ = std::make_unique<LevelOrder>(static_cast<int>(speeds_.size()));
    if (!options.realtime) return;
    choice_ = std::make_unique<LevelChoice>(std::vector<double>(speeds_.size()), levels.automatic);
    timing_ = std::thread([this] { time_levels(); });
  }
  ~CpuEngine() override {
    end();
    if (timing_.joinable()) timing_.join();
  }
  CpuEngine(const CpuEngine&) = delete;
  CpuEngine& operator=(const CpuEngine&) = delete;

  double interpolate(const rife_frame& given_a, const rife_frame& given_b, float t, int level, int outputs, const rife_output& out,
                     const Beside* beside) override {
    const rife_frame a = prepared_.as_given(given_a), b = prepared_.as_given(given_b);
    if (a.buffer || b.buffer || out.buffer)
      throw Failure(RIFE_BAD_ARGUMENT, "the engine for the processor takes frames in the memory of the computer only, no buffers");
    if (beside) throw Failure(RIFE_BAD_ARGUMENT, "the picture in two halves is only made with Vulkan");
    if (!requests_->any()) request(level, {});
    const double ms = compute(a, b, t, level, outputs, &out);
    if (choice_) {
      const std::lock_guard<std::mutex> lock(choice_mutex_);
      if (choice_->is_ready(level)) choice_->add(level, a.id, b.id, ms, Clock::now());
    }
    return ms;
  }
  void prepare(const rife_frame& f, int) override {
    HostCopy& copy = prepared_.add(f.id);
    try {
      copy.take(given_, f, copies_);
    } catch (...) {
      prepared_.release(f.id);
      throw;
    }
  }
  void release(uint64_t id) override { prepared_.release(id); }
  double pass(const rife_frame& given, const rife_output& out) override {
    const rife_frame a = prepared_.as_given(given);
    if (a.buffer || out.buffer) throw Failure(RIFE_BAD_ARGUMENT, "the engine for the processor takes frames in the memory of the computer only, no buffers");
    const Turn turn(*this, a.id, 0);
    const Clock::time_point begin = Clock::now();
    frames_.pass(a, out);
    return ms_since(begin);
  }
  rife_change compare(const rife_frame& given_a, const rife_frame& given_b) override {
    const rife_frame a = prepared_.as_given(given_a), b = prepared_.as_given(given_b);
    if (a.buffer || b.buffer) throw Failure(RIFE_BAD_ARGUMENT, "the engine for the processor takes frames in the memory of the computer only, no buffers");
    const Turn turn(*this, a.id, 0);
    return ::compare(frames_.cells(a), frames_.cells(b));
  }

  // There is nothing to compile: a level is ready when it is asked for. For playback it is timed first
  bool ready(int level) override {
    if (!choice_) return true;
    {
      const std::lock_guard<std::mutex> lock(choice_mutex_);
      if (choice_->is_ready(level)) return true;
      if (broken_) std::rethrow_exception(broken_);
    }
    request(level, {});
    return false;
  }
  Kernels kernels(int) const override { return {0, 0}; }
  double milliseconds(int level) const override {
    const std::lock_guard<std::mutex> lock(choice_mutex_);
    return choice_ ? choice_->milliseconds(level) : 0;
  }
  int pick(double most, int best) override {
    if (!choice_) return best;
    std::vector<int> some;
    int level = 0;
    {
      const std::lock_guard<std::mutex> lock(choice_mutex_);
      level = choice_->pick(most, best, Clock::now()), some = choice_->up_to(best), best = some.back();
      while (!some.empty() && choice_->is_ready(some.back())) some.pop_back();
      if (level < 0 && broken_) return best;  // whoever computes with it gets the reason
    }
    if (!some.empty() && (some.back() == best || level < 0)) request(some.back(), some);  // or those that are ready are too slow
    return level;
  }
  bool stop() override { return end(), false; }
  void set_gap(float) override {}  // whoever draws does it on the GPU, which is free
  std::vector<float> stages(int level, uint64_t a) override {
    const Turn turn(*this, a, 0);
    const int slot = static_cast<int>(std::find(std::begin(held_), std::end(held_), a) - std::begin(held_));
    const Speed& speed = speeds_[level];
    return slot == cpu::Frames::kSlots || !speed.sized->network ? std::vector<float>() : speed.sized->network->stages(slot);
  }

 private:
  struct Sized {  // the network for one size of its picture, made when a level first needs it
    cpu::Picture size;
    std::unique_ptr<cpu::Network> network;
    uint64_t encoded[cpu::Frames::kSlots] = {kNone, kNone, kNone};  // the frames whose features are in the slots
  };
  struct Speed {
    Sized* sized;
    int block;
  };

  // One call computes at a time, with all threads. Of those that wait the one for the earliest frame goes first: the threads of a player come in any order, and
  // out of order the frames would be encoded again and again
  class Turn {
   public:
    Turn(CpuEngine& engine, uint64_t frame, float t) : e_(engine) {
      std::unique_lock<std::mutex> lock(e_.turn_mutex_);
      const auto me = e_.waiting_.insert({frame, t});
      e_.turn_change_.wait(lock, [&] { return !e_.busy_ && me == e_.waiting_.begin(); });
      e_.waiting_.erase(me), e_.busy_ = true;
    }
    ~Turn() {
      {
        const std::lock_guard<std::mutex> lock(e_.turn_mutex_);
        e_.busy_ = false;
      }
      e_.turn_change_.notify_all();
    }
    Turn(const Turn&) = delete;
    Turn& operator=(const Turn&) = delete;

   private:
    CpuEngine& e_;
  };

  // The slot that holds the frame, or the one that was not needed for the longest time. keep: that of the other frame
  int place(const rife_frame& f, int keep) {
    int slot = -1;
    for (int s = 0; s < cpu::Frames::kSlots; ++s)
      if (held_[s] == f.id) slot = s;
    if (slot < 0) {
      for (int s = 0; s < cpu::Frames::kSlots; ++s)
        if (s != keep && (slot < 0 || used_[s] < used_[slot])) slot = s;
      frames_.take(slot, f);
      held_[slot] = f.id;
      for (const auto& s : sized_) s->encoded[slot] = kNone;
    }
    used_[slot] = calls_;
    return slot;
  }

  // out: null to know only how long it takes. Returns ms
  double compute(const rife_frame& a, const rife_frame& b, float t, int level, int outputs, const rife_output* out) {
    const Turn turn(*this, a.id, t);
    const Clock::time_point begin = Clock::now();
    const Speed& speed = speeds_[level];
    std::unique_ptr<cpu::Network>& network = speed.sized->network;
    if (!network) network = std::make_unique<cpu::Network>(pool_, kernels_, weights_, frames_, speed.sized->size, off_);
    ++calls_;
    const rife_frame* const pair[2] = {&a, &b};
    int slots[2] = {-1, -1};
    // Of a pair the one that is kept goes first, so that the other one does not push it out
    const int first = a.id != b.id && std::find(std::begin(held_), std::end(held_), b.id) != std::end(held_) ? 1 : 0;
    for (const int i : {first, 1 - first}) {
      const int slot = slots[i] = place(*pair[i], slots[1 - i]);
      if (uint64_t& encoded = speed.sized->encoded[slot]; encoded != pair[i]->id) network->encode(slot, pair[i]->full_range != 0), encoded = pair[i]->id;
    }
    const auto flow = [&](float at) {
      const Run wanted = {speed.sized, speed.block, a.id, b.id, at};
      if (wanted != run_) motion_ = network->flow_at(slots[0], slots[1], at, speed.block);
      run_ = wanted;
    };
    if (!out) {
      flow(cpu::Network::kMiddle);
    } else {
      const bool alone = intervals_.alone(a.id, b.id, t, outputs);
      flow(alone ? t : cpu::Network::kMiddle);
      if (intervals_.moved(a.id, b.id, motion_) && !alone) flow(t);  // so much that every output needs a run of its own
    }
    frames_.output(slots[0], slots[1], network->shown(t), a.chroma_location, out ? *out : unseen_output());
    return ms_since(begin);
  }

  // ------------------------------------------------------------------------------------------------ for playback: a thread that times levels

  void end() {
    {
      const std::lock_guard<std::mutex> lock(stop_mutex_);
      stopped_ = true;
    }
    stop_change_.notify_all();
  }
  void request(int level, const std::vector<int>& behind) {
    for (const int l : behind) requests_->ask_behind(l);
    requests_->ask(level);
    {
      const std::lock_guard<std::mutex> lock(stop_mutex_);
      requested_ = true;
    }
    stop_change_.notify_all();
  }
  void time_levels() {
    try {
      for (;;) {
        const int level = requests_->next([&](int l) {
          const std::lock_guard<std::mutex> lock(choice_mutex_);
          return !choice_->is_ready(l);
        });
        {
          std::unique_lock<std::mutex> lock(stop_mutex_);
          if (level == LevelOrder::kNone) stop_change_.wait(lock, [&] { return stopped_ || requested_; });
          requested_ = false;
          if (stopped_) return;
        }
        if (level == LevelOrder::kNone) continue;
        const double ms = time_alone(level);
        const std::lock_guard<std::mutex> lock(choice_mutex_);
        choice_->ready(level, std::max(ms, 1e-3));
      }
    } catch (...) {
      const std::lock_guard<std::mutex> lock(choice_mutex_);
      broken_ = std::current_exception();
    }
  }
  // Milliseconds of a new frame when nothing is shared, from grey pictures: the shorter of two runs behind one that makes the maps
  double time_alone(int level) {
    double ms = 1e9;
    for (int run = 0; run < 3; ++run) {
      rife_frame a = grey(), b = grey();
      a.id = --unseen_id_, b.id = --unseen_id_;
      const double now = compute(a, b, cpu::Network::kMiddle, level, 0, nullptr);
      if (run) ms = std::min(ms, now);
    }
    return ms;
  }
  struct Layout {
    ptrdiff_t stride[3];
    size_t bytes;
  };
  Layout layout() const {  // of a frame that is given; one that comes back is no larger
    const int w = given_.given_width ? given_.given_width : given_.width, h = given_.given_width ? given_.given_height : given_.height;
    const ptrdiff_t row = static_cast<ptrdiff_t>(w) * (given_.bits == 32 ? 4 : given_.bits > 8 ? 2 : 1) * Samples(given_).of_a_pixel;
    return {{row, row, row}, static_cast<size_t>(row) * h};
  }
  rife_frame grey() {
    const Layout l = layout();
    if (grey_.empty()) grey_.assign(l.bytes, 64);
    rife_frame f = {};
    for (int i = 0; i < 3; ++i) f.plane[i] = grey_.data(), f.stride[i] = l.stride[i];
    return f;
  }
  const rife_output& unseen_output() {
    const Layout l = layout();
    if (unseen_[0].empty())
      for (int i = 0; i < 3; ++i) unseen_[i].resize(l.bytes), unseen_out_.plane[i] = unseen_[i].data(), unseen_out_.stride[i] = l.stride[i];
    return unseen_out_;
  }

  Copies copies_;
  Prepared<HostCopy> prepared_;
  const cpu::Kernels& kernels_;
  cpu::Pool pool_;
  cpu::Weights weights_;
  cpu::Frames frames_;
  const rife_video given_;
  Intervals intervals_;
  const int off_;
  std::vector<std::unique_ptr<Sized>> sized_;
  std::vector<Speed> speeds_;                                            // of the levels
  using Run = std::tuple<const Sized*, int, uint64_t, uint64_t, float>;  // of a network: its last block, both frames, the time
  Run run_;                                                              // whose flow and mask are still there
  double motion_ = 0;
  uint64_t held_[cpu::Frames::kSlots], used_[cpu::Frames::kSlots] = {}, calls_ = 0;

  std::mutex turn_mutex_;
  std::condition_variable turn_change_;
  std::multiset<std::pair<uint64_t, float>> waiting_;
  bool busy_ = false;

  mutable std::mutex choice_mutex_;
  std::unique_ptr<LevelChoice> choice_;  // with options.realtime
  std::exception_ptr broken_;            // why no level can be timed
  std::unique_ptr<LevelOrder> requests_;
  std::mutex stop_mutex_;
  std::condition_variable stop_change_;
  bool stopped_ = false, requested_ = false;
  std::vector<char> grey_, unseen_[3];
  rife_output unseen_out_ = {};
  uint64_t unseen_id_ = kNone;
  std::thread timing_;
};

}  // namespace

std::unique_ptr<Engine> open_cpu(const Model& model, const rife_options& options, const rife_video& video) {
  return std::make_unique<CpuEngine>(model, options, video);
}

const Engine::Gpu& describe_cpu() {
  static const Engine::Gpu one = [] {
    const cpu::Processor& p = cpu::processor();
    Engine::Gpu g = {};
    g.name = p.name, g.id = "cpu", g.driver = "none", g.kernels = {p.avx2 ? "avx2" : p.neon ? "neon" : "none"}, g.kind = "cpu", g.memory = p.memory;
    if (!p.x86 && !p.neon)
      g.missing =
          "the engine for the processor is written for x86-64, for ARM with 64 bits under Linux, Windows and Android, and for ARM with 32 bits and NEON with "
          "VFPv4 under Android";
    else if (p.x86 && !p.avx2)
      g.missing = "lacks AVX2 with FMA, which Intel's processors have from Haswell (2013) on, but for most Pentium and Celeron, and AMD's from Zen on";
    if (p.x86) g.features = {{"avx2", "vectors of 256 bits", "AVX2, FMA, F16C", "", p.avx2, RIFE_NEEDED}};
    g.features.push_back({"cores", "cores", "", std::to_string(p.cores), true, RIFE_USED});
    return g;
  }();
  return one;
}
