// The network with Vulkan: frames of the host in and out, one submission per output frame when the GPU works alone without gaps.
#include "../engine.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <functional>
#include <initializer_list>
#include <memory>
#include <mutex>
#include <numeric>
#include <set>
#include <thread>
#include <tuple>
#include <utility>
#ifdef _WIN32
#include <windows.h>
#undef CreateSemaphore  // a function of Vulkan has this name too
#endif

#include "../../core/check.h"
#include "../../core/choice.h"
#include "../../core/compare.h"
#include "../../core/failure.h"
#include "../../core/intervals.h"
#include "../../core/level_order.h"
#include "../../core/levels.h"
#include "../copies.h"
#include "../prepared.h"
#include "network.h"
#include "recorded_frame.h"
#ifdef RIFE_OPPONENTS
#include "opponents.h"
#endif
#ifdef __ANDROID__
#include "android.h"
#elif !defined(RIFE_CUDA) && !defined(RIFE_METAL)
#include "cuda_memory.h"
#include "shared.h"
#define RIFE_SHARED_FRAMES
#endif
#ifdef RIFE_HEXAGON
#include <future>

#include "hexagon/filters.h"
#include "hexagon/network.h"
#endif

namespace {

constexpr uint64_t kNone = ~uint64_t{0};
using Clock = std::chrono::steady_clock;

class Sleeper {
 public:
#ifdef _WIN32
  // A timer that keeps to half a millisecond; the usual one is up to 15 ms late
  Sleeper() : timer_(CreateWaitableTimerExW(nullptr, nullptr, CREATE_WAITABLE_TIMER_HIGH_RESOLUTION, TIMER_ALL_ACCESS)) {}
  ~Sleeper() {
    if (timer_) CloseHandle(timer_);
  }
  Sleeper(const Sleeper&) = delete;
  Sleeper& operator=(const Sleeper&) = delete;
  void until(Clock::time_point t) {
    LARGE_INTEGER due;  // in steps of 100 ns; negative: from now on
    due.QuadPart = std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - t).count() / 100;
    if (due.QuadPart >= 0) return;
    if (!timer_ || !SetWaitableTimer(timer_, &due, 0, nullptr, nullptr, FALSE) || WaitForSingleObject(timer_, INFINITE) != WAIT_OBJECT_0)
      std::this_thread::sleep_until(t);
  }

 private:
  HANDLE timer_;
#else
  void until(Clock::time_point t) { std::this_thread::sleep_until(t); }
#endif
};

}  // namespace

class VulkanEngine : public Engine {
 public:
  VulkanEngine(const Model& model, const rife_options& options, const rife_video& video, const std::string& kernels, bool dsp, const Cuts& cuts);
  ~VulkanEngine() override;
  double interpolate(const rife_frame& a, const rife_frame& b, float t, int level, int outputs, const rife_output& out, const Beside* beside) override;
  void benchmark_frame(int level) override;
  void prepare(const rife_frame& f, int level) override;
  void release(uint64_t id) override;
#ifdef RIFE_SHARED_FRAMES
  rife_memory* import(const rife_memory_info& info) override;
  void free(rife_memory* memory) override;
  bool owns(const rife_memory* memory) const override;
#endif
  double pass(const rife_frame& a, const rife_output& out) override;
  rife_change compare(const rife_frame& a, const rife_frame& b) override;
  bool ready(int level) override;
  Kernels kernels(int level) const override;
  double milliseconds(int level) const override;
  int pick(double most, int best) override;
  bool with_dsp() const override;
#ifdef RIFE_HEXAGON
  void before_gpu_alone(std::function<void()>&& check) override;
  bool used_dsp() const override;
  void prepare_check(int level, float time) override;
#endif
  bool stop() override;
  void set_gap(float gap) override;
  std::vector<float> stages(int level, uint64_t a) override;

 private:
  struct State;
  std::unique_ptr<State> state_;
  std::unique_ptr<RecordedFrame> benchmark_;
  int benchmark_level_ = -1;
};

struct VulkanEngine::State {
  struct Job {  // what one call needs of its own, so that a call can copy while another one computes
    Buf in[2], out, motion, cells;
    std::vector<VkCommandBuffer> pieces;  // separated by gaps or DSP calls
    // With Device::copies_beside: `in` and `out` once more in the memory of the GPU, made when they are first needed, and what brings one to the other
    Buf near_in[2], near_out;
    VkCommandBuffer bring[2] = {}, fetch = VK_NULL_HANDLE;
    VkSemaphore arrived[2] = {}, made = VK_NULL_HANDLE;
    VkFence done = VK_NULL_HANDLE;
    VkQueryPool times;
    bool busy = false;
    int number = 0;
  };
  // A frame that was given ahead. Its samples lie in job.in[0]; the job is that of its own upload
  struct Ahead {
    Job job;
    rife_frame frame = {};  // without the planes, which were the caller's
    bool runs = false;      // the upload was submitted, and nobody has waited for it
  };
  static constexpr int kJobs = 3;
  static constexpr uint32_t kStamps = 512;
  using Turn = std::pair<uint64_t, float>;  // number of the first frame, time

  State(const Model& model, const rife_options& options, const rife_video& v, const std::string& kernels, bool with_dsp, const Cuts& cuts);
  ~State();
  Job& take(Turn turn);
  void give_back(Job& job);
  struct GiveBack {
    State& s;
    Job& job;
    ~GiveBack() { s.give_back(job); }
  };
  int slot_of(uint64_t id, int keep, bool& is_new);
  void write(char* to, const rife_frame& f);
  // The fences of memory that other programs share. Before a call takes anything, so that one that waits in vain leaves nothing behind
#ifdef RIFE_SHARED_FRAMES
  void wait_for(std::initializer_list<const rife_shared*> uses) {
    for (const rife_shared* const use : uses)
      if (use) shared.wait(*use);
  }
  void signal(const Job& job, const rife_output& out) {
    if (out.shared) shared.deliver(job.number, *out.shared);
  }
  // Before the GPU gets what was recorded: waits for the copies of frames that have begun meanwhile
  void arrive(const Job& job) { shared.arrive(job.number), cuda.finish(); }
#else
  void arrive(const Job&) {}
  void wait_for(std::initializer_list<const rife_shared*>) {}
  void signal(const Job&, const rife_output&) {}
#endif
  void prepare(Ahead& its, const rife_frame& f, int level);
  Prepared<Ahead> ahead;
  class Recording;
  int place(Recording& work, int i, const rife_frame& f, int keep);
  void deliver(Recording& work, const rife_output& out, int slot, const rife_frame& f);  // f: the frame with its colours, in this slot
  bool full_range(const rife_frame& f, [[maybe_unused]] int slot) const {
#ifdef __ANDROID__
    if (f.buffer && !frames.samples) return system->full_range(slot);  // the buffer says it
#endif
    return f.full_range != 0;
  }
  void submit(Recording& work);
  struct Unsent {  // with `order`: what a recording was to leave there is not there if the GPU never gets it, because something failed
    State& s;
    const Recording& work;
    ~Unsent();
  };
  void submit_pieces(Recording& work, std::unique_lock<std::mutex>& lock);
  double run_and_wait(Recording& work, std::unique_lock<std::mutex>& lock, const std::function<void()>& meanwhile = {});
  template <class F>
  void each_plane(const rife_output& out, const F& f) const;
  void hand_over(const Job& job, const rife_output& out);
  // Of a pair the one that is kept goes first, so that the other one does not push it out
  int first_of(const rife_frame& a, const rife_frame& b) const {
    return a.id != b.id && std::find(std::begin(held), std::end(held), b.id) != std::end(held) ? 1 : 0;
  }
  double compute(Job& job, const rife_frame& a, const rife_frame& b, float t, int level, int outputs, bool& again, const rife_output& out,
                 const Beside* beside);
#ifdef RIFE_OPPONENTS
  void compute_beside(Recording& work, const int slots[2], const rife_frame& a, const rife_frame& b, float t, const Beside& beside);
  std::unique_ptr<Opponents> opponents;  // made when a picture first has two halves
#endif

  std::unique_ptr<Network> make_network(Size picture);

  Copies copies;
  Vulkan vk;
  Frames frames;
  PackedWeights weights;
#ifdef __ANDROID__
  SystemBuffers& system_buffers() {
    static_assert(SystemBuffers::kJobs == kJobs);
    if (!system) system = std::make_unique<SystemBuffers>(vk, frames);
    return *system;
  }
  std::unique_ptr<SystemBuffers> system;  // made when a frame comes in one
#endif
#ifdef RIFE_SHARED_FRAMES
  static_assert(SharedFrames::kJobs == kJobs && CudaMemory::kJobs == kJobs);
  SharedFrames shared{vk, frames};
  CudaMemory cuda{vk};
  bool of_cuda(const void* memory, ptrdiff_t stride) { return cuda.has(memory, stride); }
  const Buf& take_from_cuda(int job, int which, const rife_frame& f);
#else
  static bool of_cuda(const void*, ptrdiff_t) { return false; }
#endif
#ifdef RIFE_HEXAGON
  std::unique_ptr<Hexagon> dsp;
  std::function<void()> check_gpu;
  std::atomic<bool> last_dsp{true};
  std::vector<Size> on_dsp;  // the pictures that it has room for; the GPU does the others alone
#elif defined(RIFE_EMULATED)
  bool dsp = false;
#endif
  struct Sized {  // the network for one size of its picture, made when a level first needs it
    Size size;
    std::unique_ptr<Network> network;
#ifdef RIFE_HEXAGON
    Sized* gpu = nullptr;  // same size, computed by the GPU alone
#endif
    uint64_t encoded[Frames::kSlots] = {kNone, kNone, kNone};  // the frames whose features are in the slots
  };
  std::vector<std::unique_ptr<Sized>> networks;
  struct Speed {
    Sized* sized;
    int block;
    std::vector<const Pipe*> kernels = {};  // once its launches are made
    std::atomic<bool> made{false};          // they are
#ifdef RIFE_HEXAGON
    bool compare = false;
#endif
    Speed(Sized* s, int b) : sized(s), block(b) {}
  };
  std::deque<Speed> speeds;  // of the levels
  void make(Speed& speed, bool behind, float check_time = 0);
#ifdef RIFE_HEXAGON
  void choose(Speed& speed, Job& job, const rife_frame& a, const rife_frame& b);
#endif
  bool compiled(const Speed& speed) const;
  using Run = std::tuple<const Sized*, int, uint64_t, uint64_t, float>;  // of a network: its last block, both frames, the time
  Run run;                                                               // whose flow and mask are still there
  Intervals intervals;
  const bool realtime;
  const int off;

  std::mutex order;  // of the submissions: the frames in the slots change with them
  uint64_t held[Frames::kSlots];
  uint64_t used[Frames::kSlots] = {};  // when, in calls
  Cells cells[Frames::kSlots];         // of the frames `cells_of`
  uint64_t cells_of[Frames::kSlots];
  uint64_t calls = 0;

  // The pieces of a call are submitted without `order`, but the calls keep it: each has a turn, and one without a gap goes when no other has pieces left
  std::atomic<float> gap{0};  // rife_set_gap
  std::mutex turn_mutex;
  std::condition_variable turn_change;
  uint64_t turn = 0, next_turn = 0;  // of calls in pieces: whose pieces are submitted now, and the first one that nobody has yet
  Clock::time_point last_end;        // of a call that waited for the GPU; with `order`
  Clock::time_point quiet_until;     // the end of the last gap. Belongs to the call whose turn it is, like the sleeper
  Sleeper sleeper;

  std::mutex jobs_mutex;
  std::condition_variable jobs_change;
  std::multiset<Turn> waiting;
  Job jobs[kJobs];

  std::mutex choice_mutex;
  std::unique_ptr<LevelChoice> choice;  // with options.realtime

  // With options.realtime a thread makes the levels ready: first one that somebody asks for, then the others, and times each of them
  void prepare_levels();
  bool step();
  double time_alone(int level);
  void rest(std::chrono::duration<double, std::milli> ms);
  bool ends();                // whether it is `stopped`
  std::exception_ptr broken;  // why no level can be made ready; with `choice_mutex`
  std::vector<char> grey, unseen;
  uint64_t unseen_id = kNone;
  double reference_ms = 0;  // of the level that was timed first
  int reference = -1;       // which one
  std::unique_ptr<LevelOrder> requests;
  std::atomic<bool> prepared{true};         // the thread has nothing to do
  bool stopped = false, requested = false;  // with `stop_mutex`
  void request(int level, const std::vector<int>& behind);
  std::mutex stop_mutex;
  std::condition_variable stop_change;
  std::thread preparing;
};

VulkanEngine::State::State(const Model& model, const rife_options& options, const rife_video& v, const std::string& kernels, bool with_dsp, const Cuts& cuts)
    : vk(options.gpu, options.cache ? options.cache : "", false, kernels),
      frames(vk, v, model.filter),
      weights(vk, model),
      intervals(options.off, options.realtime, v),
      realtime(options.realtime),
      off(options.off) {
  vk.d.cuts = cuts;
  std::fill(std::begin(held), std::end(held), kNone), std::fill(std::begin(cells_of), std::end(cells_of), kNone);
#ifdef __ANDROID__
  if (options.gpu_megahertz > 0) vk.ask_for_clock(options.gpu_megahertz);
#endif
#if defined(RIFE_CUDA) || defined(RIFE_METAL)
  if (model.int8) vk.refuse("models with the arithmetic int8 need the backend vulkan");
#endif
  if (const Device& d = vk.d; model.int8 && !(d.bytes && d.integers && d.fused_encoder()))
    vk.refuse("the arithmetic int8 needs the matrix step 16 x 16 x 16 on fp16 and on 8-bit integers");
  const Levels levels(model.levels_for(v.width, v.height));
#ifdef RIFE_HEXAGON
  if (with_dsp) {
    try {
      auto filters = std::async(std::launch::async, [&model] { return hexagon_filters(model); });
      dsp = std::make_unique<Hexagon>();
      size_t bytes = 0;
      for (const int l : levels.automatic) {  // it has not much memory
        const Size size = picture_size(v, levels.all[l].lines, options.network_height, model.padding());
        if (std::find(on_dsp.begin(), on_dsp.end(), size) == on_dsp.end() && HexagonNetwork::fits(*dsp, model, size))
          on_dsp.push_back(size), bytes += HexagonNetwork::memory(model, size);
      }
      if (bytes)
        HexagonNetwork::share(vk, *dsp, bytes, filters.get());
      else
        dsp.reset();
    } catch (const std::exception& e) {
      throw DspFailure(e.what());
    }
    if (dsp && !vk.staged() && use_semaphore(options.npu_wait)) vk.make_dsp_timeline();
  }
#elif defined(RIFE_EMULATED)
  dsp = with_dsp;
#else
  (void)with_dsp;
#endif
  for (const Level& l : levels.all) {
    const Size size = picture_size(v, l.lines, options.network_height, model.padding());
    auto it = std::find_if(networks.begin(), networks.end(), [&](const auto& n) { return n->size == size; });
    if (it == networks.end()) {
      networks.push_back(std::unique_ptr<Sized>(new Sized{size, nullptr}));
      it = networks.end() - 1;
    }
    speeds.emplace_back(it->get(), l.block);
  }
  for (int i = 0; i < kJobs; ++i) {
    Job& j = jobs[i];
    j.number = i;
    for (Buf& b : j.in) b = vk.buffer(frames.bytes, true);
    j.out = vk.buffer(frames.samples ? frames.output_bytes : frames.words * 4, true), j.motion = vk.buffer(frames.motion.size, true);
    j.done = vk.fence(), j.times = vk.timestamps(kStamps);
  }
  requests = std::make_unique<LevelOrder>(static_cast<int>(speeds.size()));
  if (!realtime) return;
  choice = std::make_unique<LevelChoice>(std::vector<double>(speeds.size()), levels.automatic);
  preparing = std::thread([this] { prepare_levels(); });
}

VulkanEngine::State::~State() {
  {
    const std::lock_guard<std::mutex> lock(stop_mutex);
    stopped = true;
  }
  stop_change.notify_all();
  vk.stop();
  if (preparing.joinable()) preparing.join();
}

// The launches of a level, and with them the order to compile its kernels. With `order`
void VulkanEngine::State::make(Speed& speed, bool behind, [[maybe_unused]] float check_time) {
  struct Behind {
    Vulkan& vk;
    ~Behind() { vk.behind = false; }
  } const reset{vk};
  vk.behind = behind;
  if (speed.made) {
    if (!behind)
      for (const Pipe* const p : speed.kernels) vk.hurry(*p);
    return;
  }
  if (!speed.sized->network) speed.sized->network = make_network(speed.sized->size);
#ifdef RIFE_HEXAGON
  // A staged level times both networks. With shared buffers only sizes outside the DSP need the GPU alone.
  if (check_gpu && (vk.staged() || speed.sized->network->only_gpu())) {
    check_gpu();
    check_gpu = {};
  }
#endif
  Program all = frames.prepare(0);
  const auto add = [&](const Program& p) { all.insert(all.end(), p.begin(), p.end()); };
  if (frames.samples) add(frames.unpack(0, frames.host_bytes, frames.packed)), add(frames.pack(frames.host_bytes, frames.packed_output));
  if (frames.scaled()) add(frames.scale(0, 0));
  if (realtime) add(frames.shrink(0, 0));
#ifdef RIFE_HEXAGON
  if (check_time > 0) {
    // Queue just the checked output variant.
    Network& n = *speed.sized->network;
    const float at = off & RIFE_SHARED_RUN ? check_time : Network::kMiddle;
    add(n.Network::encode(0, false, 0));
    add(n.Network::flow_at(0, 1, at, speed.block));
    add(n.output(0, 1, check_time, at, speed.block, 0));
  } else
#endif
  {
    add(speed.sized->network->every_kernel(speed.block));
#ifdef RIFE_HEXAGON
    if (vk.staged() && !speed.sized->network->only_gpu()) {
      Sized*& gpu = speed.sized->gpu;
      if (!gpu) {
        const Size size = speed.sized->size;
        networks.push_back(std::unique_ptr<Sized>(new Sized{size, std::make_unique<Network>(vk, weights, frames, size, off)}));
        gpu = networks.back().get();
      }
      add(gpu->network->every_kernel(speed.block));
      speed.compare = true;
    }
#endif
  }
  std::set<const Pipe*> kernels;
  for (const Launch& l : all)
    if (l.pipe) kernels.insert(l.pipe);
  speed.kernels.assign(kernels.begin(), kernels.end()), speed.made = true;
}

bool VulkanEngine::State::compiled(const Speed& speed) const {
  return speed.made && std::all_of(speed.kernels.begin(), speed.kernels.end(), [](const Pipe* p) { return Vulkan::compiled(*p); });
}

std::unique_ptr<Network> VulkanEngine::State::make_network(Size picture) {
#ifdef RIFE_HEXAGON
  if (std::find(on_dsp.begin(), on_dsp.end(), picture) != on_dsp.end()) {
    struct Sharing {
      Vulkan& vk;
      explicit Sharing(Vulkan& v) : vk(v) { vk.sharing = true; }
      ~Sharing() { vk.sharing = false; }
    } const sharing(vk);
    try {
      return std::make_unique<HexagonNetwork>(vk, *dsp, weights, frames, picture, off);
    } catch (const std::exception& e) {
      dsp->lose(e.what());
      dsp->require();
    }
  }
#endif
  return std::make_unique<Network>(vk, weights, frames, picture, off);
}

// The slot that holds the frame, or the one that was not needed for the longest time, of a pair the earlier frame
int VulkanEngine::State::slot_of(uint64_t id, int keep, bool& is_new) {
  int slot = -1;
  for (int s = 0; s < Frames::kSlots; ++s)
    if (held[s] == id) slot = s;
  is_new = slot < 0;
  for (int s = 0; is_new && s < Frames::kSlots; ++s)
    if (s != keep && (slot < 0 || std::pair(used[s], held[s]) < std::pair(used[slot], held[slot]))) slot = s;
  held[slot] = id, used[slot] = calls;
  return slot;
}

// Waits for a free job. Of the calls that wait, the one for the earliest frame goes first: the threads of a player come in any order, and out of order the
// frames would be copied and encoded again and again
VulkanEngine::State::Job& VulkanEngine::State::take(Turn turn) {
  std::unique_lock<std::mutex> lock(jobs_mutex);
  const auto me = waiting.insert(turn);
  Job* job = nullptr;
  jobs_change.wait(lock, [&] {
    if (me != waiting.begin()) return false;
    for (Job& j : jobs)
      if (!j.busy) job = &j;
    return job != nullptr;
  });
  waiting.erase(me);
  job->busy = true;
  jobs_change.notify_all();
  return *job;
}

void VulkanEngine::State::give_back(Job& job) {
  const std::lock_guard<std::mutex> lock(jobs_mutex);
  job.busy = false;
  jobs_change.notify_all();
}

VulkanEngine::VulkanEngine(const Model& model, const rife_options& options, const rife_video& video, const std::string& kernels, bool dsp, const Cuts& cuts)
    : state_(new State(model, options, video, kernels, dsp, cuts)) {}

VulkanEngine::~VulkanEngine() = default;

std::unique_ptr<Engine> Engine::open(const Model& model, const rife_options& options, const rife_video& video, const std::string& kernels, bool dsp,
                                     const Cuts& cuts) {
#ifdef RIFE_EMULATED
  // The stand-in for the DSP must not use the GPU's faulty matrix kernels.
  if (dsp) return std::make_unique<VulkanEngine>(model, options, video, kPlain, true, cuts);
#endif
  return std::make_unique<VulkanEngine>(model, options, video, kernels, dsp, cuts);
}

#ifdef RIFE_HEXAGON
void VulkanEngine::before_gpu_alone(std::function<void()>&& check) {
  const std::lock_guard<std::mutex> lock(state_->order);
  state_->check_gpu = std::move(check);
}

bool VulkanEngine::used_dsp() const { return with_dsp() && state_->last_dsp; }
void VulkanEngine::prepare_check(int level, float time) { state_->make(state_->speeds[level], false, time); }
#endif

bool VulkanEngine::with_dsp() const {
#ifdef RIFE_HEXAGON
  return state_->dsp != nullptr;
#elif defined(RIFE_EMULATED)
  return state_->dsp;
#else
  return false;
#endif
}

bool VulkanEngine::stop() {
  {
    const std::lock_guard<std::mutex> lock(state_->stop_mutex);
    state_->stopped = true;
  }
  state_->stop_change.notify_all();
  const bool compiling = state_->vk.stop() > 0;
  return compiling || !state_->prepared;
}

void VulkanEngine::State::rest(std::chrono::duration<double, std::milli> ms) {
  std::unique_lock<std::mutex> lock(stop_mutex);
  stop_change.wait_for(lock, ms, [&] { return stopped; });
}

void VulkanEngine::State::prepare_levels() {
  try {
    while (step()) {
    }
  } catch (...) {
    const std::lock_guard<std::mutex> lock(choice_mutex);
    broken = std::current_exception();
  }
  prepared = true;
}

bool VulkanEngine::State::ends() {
  const std::lock_guard<std::mutex> lock(stop_mutex);
  return stopped;
}

// A level is made ready next, and others after it
void VulkanEngine::State::request(int level, const std::vector<int>& behind) {
  for (const int l : behind) requests->ask_behind(l);
  requests->ask(level);
  {
    const std::lock_guard<std::mutex> lock(stop_mutex);
    requested = true;
  }
  stop_change.notify_all();
}

// Does the next thing; false at the end
bool VulkanEngine::State::step() {
  if (ends()) return false;
  const auto is_ready = [&](int l) {
    const std::lock_guard<std::mutex> lock(choice_mutex);
    return choice->is_ready(l);
  };
  const auto unready = [&](int l) { return !is_ready(l); };
  constexpr std::chrono::milliseconds kSoon(3);
  const int first = requests->next(unready);
  prepared = first == LevelOrder::kNone;
  if (prepared) {
    std::unique_lock<std::mutex> lock(stop_mutex);
    stop_change.wait(lock, [&] { return stopped || requested; });
    requested = false;
    return true;
  }
  if (requests->asked(first) && !compiled(speeds[first])) {
    const std::lock_guard<std::mutex> lock(order);
    make(speeds[first], false);
  }
  if (const int l = requests->next([&](int k) { return unready(k) && compiled(speeds[k]); }); l >= 0) {
    const double ms = time_alone(l);
    const std::lock_guard<std::mutex> lock(choice_mutex);
    choice->ready(l, std::max(ms, 1e-3));
    return true;
  }
  if (const int l = requests->next([&](int k) { return unready(k) && !speeds[k].made; }); l >= 0) {  // while the others are compiled
    const std::lock_guard<std::mutex> lock(order);
    make(speeds[l], true);
    return true;
  }
  rest(kSoon);
  return true;
}

// Milliseconds of a new frame when nothing is shared, from grey pictures. The first level is timed before anything plays, the shortest of three runs, as other
// programs may be using the GPU. The others are timed beside the film, whose frames go first and which gets most of the time; the clock of the GPU may be
// another one by then, so they are compared with the first one
double VulkanEngine::State::time_alone(int level) {
  if (grey.empty()) {
    size_t bytes = 0;
    for (const Frames::Plane& p : frames.plane) bytes += static_cast<size_t>(p.given.w) * p.given.h * std::max(p.bytes, frames.packed_bytes);
    grey.assign(frames.samples == 4 ? bytes / 3 * 4 : bytes, 64), unseen.resize(grey.size());
  }
  rife_frame a{}, b{};
  rife_output o{};
  for (int i = 0; i < 3; ++i) {
    a.plane[i] = b.plane[i] = grey.data(), o.plane[i] = unseen.data();
    a.stride[i] = b.stride[i] = o.stride[i] =
        static_cast<ptrdiff_t>(frames.plane[i].given.w) * (frames.samples ? frames.samples * frames.packed_bytes : frames.plane[i].bytes);
  }
  const auto time = [&](int l) {
    a.id = --unseen_id, b.id = --unseen_id;
    Job& job = take({a.id, Network::kMiddle});
    const GiveBack give_back{*this, job};
    bool again = false;
    return compute(job, a, b, Network::kMiddle, l, 0, again, {}, nullptr);
  };
  constexpr int kRuns = 4;  // the first one wakes the GPU up
  double ms = 1e9, beside = 1e9;
  for (int run = 0; run < kRuns && !ends(); ++run) {
    const double now = time(level);
    if (run) ms = std::min(ms, now);
    if (reference < 0) continue;
    const double other = time(reference);
    if (run) beside = std::min(beside, other);
    rest(std::chrono::duration<double, std::milli>(4 * (now + other)));
  }
  if (reference < 0) return reference = level, reference_ms = ms;
  return ms * reference_ms / beside;
}

// Calls with gaps are timed launch by launch to cut the next one into pieces of about kPiece ms.
// When the DSP runs between pieces, one pair of timestamps measures the whole call. All of it with `order`.
class VulkanEngine::State::Recording {
 public:
  // copies_beside: frames with the samples of a pixel side by side may take the queues that only copy, and their time does not count
  Recording(Vulkan& vulkan, Job& j, bool in_pieces, bool copies_beside)
      : job(j), cut(in_pieces), beside(copies_beside && !cut && vulkan.d.copies_beside), vk(vulkan) {
    begin();
  }
  ~Recording() {
    if (arrive.empty()) return;  // else something failed before the work was submitted: the next call finds frames that have arrived and semaphores at rest
    try {
      vk.send(Vulkan::kCompute, VK_NULL_HANDLE, arrive, VK_NULL_HANDLE, job.done);
      vk.wait(job.done);
    } catch (const std::exception&) {
      return;  // the device is lost
    }
  }
  Recording(const Recording&) = delete;
  Recording& operator=(const Recording&) = delete;
  VkCommandBuffer commands() const { return job.pieces[pieces - 1]; }  // for copies: the next launch may be in another piece

#ifdef RIFE_EMULATED
  int remaining = -1;  // submit only this many launches before simulating a DSP failure
#endif
  void add(const Launch& l) {
#ifdef RIFE_EMULATED
    if (!remaining) return;
    if (remaining > 0) --remaining;
#endif
#ifdef RIFE_HEXAGON
    if (l.dsp || l.after) {
      changes = true;
      vk.barrier(commands());
      vk.end(commands());
      if (l.after)
        waits.push_back(l.after);
      else
        dsp.push_back(l.dsp);
      begin();
      return;
    }
#endif
    constexpr float kPiece = 1.5f;
    const bool room = stamps + 4 < kStamps;
    if (cut && !l.same_submit && room && length > 0 && length + *l.took > kPiece) end(), begin();
    vk.record(commands(), l);
    if (!cut) return;
    since.push_back(l.took), length += *l.took;
    if (!l.parallel && room) stamp();
  }
  void end() {
    vk.barrier(commands());
    stamp();
    vk.end(commands());
  }
  // When the GPU is done: ms that it worked
  double finish() {
    const std::vector<uint64_t> ticks = vk.ticks(job.times, stamps);
    double all = 0;
    for (const Part& p : parts) {
      const double ms = static_cast<double>(ticks[p.end] - ticks[p.end - 1]) * vk.d.tick_ns / 1e6;
      for (const auto& took : p.launches) *took = static_cast<float>(ms / static_cast<double>(p.launches.size()));
      all += ms;
    }
    return all;
  }
  Job& job;
  const bool cut;
  size_t pieces = 0;
#ifdef RIFE_HEXAGON
  std::vector<uint32_t> waits;
  std::vector<std::function<void()>> dsp;  // one after each piece except the last
#endif
  const bool beside;
  // The frame is on its way while the rest is recorded
  void bring(const Job& of, int i) {
    if (arrive.empty()) arrive.reserve(2);
    vk.send(Vulkan::kIn, of.bring[i], {}, of.arrived[i], VK_NULL_HANDLE);
    arrive.push_back(of.arrived[i]);
  }
  std::vector<VkSemaphore> arrive;  // what the GPU has to wait for
  bool fetches = false;
  bool changes = false, sent = false;  // whether what the slots or the flow hold is different after it; whether the GPU has it

 private:
  struct Part {  // between two timestamps, of which `end` is the second one
    uint32_t end;
    std::vector<std::shared_ptr<float>> launches;
  };
  void begin() {
    if (pieces == job.pieces.size()) job.pieces.push_back(vk.commands());
    ++pieces, length = 0;
    vk.begin(commands());
    vk.barrier(commands());
    if (pieces == 1) vk.forget(commands(), job.times, kStamps);
    if (pieces == 1 || cut) vk.stamp(commands(), job.times, stamps++);
  }
  void stamp() {
    vk.stamp(commands(), job.times, stamps);
    parts.push_back({stamps++, std::move(since)});
    since.clear();
  }

  Vulkan& vk;
  float length = 0;  // of the piece so far, ms
  uint32_t stamps = 0;
  std::vector<std::shared_ptr<float>> since;  // the launches since the last timestamp
  std::vector<Part> parts;
};

VulkanEngine::State::Unsent::~Unsent() {
  if (!work.changes || work.sent) return;
  std::fill(std::begin(s.held), std::end(s.held), kNone);
  for (const auto& n : s.networks) std::fill(std::begin(n->encoded), std::end(n->encoded), kNone);
  s.run = {};
}

// Behind all pieces of earlier calls. Keep the slots until the final submission, even across DSP calls.
void VulkanEngine::State::submit(Recording& work) {
  {
    std::unique_lock<std::mutex> l(turn_mutex);
    turn_change.wait(l, [&] { return turn == next_turn; });
  }
  const Job& job = work.job;
  arrive(job);
#ifdef RIFE_HEXAGON
  if (!work.dsp.empty()) {
    vk.send_setup();
    for (size_t i = 0; i < work.dsp.size(); ++i) {
      vk.send(Vulkan::kCompute, job.pieces[i], work.arrive, VK_NULL_HANDLE, job.done);
      work.arrive.clear();
      vk.wait(job.done);
      work.dsp[i]();
    }
  }
  if (!work.waits.empty()) {
    vk.send_dsp(job.pieces, work.waits, job.done);
    work.sent = true;
    return;
  }
#endif
  if (work.arrive.empty() && !work.fetches) {
    vk.submit(work.commands(), job.done);
  } else {
    std::vector<VkSemaphore> made;
    if (work.fetches) made.push_back(job.made);
    vk.send_setup();
    vk.send(Vulkan::kCompute, work.commands(), work.arrive, work.fetches ? job.made : VK_NULL_HANDLE, work.fetches ? VK_NULL_HANDLE : job.done);
    work.arrive.clear();
    if (work.fetches) vk.send(Vulkan::kOut, job.fetch, made, VK_NULL_HANDLE, job.done);
  }
  work.sent = true;
}

// Opens `lock`, of `order`, waits for the turn of the call and then for the GPU: a piece starts when the one before is done and the gap behind it is over
void VulkanEngine::State::submit_pieces(Recording& work, std::unique_lock<std::mutex>& lock) {
  uint64_t mine = 0;
  arrive(work.job);
  vk.send_setup();
  work.sent = true;
  {
    const std::lock_guard<std::mutex> l(turn_mutex);
    mine = next_turn++;
  }
  lock.unlock();
  struct Turn {
    State& s;
    Turn(State& state, uint64_t mine) : s(state) {
      std::unique_lock<std::mutex> l(s.turn_mutex);
      s.turn_change.wait(l, [&] { return s.turn == mine; });
    }
    ~Turn() {
      {
        const std::lock_guard<std::mutex> l(s.turn_mutex);
        ++s.turn;
      }
      s.turn_change.notify_all();
    }
  } const its_turn(*this, mine);
  for (size_t i = 0; i < work.pieces; ++i) {
    sleeper.until(quiet_until);
    const Clock::time_point start = Clock::now();
    vk.enqueue(work.job.pieces[i], work.job.done);
    vk.wait(work.job.done);
    const Clock::time_point now = Clock::now();
    quiet_until = now + std::chrono::duration_cast<Clock::duration>((now - start) * gap.load());
  }
}

// What was recorded with `lock`, of `order`: open while the GPU works, closed again at the end. meanwhile: when the GPU has all of it. Returns the ms that it
// worked
double VulkanEngine::State::run_and_wait(Recording& work, std::unique_lock<std::mutex>& lock, const std::function<void()>& meanwhile) {
  work.end();
  const Clock::time_point begun = Clock::now();
  if (work.cut) {
    submit_pieces(work, lock);
  } else {
    submit(work);
    try {
      if (meanwhile) meanwhile();
    } catch (...) {
#ifdef RIFE_HEXAGON
      if (!work.waits.empty()) vk.drain_dsp();
#endif
      const std::exception_ptr why = std::current_exception();
      try {
        vk.wait(work.job.done);  // the job may be used again
      } catch (const std::exception&) {
        std::rethrow_exception(why);  // what stopped the other unit comes first
      }
      throw;
    }
    lock.unlock();
    vk.wait(work.job.done);
  }
  const Clock::time_point now = Clock::now();
  lock.lock();
  const Clock::time_point since = std::max(begun, std::exchange(last_end, now));
  if (const double ms = work.finish(); ms > 0) return ms;
  // MoltenVK may give everything in a submission the time of its end: then from there, or from the end of the call before, by the clock of the processor
  return std::max(std::chrono::duration<double, std::milli>(now - since).count(), 0.);
}

// The samples of a frame, one plane behind the other, to where the GPU takes them from: as they are, or floating point as codes of 16 bits
void VulkanEngine::State::write(char* to, const rife_frame& f) {
  const char* const from = static_cast<const char*>(f.plane[0]);
  if (frames.samples) {
    const int rows = frames.plane[0].given.h;
    const size_t n = static_cast<size_t>(frames.plane[0].given.w) * frames.samples, pitch = static_cast<size_t>(frames.packed_pitch(frames.host_bytes)) * 4;
    if (frames.host_bytes == frames.packed_bytes) return copies.copy(to, static_cast<ptrdiff_t>(pitch), from, f.stride[0], n * frames.host_bytes, rows);
    return copies.share(rows, n * frames.packed_bytes, [&](int first, int last) {
      for (int y = first; y < last; ++y) to_codes(reinterpret_cast<uint16_t*>(to + y * pitch), reinterpret_cast<const float*>(from + y * f.stride[0]), n);
    });
  }
  for (int p = 0; p < 3; ++p) {
    const Frames::Plane& plane = frames.plane[p];
    const size_t row = static_cast<size_t>(plane.given.w) * plane.bytes;
    copies.copy(to, static_cast<ptrdiff_t>(row), static_cast<const char*>(f.plane[p]), f.stride[p], row, plane.given.h);
    to += row * plane.given.h;
  }
}

#ifdef RIFE_SHARED_FRAMES
// A frame at addresses of CUDA into memory of Vulkan: laid out as `write` does it, but floating point stays what it is
const Buf& VulkanEngine::State::take_from_cuda(int job, int which, const rife_frame& f) {
  const bool samples = frames.samples != 0;
  const Buf& to = cuda.buffer(job, which, samples ? frames.packed.size : frames.bytes);
  size_t at = 0;
  for (int p = 0; p < (samples ? 1 : 3); ++p) {
    const Frames::Plane& plane = frames.plane[p];
    const size_t row = static_cast<size_t>(plane.given.w) * (samples ? frames.samples * frames.packed_bytes : plane.bytes);
    const size_t pitch = samples ? static_cast<size_t>(frames.packed_pitch(frames.packed_bytes)) * 4 : row;
    cuda.copy(to, {f.plane[p], f.stride[p], at, pitch, row, plane.given.h}, true);
    at += pitch * plane.given.h;
  }
  return to;
}
#endif

// Records: the frame into a slot, if none has it. `i`: 0 or 1, a job takes two; keep: the slot of the other one
int VulkanEngine::State::place(Recording& work, int i, const rife_frame& f, int keep) {
  Ahead* const given = ahead.find(f);
  const bool there = !given && vk.on_gpu(f.plane[0], f.stride[0]);
  bool is_new = false;
  const int slot = slot_of(f.id, keep, is_new);
  if (!is_new) return slot;
  // Where its samples lie on the side of the computer
  Job& job = given ? given->job : work.job;
  if (given) i = 0;
  work.changes = true;
  const bool cuda_has = !given && of_cuda(f.plane[0], f.stride[0]);
  const Buf* from = &job.in[i];
#ifdef RIFE_SHARED_FRAMES
  if (cuda_has) from = &take_from_cuda(work.job.number, i, f);
#endif
  if (!given && !there && !cuda_has && !f.buffer) write(job.in[i].host, f);
  const VkCommandBuffer c = work.commands();
#ifdef __ANDROID__
  if (f.buffer && frames.samples) {
    system_buffers().read_samples(c, work.job.number, i, f.buffer);
    vk.barrier(c);
    for (const Launch& l : frames.unpack(slot, frames.packed_bytes, frames.packed)) work.add(l);
  } else if (f.buffer) {
    system_buffers().read(c, work.job.number, i, f.buffer, slot, f.full_range != 0);
  }
#elif defined(RIFE_SHARED_FRAMES)
  if (f.shared) shared.read(c, work.job.number, i, *f.shared, slot);
#endif
  size_t at = 0;
  if (frames.samples && !f.buffer) {
    const Frames::Plane& plane = frames.plane[0];
    const int sample = there || cuda_has ? frames.packed_bytes : frames.host_bytes;
    const size_t n = static_cast<size_t>(plane.given.w) * frames.samples, pitch = static_cast<size_t>(frames.packed_pitch(sample)) * 4;
    const Buf* source = &frames.packed;
    if (there) {
      vk.copy_in(c, f.plane[0], f.stride[0], frames.packed, pitch, n * sample, plane.given.h);
      vk.barrier(c);
    } else if (cuda_has) {
      source = from;
    } else if (work.beside && &job == &work.job) {
      if (!job.near_in[i].b) {
        job.near_in[i] = vk.buffer(frames.bytes, false, false), job.arrived[i] = vk.semaphore();
        job.bring[i] = vk.copying(job.in[i], job.near_in[i], frames.bytes);
      }
      source = &job.near_in[i], work.bring(job, i);
    } else {
      vk.copy(c, job.in[i], frames.packed, frames.bytes);
      vk.barrier(c);
    }
    for (const Launch& l : frames.unpack(slot, sample, *source)) work.add(l);
  }
  for (int p = 0; p < 3 && !frames.samples && !f.buffer; ++p) {
    const Frames::Plane& plane = frames.plane[p];
    const size_t row = static_cast<size_t>(plane.given.w) * plane.bytes;
    const Img& to = frames.scaled() ? frames.whole[p] : frames.slot[slot].plane[p];
    if (there) {
      vk.copy_in(c, f.plane[p], f.stride[p], to);
      continue;
    }
    vk.copy(c, *from, at, to);
    at += row * plane.given.h;
  }
  vk.barrier(work.commands());
  if (frames.scaled())
    for (const Launch& l : frames.scale(slot, f.chroma_location)) work.add(l);
  for (const Launch& l : frames.prepare(slot)) work.add(l);
  for (const auto& n : networks) n->encoded[slot] = kNone;
  return slot;
}

// Records: the planes in frames.output to where the frame goes: memory of the GPU, or else the job's own
void VulkanEngine::State::deliver(Recording& work, const rife_output& out, int slot, const rife_frame& f) {
#ifdef __ANDROID__
  if (out.buffer && frames.samples) {
    for (const Launch& l : frames.pack(frames.packed_bytes, frames.packed_output)) work.add(l);
    vk.barrier(work.commands());
    system_buffers().write_samples(work.commands(), work.job.number, out.buffer);
  } else if (out.buffer) {
    if (!f.buffer) system_buffers().from_memory(slot, full_range(f, slot));
    system_buffers().write(work.commands(), work.job.number, out.buffer, slot, f.chroma_location);
  }
#else
  (void)slot, (void)f;
#endif
#ifdef RIFE_SHARED_FRAMES
  if (out.shared) shared.write(work.commands(), work.job.number, *out.shared);
#endif
  if (out.buffer) return;
  const bool there = vk.on_gpu(out.plane[0], out.stride[0]);
  Job& job = work.job;
#ifdef RIFE_SHARED_FRAMES
  if (of_cuda(out.plane[0], out.stride[0])) {  // `hand_over` brings it there
    const Buf& to = cuda.buffer(job.number, 2, frames.samples ? frames.packed_output.size : job.out.size);
    if (!frames.samples) return vk.copy(work.commands(), frames.output, to, job.out.size);
    for (const Launch& l : frames.pack(frames.packed_bytes, to)) work.add(l);
    return;
  }
#endif
  if (frames.samples && !there && work.beside) {
    if (!job.near_out.b) {
      job.near_out = vk.buffer(job.out.size, false, false), job.made = vk.semaphore();
      job.fetch = vk.copying(job.near_out, job.out, job.out.size);
    }
    work.fetches = true;
    for (const Launch& l : frames.pack(frames.host_bytes, job.near_out)) work.add(l);
    return;
  }
  if (frames.samples)
    for (const Launch& l : frames.pack(there ? frames.packed_bytes : frames.host_bytes, frames.packed_output)) work.add(l);
  const Buf& from = frames.samples ? frames.packed_output : frames.output;
  vk.barrier(work.commands());
  if (!there) return vk.copy(work.commands(), from, job.out, job.out.size);
  each_plane(out, [&](void* to, ptrdiff_t stride, size_t at, size_t pitch, size_t row, int rows) {
    vk.copy_out(work.commands(), from, at, pitch, to, stride, row, rows);
  });
}

// f(where a plane of the output goes, its stride, first byte of the plane in what `deliver` copies, bytes from row to row there, bytes of a row, rows)
template <class F>
void VulkanEngine::State::each_plane(const rife_output& out, const F& f) const {
  for (int p = 0; p < (frames.samples ? 1 : 3); ++p) {
    const Frames::Plane& plane = frames.plane[p];
    if (frames.samples)
      f(out.plane[0], out.stride[0], 0, static_cast<size_t>(frames.packed_output_pitch(frames.packed_bytes)) * 4,
        static_cast<size_t>(plane.size.w) * frames.samples * frames.packed_bytes, plane.size.h);
    else
      f(out.plane[p], out.stride[p], static_cast<size_t>(plane.at) * 4, static_cast<size_t>(plane.row_words) * 4,
        static_cast<size_t>(plane.size.w) * plane.bytes, plane.size.h);
  }
}

// The planes that `deliver` has left in the job's memory, when it is done
void VulkanEngine::State::hand_over(const Job& job, const rife_output& out) {
  if (out.buffer || vk.on_gpu(out.plane[0], out.stride[0])) return;
#ifdef RIFE_SHARED_FRAMES
  if (of_cuda(out.plane[0], out.stride[0])) {
    const Buf& from = cuda.buffer(job.number, 2, 0);
    each_plane(out,
               [&](void* to, ptrdiff_t stride, size_t at, size_t pitch, size_t row, int rows) { cuda.copy(from, {to, stride, at, pitch, row, rows}, false); });
    return cuda.finish();
  }
#endif
  each_plane(out, [&](void* memory, ptrdiff_t stride, size_t at, size_t pitch, size_t row, int rows) {
    char* const to = static_cast<char*>(memory);
    const char* const from = job.out.host + at;
    if (!frames.samples || frames.host_bytes == frames.packed_bytes) return copies.copy(to, stride, from, static_cast<ptrdiff_t>(pitch), row, rows);
    const size_t codes = static_cast<size_t>(frames.packed_output_pitch(frames.host_bytes)) * 4;
    copies.share(rows, row, [&](int first, int last) {
      for (int y = first; y < last; ++y)
        from_codes(reinterpret_cast<float*>(to + y * stride), reinterpret_cast<const uint16_t*>(from + y * codes), row / sizeof(float));
    });
  });
}

#ifdef RIFE_OPPONENTS
// Records: an area of the planes in frames.output by another method
void VulkanEngine::State::compute_beside(Recording& work, const int slots[2], const rife_frame& a, const rife_frame& b, float t, const Beside& beside) {
  const uint64_t ids[] = {a.id, b.id};
  for (const Launch& l : opponents->beside(beside.method, slots, ids, t, full_range(a, slots[0]), a.chroma_location, beside.area)) work.add(l);
}
#endif

#ifdef RIFE_HEXAGON
// With order held, once per level. Upload the actual pair once. Measure one new frame,
// including every CPU copy, FastRPC call and fence, without compiling in the timed runs.
void VulkanEngine::State::choose(Speed& speed, Job& job, const rife_frame& a, const rife_frame& b) {
  Recording upload(vk, job, false, false);
  const Unsent unsent{*this, upload};
  int slots[2] = {-1, -1};
  const int first = first_of(a, b);
  for (const int i : {first, 1 - first}) slots[i] = place(upload, i, i ? b : a, slots[1 - i]);
  upload.end();
  submit(upload);
  vk.wait(job.done);

  run = {};
  const auto program = [&](Sized& size) {
    Network& n = *size.network;
    const int i = slots[0], j = slots[1];
    size.encoded[i] = size.encoded[j] = kNone;
    vk.run(n.encode(i, full_range(a, i), a.chroma_location));
    Program p = n.encode(j, full_range(b, j), b.chroma_location);
    const auto add = [&](const Program& q) { p.insert(p.end(), q.begin(), q.end()); };
    add(n.flow_at(i, j, Network::kMiddle, speed.block));
    add(n.output(i, j, Network::kMiddle, Network::kMiddle, speed.block, a.chroma_location));
    return p;
  };
  const Program gpu = program(*speed.sized->gpu), both = program(*speed.sized);
  const bool faster = faster_with_hexagon([&](bool together) {
    const auto start = Clock::now();
    vk.run(together ? both : gpu);
    return std::chrono::duration<double, std::milli>(Clock::now() - start).count();
  });
  if (!faster) speed.sized = speed.sized->gpu;
  speed.compare = false;
}
#endif

// again: the output shared a run, and is only right with one of its own. out: where the frame goes instead of the job's own memory, or none
double VulkanEngine::State::compute(Job& job, const rife_frame& a, const rife_frame& b, float t, int level, int outputs, bool& again, const rife_output& out,
                                    const Beside* beside) {
  Speed& speed = speeds[level];
  std::unique_lock<std::mutex> lock(order);
#ifdef RIFE_HEXAGON
  if (dsp) dsp->require();
#endif
  if (!compiled(speed)) make(speed, false);
#ifdef RIFE_HEXAGON
  if (speed.compare) choose(speed, job, a, b);
#endif
  Network& network = *speed.sized->network;
  ++calls;
#ifdef RIFE_HEXAGON
  // A download queue cannot wait on a binary semaphore whose signal still depends on future host signals (VUID 03238).
  const bool copies_beside = !realtime && (network.only_gpu() || !vk.dsp_timeline());
#else
  const bool copies_beside = !realtime;
#endif
  Recording work(vk, job, gap > 0 && network.only_gpu(), copies_beside);
  const Unsent unsent{*this, work};
  int slots[2] = {-1, -1};
  const rife_frame* const pair[2] = {&a, &b};
#ifdef RIFE_EMULATED
  if (const char* const stop = std::getenv("RIFE_DSP_ENDS"); dsp && stop) work.remaining = std::atoi(stop);
#endif
  const int first = first_of(a, b);
  for (const int i : {first, 1 - first}) {
    const rife_frame& f = *pair[i];
    const int slot = slots[i] = place(work, i, f, slots[1 - i]);
    if (speed.sized->encoded[slot] != f.id) {
      for (const Launch& l : network.encode(slot, full_range(f, slot), f.chroma_location)) work.add(l);
      speed.sized->encoded[slot] = f.id;
    }
  }
  const float ran_at = intervals.alone(a.id, b.id, t, outputs) ? t : Network::kMiddle;
  const Run wanted = {speed.sized, speed.block, a.id, b.id, ran_at};
  if (wanted != run)
    for (const Launch& l : network.flow_at(slots[0], slots[1], ran_at, speed.block)) work.add(l);
  run = wanted, work.changes = true;
#ifdef RIFE_OPPONENTS
  if (beside && !opponents) opponents = std::make_unique<Opponents>(vk, frames);
  const int columns = beside ? opponents->others(beside->area) : 0;
#else
  constexpr int columns = 0;
#endif
  for (const Launch& l : network.output(slots[0], slots[1], t, ran_at, speed.block, a.chroma_location, columns)) work.add(l);
#ifdef RIFE_OPPONENTS
  if (beside) compute_beside(work, slots, a, b, t, *beside);
#else
  (void)beside;
#endif
  vk.barrier(work.commands());
  deliver(work, out, slots[0], a);
  vk.copy(work.commands(), frames.motion, job.motion, frames.motion.size);
  const double ms = run_and_wait(work, lock, [&] {
#ifdef RIFE_EMULATED
    if (!work.remaining) throw DspFailure("the emulated DSP stopped");
#endif
    network.meanwhile();
  });
  float motions[Frames::kMotions];
  std::memcpy(motions, job.motion.host, sizeof(motions));
  again = intervals.moved(a.id, b.id, std::accumulate(motions, motions + Frames::kMotions, 0.0) / Frames::kMotions) && ran_at != t;
  return ms;
}

double VulkanEngine::interpolate(const rife_frame& given_a, const rife_frame& given_b, float t, int level, int outputs, const rife_output& out,
                                 const Beside* beside) {
  State& s = *state_;
  const rife_frame a = s.ahead.as_given(given_a), b = s.ahead.as_given(given_b);  // or it throws, before anything is changed
  s.wait_for({a.shared, b.shared, out.shared});
  if (!s.requests->any()) s.request(level, {});
  State::Job& job = s.take({a.id, t});
  const State::GiveBack give_back{s, job};
  bool again = false;
  double ms = s.compute(job, a, b, t, level, outputs, again, out, beside);
  // As a single output, which always has a run of its own: other threads may have pushed the interval out of `intervals` meanwhile
  if (again) ms += s.compute(job, a, b, t, level, 1, again, out, beside);
  s.hand_over(job, out);
  s.signal(job, out);
#ifdef RIFE_HEXAGON
  s.last_dsp = !s.speeds[level].sized->network->only_gpu();
#endif
  if (s.choice) {
    const std::lock_guard<std::mutex> lock(s.choice_mutex);
    if (s.choice->is_ready(level)) s.choice->add(level, a.id, b.id, ms, std::chrono::steady_clock::now());
  }
  return ms;
}

// The benchmark owns this network. Reuse the older frame and redo all work for the newer one.
void VulkanEngine::benchmark_frame(int level) {
  if (benchmark_level_ != level) {
    State& s = *state_;
    auto& speed = s.speeds[level];
    const auto slot = [&](uint64_t id) {
      for (int i = 0; i < Frames::kSlots; ++i)
        if (s.held[i] == id && speed.sized->encoded[i] == id) return i;
      throw Failure(RIFE_BAD_ARGUMENT, "benchmark inputs are missing");
    };
    const int a = slot(1), b = slot(2);
    Network& n = *speed.sized->network;
    Program p = s.frames.prepare(b);
    const auto add = [&](const Program& q) { p.insert(p.end(), q.begin(), q.end()); };
    add(n.encode(b, false, 0));
    add(n.flow_at(a, b, 0.5f, speed.block));
    add(n.output(a, b, 0.5f, 0.5f, speed.block, 0));
    benchmark_ = std::make_unique<RecordedFrame>(s.vk, n, p, b, speed.block);
    benchmark_level_ = level;
  }
  benchmark_->run();
}

bool VulkanEngine::ready(int level) {
  State& s = *state_;
  if (!s.realtime) {
    const std::lock_guard<std::mutex> lock(s.order);
    s.make(s.speeds[level], false);
    return s.compiled(s.speeds[level]);
  }
  const std::lock_guard<std::mutex> lock(s.choice_mutex);
  if (s.choice->is_ready(level)) return true;
  if (s.broken) std::rethrow_exception(s.broken);
  s.request(level, {});
  return false;
}

Engine::Kernels VulkanEngine::kernels(int level) const {
  const State::Speed& speed = state_->speeds[level];
  if (!speed.made) return {0, 0};
  return {static_cast<int>(std::count_if(speed.kernels.begin(), speed.kernels.end(), [](const Pipe* p) { return Vulkan::compiled(*p); })),
          static_cast<int>(speed.kernels.size())};
}

void VulkanEngine::prepare(const rife_frame& f, int level) {
  State& s = *state_;
  if (s.vk.on_gpu(f.plane[0], f.stride[0]) || s.of_cuda(f.plane[0], f.stride[0]))
    throw Failure(RIFE_BAD_ARGUMENT, "only a frame in the memory of the computer can be prepared");
  if (!s.requests->any()) s.request(level, {});
  State::Ahead& its = s.ahead.add(f.id);
  try {
    s.prepare(its, f, level);
  } catch (...) {
    s.ahead.release(f.id);
    throw;
  }
}

#ifdef RIFE_SHARED_FRAMES
rife_memory* VulkanEngine::import(const rife_memory_info& info) { return state_->shared.import(info); }
void VulkanEngine::free(rife_memory* memory) { state_->shared.free(memory); }
bool VulkanEngine::owns(const rife_memory* memory) const { return state_->shared.owns(memory); }
#endif

void VulkanEngine::release(uint64_t id) { state_->ahead.release(id); }

// The frame into its place, and from there with its features into a slot. Nobody waits for that: later calls are behind it
void VulkanEngine::State::prepare(Ahead& its, const rife_frame& f, int level) {
  Job& job = its.job;
  if (std::exchange(its.runs, false)) vk.wait(job.done);  // for the frame before
  if (!job.done) {
    const std::lock_guard<std::mutex> lock(order);
    job.in[0] = vk.buffer(frames.bytes, true), job.times = vk.timestamps(kStamps), job.done = vk.fence();
  }
  write(job.in[0].host, f);
  its.frame = f;
  std::fill(std::begin(its.frame.plane), std::end(its.frame.plane), nullptr);
  Speed& speed = speeds[level];
  std::unique_lock<std::mutex> lock(order);
  if (!compiled(speed)) make(speed, false);
  ++calls;
  Network& network = *speed.sized->network;
  Recording work(vk, job, gap > 0 && network.only_gpu(), !realtime);
  const Unsent unsent{*this, work};
  const int slot = place(work, 0, its.frame, -1);
  for (const Launch& l : network.encode(slot, full_range(its.frame, slot), f.chroma_location)) work.add(l);
  speed.sized->encoded[slot] = f.id;
  if (work.cut) {
    run_and_wait(work, lock);
    return;
  }
  work.end(), submit(work);
  its.runs = true;
}

double VulkanEngine::pass(const rife_frame& given, const rife_output& out) {
  State& s = *state_;
  const rife_frame a = s.ahead.as_given(given);
  s.wait_for({a.shared, out.shared});
  State::Job& job = s.take({a.id, 0.f});
  const State::GiveBack give_back{s, job};
  std::unique_lock<std::mutex> lock(s.order);
  ++s.calls;
  State::Recording work(s.vk, job, s.gap > 0, !s.realtime);
  const State::Unsent unsent{s, work};
  const int slot = s.place(work, 0, a, -1);
  for (int p = 0; p < 3; ++p) {
    const Frames::Plane& plane = s.frames.plane[p];
    s.vk.copy(work.commands(), s.frames.slot[slot].plane[p], s.frames.output, static_cast<size_t>(plane.at) * 4, plane.row_words * 4 / plane.bytes);
  }
  s.vk.barrier(work.commands());
  s.deliver(work, out, slot, a);
  const double ms = s.run_and_wait(work, lock);
  lock.unlock();
  s.hand_over(job, out);
  s.signal(job, out);
  return ms;
}

rife_change VulkanEngine::compare(const rife_frame& given_a, const rife_frame& given_b) {
  State& s = *state_;
  Vulkan& vk = s.vk;
  const rife_frame a = s.ahead.as_given(given_a), b = s.ahead.as_given(given_b);
  s.wait_for({a.shared, b.shared});
  State::Job& job = s.take({a.id, 0.f});
  const State::GiveBack give_back{s, job};
  std::unique_lock<std::mutex> lock(s.order);
  ++s.calls;
  State::Recording work(vk, job, false, !s.realtime);
  const State::Unsent unsent{s, work};
  int slots[2] = {-1, -1};
  bool measured[2] = {};
  const rife_frame* const pair[2] = {&a, &b};
  for (const int i : {s.first_of(a, b), 1 - s.first_of(a, b)}) {
    const int slot = slots[i] = s.place(work, i, *pair[i], slots[1 - i]);
    if (s.cells_of[slot] == pair[i]->id) continue;
    for (const Launch& l : s.frames.shrink(slot, i)) work.add(l);
    measured[i] = true;
  }
  if (measured[0] || measured[1]) {
    if (!job.cells.b) job.cells = vk.buffer(s.frames.cells.size, true);
    vk.barrier(work.commands());
    vk.copy(work.commands(), s.frames.cells, job.cells, s.frames.cells.size);
  }
  work.end();
  Cells both[2];
  for (int i = 0; i < 2; ++i)
    if (!measured[i]) both[i] = s.cells[slots[i]];
  if (measured[0] || measured[1]) {
    s.submit(work);
    lock.unlock();  // others record meanwhile, and may take the slots
    vk.wait(job.done);
    const Cells empty(s.frames.video);
    for (int i = 0; i < 2; ++i)
      if (measured[i]) both[i] = Cells(s.frames.video, job.cells.host + static_cast<size_t>(i) * empty.h * empty.w * sizeof(float));
    lock.lock();
    for (int i = 0; i < 2; ++i)
      if (measured[i] && s.held[slots[i]] == pair[i]->id) s.cells[slots[i]] = both[i], s.cells_of[slots[i]] = pair[i]->id;
  }
  return ::compare(both[0], both[1]);
}

double VulkanEngine::milliseconds(int level) const {
  const std::lock_guard<std::mutex> lock(state_->choice_mutex);
  return state_->choice ? state_->choice->milliseconds(level) : 0;
}

void VulkanEngine::set_gap(float gap) { state_->gap = gap; }

std::vector<float> VulkanEngine::stages(int level, uint64_t a) {
  State& s = *state_;
  const std::lock_guard<std::mutex> lock(s.order);
  const State::Speed& speed = s.speeds[level];
  const uint64_t* const encoded = speed.sized->encoded;
  const auto slot = static_cast<int>(std::find(encoded, encoded + Frames::kSlots, a) - encoded);
  if (slot == Frames::kSlots) return {};
  std::vector<float> values;
  for (const std::vector<Network::Map>& stage : speed.sized->network->stages(slot, speed.block)) {
    std::vector<std::vector<uint16_t>> maps;
    for (const Network::Map& m : stage) {
      maps.emplace_back(m.memory->size / 2);
      s.vk.download(*m.memory, maps.back().data(), m.memory->size);
    }
    for (int i = 0; i < Check::kPlaces; ++i)
      for (size_t n = 0; n < stage.size(); ++n) {
        const Img& map = *stage[n].map;
        const auto [y, x] = Check::place(i, map.h, map.w);
        for (int c = 0; c < map.texel / 2; ++c) values.push_back(half_to_float(maps[n][(map.at + y * map.pitch + static_cast<size_t>(x) * map.texel) / 2 + c]));
      }
  }
  return values;
}

int VulkanEngine::pick(double most, int best) {
  State& s = *state_;
  if (!s.choice) return best;
  const std::lock_guard<std::mutex> lock(s.choice_mutex);
#ifdef RIFE_HEXAGON
  if (s.dsp) s.dsp->require();
#endif
  const int level = s.choice->pick(most, best, std::chrono::steady_clock::now());
  std::vector<int> some = s.choice->up_to(best);
  best = some.back();
  while (!some.empty() && s.choice->is_ready(some.back())) some.pop_back();
  if (!some.empty() && (some.back() == best || level < 0)) s.request(some.back(), some);  // or those that are ready are too slow
  return level < 0 && s.broken ? best : level;                                            // whoever computes with it gets the reason
}

std::vector<Engine::Gpu> Engine::gpus() {
  std::vector<Gpu> all = Vulkan::gpus();
#ifdef RIFE_EMULATED
  if (std::getenv("RIFE_DSP_ENDS"))
    for (Gpu& g : all) g.dsp = "emulated DSP";
#elif defined(RIFE_HEXAGON)
  const Hexagon::Unit unit = Hexagon::unit();
  const std::string generation = "v" + std::to_string(unit.generation), program = unit.program_id();
  std::string what = unit.generation ? generation + ", " + std::to_string(unit.on_chip >> 20) + " MB" : "";
  if (unit.generation && !unit.open)
    what += ", unsigned programs not allowed";
  else if (unit.generation && program.empty())
    what += ", without " + unit.program();
  for (Gpu& g : all) {
    if (!program.empty()) g.dsp = "Hexagon " + generation + " " + program;
    g.features.push_back({"dsp", "NPU", "Hexagon", what, unit.generation > 0, program.empty() ? RIFE_NOT_USED : RIFE_USED});
  }
#endif
  return all;
}
