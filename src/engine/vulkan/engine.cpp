// The network with Vulkan: frames of the host in and out, one submission per output frame.
#include "../engine.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <numeric>
#include <set>
#include <thread>
#ifdef _WIN32
#include <windows.h>
#endif

#include "../../core/check.h"
#include "../../core/choice.h"
#include "../../core/compare.h"
#include "../../core/failure.h"
#include "network.h"
#ifdef RIFE_OPPONENTS
#include "opponents.h"
#endif
#ifdef __ANDROID__
#include "android.h"
#endif
#ifdef RIFE_HEXAGON
#include "hexagon/network.h"
#endif

namespace {

void copy_rows(char* to, ptrdiff_t to_stride, const char* from, ptrdiff_t from_stride, size_t bytes, int rows) {
  if (to_stride == from_stride && static_cast<size_t>(to_stride) == bytes) {
    std::memcpy(to, from, bytes * rows);
    return;
  }
  for (int y = 0; y < rows; ++y) std::memcpy(to + y * to_stride, from + y * from_stride, bytes);
}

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
  VulkanEngine(const Model& model, const rife_options& options, const rife_video& video, bool plain);
  ~VulkanEngine() override;
  double interpolate(const rife_frame& a, const rife_frame& b, float t, int level, const rife_output& out, const Beside* beside) override;
  double pass(const rife_frame& a, const rife_output& out) override;
  rife_change compare(const rife_frame& a, const rife_frame& b) override;
  bool ready(int level) override;
  double milliseconds(int level) const override;
  int pick(double most, int best) override;
  bool stop() override;
  void set_gap(float gap) override;
  std::vector<float> stages(int level, uint64_t a) override;

 private:
  struct State;
  std::unique_ptr<State> state_;
};

struct VulkanEngine::State {
  struct Job {  // what one call needs of its own, so that a call can copy while another one computes
    Buf in[2], out, motion, cells;
    std::vector<VkCommandBuffer> pieces;  // of the commands of a call; one without a gap
    VkFence done;
    VkQueryPool times;
    bool busy = false;
    int number = 0;
  };
  static constexpr int kJobs = 3;
  static constexpr uint32_t kStamps = 512;
  using Turn = std::pair<uint64_t, float>;  // number of the first frame, time

  State(const Model& model, const rife_options& options, const rife_video& v, bool plain);
  ~State();
  Job& take(Turn turn);
  void give_back(Job& job);
  struct GiveBack {
    State& s;
    Job& job;
    ~GiveBack() { s.give_back(job); }
  };
  int slot_of(uint64_t id, int keep, bool& is_new);
  class Recording;
  int place(Recording& work, int i, const rife_frame& f, int keep);
  void deliver(Recording& work, const rife_output& out, int chroma_location);
  void submit(const Recording& work);
  void submit_pieces(const Recording& work, std::unique_lock<std::mutex>& lock);
  double run_and_wait(Recording& work, std::unique_lock<std::mutex>& lock, const std::function<void()>& meanwhile = {});
  template <class F>
  void each_plane(const rife_output& out, const F& f) const;
  void hand_over(const Job& job, const rife_output& out) const;
  // Of a pair the one that is kept goes first, so that the other one does not push it out
  int first_of(const rife_frame& a, const rife_frame& b) const {
    return a.id != b.id && std::find(std::begin(held), std::end(held), b.id) != std::end(held) ? 1 : 0;
  }
  double compute(Job& job, const rife_frame& a, const rife_frame& b, float t, int level, float& ran_at, const rife_output& out, const Beside* beside);
#ifdef RIFE_OPPONENTS
  void compute_beside(Recording& work, const int slots[2], const rife_frame& a, const rife_frame& b, float t, const Beside& beside);
  std::unique_ptr<Opponents> opponents;  // made when a picture first has two halves
#endif

  std::unique_ptr<Network> make_network(Size picture);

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
#ifdef RIFE_HEXAGON
  std::unique_ptr<Hexagon> dsp;
  std::vector<Size> on_dsp;  // the pictures that it has room for; the GPU does the others alone
#endif
  struct Sized {  // the network for one size of its picture, made when a level first needs it
    Size size;
    std::unique_ptr<Network> network;
    uint64_t encoded[Frames::kSlots] = {kNone, kNone, kNone};  // the frames whose features are in the slots
  };
  std::vector<std::unique_ptr<Sized>> networks;
  struct Speed {
    Sized* sized;
    int block;
    std::vector<const Pipe*> kernels = {};  // once its launches are made
    std::atomic<bool> made{false};          // they are
    std::atomic<bool> asked{false};         // somebody waits for it
    Speed(Sized* s, int b) : sized(s), block(b) {}
  };
  std::deque<Speed> speeds;  // of the levels
  void make(Speed& speed, bool behind);
  bool compiled(const Speed& speed) const;
  struct Run {  // of a network, whose flow and mask are still there
    const Sized* sized = nullptr;
    int block = 0;
    uint64_t a = kNone, b = kNone;
    float t = 0;
    bool operator==(const Run& o) const { return sized == o.sized && block == o.block && a == o.a && b == o.b && t == o.t; }
  } run;
  struct Interval {  // between two frames
    uint64_t a, b;
    bool alone;  // every output has a run of the network for its time; else they share one in the middle
    std::vector<float> times = {};
    double motion = -1;  // Network::kFast; not known yet
  };
  std::deque<Interval> intervals;  // the last ones
  Interval& interval(uint64_t a, uint64_t b);
  const Interval* before(const Interval& i) const;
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
  Clock::time_point quiet_until;     // the end of the last gap. Belongs to the call whose turn it is, like the sleeper
  Sleeper sleeper;

  std::mutex jobs_mutex;
  std::condition_variable jobs_change;
  std::multiset<Turn> waiting;
  Job jobs[kJobs];

  std::mutex choice_mutex;
  std::unique_ptr<LevelChoice> choice;  // with options.realtime

  // With options.realtime a thread makes the levels ready: first one that somebody asks for, then the others, and times each of them
  void prepare();
  bool step();
  int next(const std::function<bool(int)>& wanted) const;
  double time_alone(int level);
  void rest(std::chrono::duration<double, std::milli> ms);
  void ask(int level) { speeds[level].asked = true, last_asked = level; }
  bool ends();                // whether it is `stopped`
  std::exception_ptr broken;  // why no level can be made ready; with `choice_mutex`
  std::vector<char> grey, unseen;
  uint64_t unseen_id = kNone;
  double reference_ms = 0;  // of the level that was timed first
  int reference = -1;       // which one
  std::atomic<int> last_asked{-1};
  std::atomic<bool> prepared{true};  // the thread is done
  bool stopped = false;              // with `stop_mutex`
  std::mutex stop_mutex;
  std::condition_variable stop_change;
  std::thread preparing;
};

VulkanEngine::State::State(const Model& model, const rife_options& options, const rife_video& v, bool plain)
    : vk(options.gpu, options.cache ? options.cache : "", false, plain),
      frames(vk, v, model.filter),
      weights(vk, model),
      realtime(options.realtime),
      off(options.off) {
  std::fill(std::begin(held), std::end(held), kNone), std::fill(std::begin(cells_of), std::end(cells_of), kNone);
#ifdef __ANDROID__
  if (options.gpu_megahertz > 0) limit_clock(options.gpu_megahertz);
#endif
#ifdef RIFE_CUDA
  if (model.int8) vk.refuse("models with the arithmetic int8 need the backend vulkan");
#endif
  if (const Device& d = vk.d; model.int8 && !(d.bytes && d.integers && d.fused_encoder()))
    vk.refuse("the arithmetic int8 needs the matrix step 16 x 16 x 16 on fp16 and on 8-bit integers");
  const std::vector<Level> levels = model.levels_for(v.width, v.height, options.realtime);
#ifdef RIFE_HEXAGON
  if (Hexagon::usable()) {
    dsp = std::make_unique<Hexagon>();
    size_t bytes = 0;
    for (const Level& l : levels) {
      const Size size = picture_size(v, l.lines, options.network_height, model.padding());
      if (std::find(on_dsp.begin(), on_dsp.end(), size) == on_dsp.end() && HexagonNetwork::fits(*dsp, model, size))
        on_dsp.push_back(size), bytes += HexagonNetwork::memory(model, size);
    }
    if (bytes) dsp->allocate(bytes), vk.share(dsp->dma_buf, dsp->size);
  }
#endif
  for (const Level& l : levels) {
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
    j.out = vk.buffer(frames.samples ? frames.packed_output.size : frames.words * 4, true), j.motion = vk.buffer(frames.motion.size, true);
    j.done = vk.fence(), j.times = vk.timestamps(kStamps);
  }
  if (!realtime) return;
  choice = std::make_unique<LevelChoice>(static_cast<int>(speeds.size()));
  prepared = false, preparing = std::thread([this] { prepare(); });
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
void VulkanEngine::State::make(Speed& speed, bool behind) {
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
  Program all = frames.prepare(0);
  const auto add = [&](const Program& p) { all.insert(all.end(), p.begin(), p.end()); };
  if (frames.samples) add(frames.unpack(0)), add(frames.pack());
  if (frames.scaled()) add(frames.scale(0, 0));
  if (realtime) add(frames.shrink(0, 0));
  add(speed.sized->network->every_kernel(speed.block));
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
    return std::make_unique<HexagonNetwork>(vk, *dsp, weights, frames, picture, off);
  }
#endif
  return std::make_unique<Network>(vk, weights, frames, picture, off);
}

const VulkanEngine::State::Interval* VulkanEngine::State::before(const Interval& i) const {  // the one that ends where it begins; none after a cut or a jump
  for (const Interval& o : intervals)
    if (o.b == i.a && &o != &i) return &o;
  return nullptr;
}

// What an interval costs is decided when its first output is wanted. One output only, as between 50 and 60 frames per second, is best computed at its own time.
// In playback, fast motion between the last frames whose motion is known speaks for a run per output too; files look at the interval itself
// (VulkanEngine::interpolate)
VulkanEngine::State::Interval& VulkanEngine::State::interval(uint64_t a, uint64_t b) {
  for (Interval& i : intervals)
    if (i.a == a && i.b == b) return i;
  if (intervals.size() == 8) intervals.pop_front();
  intervals.push_back({a, b, false});
  Interval& now = intervals.back();
  const Interval* last = before(now);
  now.alone = off & RIFE_SHARED_RUN || (last && last->times.size() == 1);
  if (!realtime) return now;
  while (last && last->motion < 0) last = before(*last);
  now.alone |= last && last->motion > Network::kFast;
  return now;
}

// The slot that holds the frame, or the one that was not needed for the longest time
int VulkanEngine::State::slot_of(uint64_t id, int keep, bool& is_new) {
  int slot = -1;
  for (int s = 0; s < Frames::kSlots; ++s)
    if (held[s] == id) slot = s;
  is_new = slot < 0;
  for (int s = 0; is_new && s < Frames::kSlots; ++s)
    if (s != keep && (slot < 0 || used[s] < used[slot])) slot = s;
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

VulkanEngine::VulkanEngine(const Model& model, const rife_options& options, const rife_video& video, bool plain)
    : state_(new State(model, options, video, plain)) {}

VulkanEngine::~VulkanEngine() = default;

std::unique_ptr<Engine> Engine::open(const Model& model, const rife_options& options, const rife_video& video, bool plain) {
  return std::make_unique<VulkanEngine>(model, options, video, plain);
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

// Of the levels that are `wanted` the one that is needed next: asked for, else those below the last one that was, whose turn comes when it is too slow, then
// those above. -1: none
int VulkanEngine::State::next(const std::function<bool(int)>& wanted) const {
  const int from = last_asked, levels = static_cast<int>(speeds.size());
  if (from < 0) return -1;
  if (wanted(from)) return from;
  for (int l = levels - 1; l >= 0; --l)
    if (speeds[l].asked && wanted(l)) return l;
  for (int l = from - 1; l >= 0; --l)
    if (wanted(l)) return l;
  for (int l = from + 1; l < levels; ++l)
    if (wanted(l)) return l;
  return -1;
}

void VulkanEngine::State::rest(std::chrono::duration<double, std::milli> ms) {
  std::unique_lock<std::mutex> lock(stop_mutex);
  stop_change.wait_for(lock, ms, [&] { return stopped; });
}

void VulkanEngine::State::prepare() {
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

// Does the next thing; false when nothing is left
bool VulkanEngine::State::step() {
  if (ends()) return false;
  const auto is_ready = [&](int l) {
    const std::lock_guard<std::mutex> lock(choice_mutex);
    return choice->is_ready(l);
  };
  const auto unready = [&](int l) { return !is_ready(l); };
  constexpr std::chrono::milliseconds kSoon(3);
  const int first = next(unready);
  if (first < 0) {
    if (last_asked >= 0) return false;
    rest(kSoon);  // nobody has said yet which level comes first
    return true;
  }
  if (speeds[first].asked && !compiled(speeds[first])) {
    const std::lock_guard<std::mutex> lock(order);
    make(speeds[first], false);
  }
  if (const int l = next([&](int k) { return unready(k) && compiled(speeds[k]); }); l >= 0) {
    const double ms = time_alone(l);
    const std::lock_guard<std::mutex> lock(choice_mutex);
    choice->ready(l, std::max(ms, 1e-3));
    return true;
  }
  if (const int l = next([&](int k) { return !speeds[k].made; }); l >= 0) {  // while the others are compiled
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
  if (grey.empty()) grey.assign(frames.bytes, 64), unseen.resize(frames.bytes);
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
    float ran_at = 0;
    return compute(job, a, b, Network::kMiddle, l, ran_at, {}, nullptr);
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

// The commands of a call: one submission, or pieces of about kPiece ms. How long a launch takes changes with the clock of the GPU and with what else it does,
// so calls in pieces are timed launch by launch, for the next one. All of it with `order`
class VulkanEngine::State::Recording {
 public:
  Recording(Vulkan& vulkan, Job& j, bool in_pieces) : job(j), cut(in_pieces), vk(vulkan) { begin(); }
  VkCommandBuffer commands() const { return job.pieces[pieces - 1]; }  // for copies: the next launch may be in another piece

  void add(const Launch& l) {
    constexpr float kPiece = 1.5f;
    const bool room = stamps + 4 < kStamps;
    if (cut && room && length > 0 && length + *l.took > kPiece) end(), begin();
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
    vk.stamp(commands(), job.times, stamps++);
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

// In one, behind the pieces of the calls before
void VulkanEngine::State::submit(const Recording& work) {
  {
    std::unique_lock<std::mutex> l(turn_mutex);
    turn_change.wait(l, [&] { return turn == next_turn; });
  }
  vk.submit(work.job.pieces.front(), work.job.done);
}

// Opens `lock`, of `order`, waits for the turn of the call and then for the GPU: a piece starts when the one before is done and the gap behind it is over
void VulkanEngine::State::submit_pieces(const Recording& work, std::unique_lock<std::mutex>& lock) {
  uint64_t mine = 0;
  vk.send_setup();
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
  if (work.cut) {
    submit_pieces(work, lock);
  } else {
    submit(work);
    try {
      if (meanwhile) meanwhile();
    } catch (...) {
      vk.wait(work.job.done);  // the job may be used again
      throw;
    }
    lock.unlock();
    vk.wait(work.job.done);
  }
  lock.lock();
  return work.finish();
}

// Records: the frame into a slot, if none has it. `i`: 0 or 1, a job takes two; keep: the slot of the other one
int VulkanEngine::State::place(Recording& work, int i, const rife_frame& f, int keep) {
  const bool there = vk.on_gpu(f.plane[0], f.stride[0]);
  bool is_new = false;
  const int slot = slot_of(f.id, keep, is_new);
  if (!is_new) return slot;
  const Job& job = work.job;
  const VkCommandBuffer c = work.commands();
#ifdef __ANDROID__
  if (f.buffer) system_buffers().read(c, job.number, i, f.buffer, slot);
#endif
  size_t at = 0;
  if (frames.samples && !f.buffer) {
    const Frames::Plane& plane = frames.plane[0];
    const size_t row = static_cast<size_t>(plane.given.w) * frames.samples * frames.packed_bytes, pitch = static_cast<size_t>(frames.packed_pitch) * 4;
    if (there) {
      vk.copy_in(c, f.plane[0], f.stride[0], frames.packed, pitch, row, plane.given.h);
    } else {
      copy_rows(job.in[i].host, static_cast<ptrdiff_t>(pitch), static_cast<const char*>(f.plane[0]), f.stride[0], row, plane.given.h);
      vk.copy(c, job.in[i], frames.packed, frames.bytes);
    }
    vk.barrier(c);
    for (const Launch& l : frames.unpack(slot)) work.add(l);
  }
  for (int p = 0; p < 3 && !frames.samples && !f.buffer; ++p) {
    const Frames::Plane& plane = frames.plane[p];
    const size_t row = static_cast<size_t>(plane.given.w) * plane.bytes;
    const Img& to = frames.scaled() ? frames.whole[p] : frames.slot[slot].plane[p];
    if (there) {
      vk.copy_in(c, f.plane[p], f.stride[p], to);
      continue;
    }
    copy_rows(job.in[i].host + at, static_cast<ptrdiff_t>(row), static_cast<const char*>(f.plane[p]), f.stride[p], row, plane.given.h);
    vk.copy(c, job.in[i], at, to);
    at += row * plane.given.h;
  }
  vk.barrier(c);
  if (frames.scaled())
    for (const Launch& l : frames.scale(slot, f.chroma_location)) work.add(l);
  for (const Launch& l : frames.prepare(slot)) work.add(l);
  for (const auto& n : networks) n->encoded[slot] = kNone;
  return slot;
}

// Records: the planes in frames.output to where the frame goes: memory of the GPU, or else the job's own
void VulkanEngine::State::deliver(Recording& work, const rife_output& out, int chroma_location) {
#ifdef __ANDROID__
  if (out.buffer) system_buffers().write(work.commands(), work.job.number, out.buffer, chroma_location);
#else
  (void)chroma_location;
#endif
  if (out.buffer) return;
  if (frames.samples)
    for (const Launch& l : frames.pack()) work.add(l);
  const Buf& from = frames.samples ? frames.packed_output : frames.output;
  vk.barrier(work.commands());
  if (!vk.on_gpu(out.plane[0], out.stride[0])) return vk.copy(work.commands(), from, work.job.out, work.job.out.size);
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
      f(out.plane[0], out.stride[0], 0, static_cast<size_t>(frames.packed_output_pitch) * 4,
        static_cast<size_t>(plane.size.w) * frames.samples * frames.packed_bytes, plane.size.h);
    else
      f(out.plane[p], out.stride[p], static_cast<size_t>(plane.at) * 4, static_cast<size_t>(plane.row_words) * 4,
        static_cast<size_t>(plane.size.w) * plane.bytes, plane.size.h);
  }
}

// The planes that `deliver` has left in the job's memory, when it is done
void VulkanEngine::State::hand_over(const Job& job, const rife_output& out) const {
  if (out.buffer || vk.on_gpu(out.plane[0], out.stride[0])) return;
  each_plane(out, [&](void* to, ptrdiff_t stride, size_t at, size_t pitch, size_t row, int rows) {
    copy_rows(static_cast<char*>(to), stride, job.out.host + at, static_cast<ptrdiff_t>(pitch), row, rows);
  });
}

#ifdef RIFE_OPPONENTS
// Records: an area of the planes in frames.output by another method
void VulkanEngine::State::compute_beside(Recording& work, const int slots[2], const rife_frame& a, const rife_frame& b, float t, const Beside& beside) {
  if (!opponents) opponents = std::make_unique<Opponents>(vk, frames);
  const uint64_t ids[] = {a.id, b.id};
  for (const Launch& l : opponents->beside(beside.method, slots, ids, t, a.full_range != 0, a.chroma_location, beside.area)) work.add(l);
}
#endif

// `ran_at`: for which time the network has run. out: where the frame goes instead of the job's own memory, or none
double VulkanEngine::State::compute(Job& job, const rife_frame& a, const rife_frame& b, float t, int level, float& ran_at, const rife_output& out,
                                    const Beside* beside) {
  Speed& speed = speeds[level];
  std::unique_lock<std::mutex> lock(order);
  if (!compiled(speed)) make(speed, false);
  Network& network = *speed.sized->network;
  ++calls;
  Recording work(vk, job, gap > 0 && network.only_gpu());
  int slots[2] = {-1, -1};
  const rife_frame* const pair[2] = {&a, &b};
  const int first = first_of(a, b);
  for (const int i : {first, 1 - first}) {
    const rife_frame& f = *pair[i];
    const int slot = slots[i] = place(work, i, f, slots[1 - i]);
    if (speed.sized->encoded[slot] != f.id) {
      for (const Launch& l : network.encode(slot, f.full_range != 0)) work.add(l);
      speed.sized->encoded[slot] = f.id;
    }
  }
  Interval& now = interval(a.id, b.id);
  if (std::find(now.times.begin(), now.times.end(), t) == now.times.end()) now.times.push_back(t);
  ran_at = now.alone ? t : Network::kMiddle;
  const Run wanted = {speed.sized, speed.block, a.id, b.id, ran_at};
  if (!(wanted == run))
    for (const Launch& l : network.flow_at(slots[0], slots[1], ran_at, speed.block)) work.add(l);
  run = wanted;
  for (const Launch& l : network.output(slots[0], slots[1], t, ran_at, speed.block, a.chroma_location)) work.add(l);
#ifdef RIFE_OPPONENTS
  if (beside) compute_beside(work, slots, a, b, t, *beside);
#else
  (void)beside;
#endif
  vk.barrier(work.commands());
  deliver(work, out, a.chroma_location);
  vk.copy(work.commands(), frames.motion, job.motion, frames.motion.size);
  const double ms = run_and_wait(work, lock, [&] { network.meanwhile(); });
  const float* const motions = reinterpret_cast<const float*>(job.motion.host);
  constexpr int kPlaces = Frames::kMotions[0] * Frames::kMotions[1];
  const Size shown = frames.plane[0].size;
  interval(a.id, b.id).motion = std::accumulate(motions, motions + kPlaces, 0.0) / kPlaces * 1080 / std::min(shown.h, shown.w);
  return ms;
}

double VulkanEngine::interpolate(const rife_frame& a, const rife_frame& b, float t, int level, const rife_output& out, const Beside* beside) {
  State& s = *state_;
  if (s.last_asked < 0) s.ask(level);
  State::Job& job = s.take({a.id, t});
  const State::GiveBack give_back{s, job};
  float ran_at = 0;
  double ms = s.compute(job, a, b, t, level, ran_at, out, beside);
  if (!s.realtime && ran_at != t) {
    bool again = false;
    {
      const std::lock_guard<std::mutex> lock(s.order);
      State::Interval& now = s.interval(a.id, b.id);
      again = now.motion > Network::kFast;
      now.alone |= again;
    }
    if (again) ms += s.compute(job, a, b, t, level, ran_at, out, beside);
  }
  s.hand_over(job, out);
  if (s.choice) {
    const std::lock_guard<std::mutex> lock(s.choice_mutex);
    if (s.choice->is_ready(level)) s.choice->add(level, a.id, b.id, ms, std::chrono::steady_clock::now());
  }
  return ms;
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
  s.ask(level);
  return false;
}

double VulkanEngine::pass(const rife_frame& a, const rife_output& out) {
  State& s = *state_;
  State::Job& job = s.take({a.id, 0.f});
  const State::GiveBack give_back{s, job};
  std::unique_lock<std::mutex> lock(s.order);
  ++s.calls;
  State::Recording work(s.vk, job, s.gap > 0);
  const int slot = s.place(work, 0, a, -1);
  for (int p = 0; p < 3; ++p) {
    const Frames::Plane& plane = s.frames.plane[p];
    s.vk.copy(work.commands(), s.frames.slot[slot].plane[p], s.frames.output, static_cast<size_t>(plane.at) * 4, plane.row_words * 4 / plane.bytes);
  }
  s.vk.barrier(work.commands());
  s.deliver(work, out, a.chroma_location);
  const double ms = s.run_and_wait(work, lock);
  lock.unlock();
  s.hand_over(job, out);
  return ms;
}

rife_change VulkanEngine::compare(const rife_frame& a, const rife_frame& b) {
  State& s = *state_;
  Vulkan& vk = s.vk;
  State::Job& job = s.take({a.id, 0.f});
  const State::GiveBack give_back{s, job};
  const std::lock_guard<std::mutex> lock(s.order);
  ++s.calls;
  State::Recording work(vk, job, false);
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
  if (measured[0] || measured[1]) s.submit(work), vk.wait(job.done);
  const int size = Cells::size(s.frames.video), h = s.frames.video.height / size, w = s.frames.video.width / size;
  for (int i = 0; i < 2; ++i)
    if (measured[i]) {
      const float* const from = reinterpret_cast<const float*>(job.cells.host) + static_cast<size_t>(i) * h * w;
      s.cells[slots[i]] = {h, w, std::vector<float>(from, from + static_cast<size_t>(h) * w)}, s.cells_of[slots[i]] = pair[i]->id;
    }
  return ::compare(s.cells[slots[0]], s.cells[slots[1]]);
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
  const int level = s.choice->pick(most, best, std::chrono::steady_clock::now());
  int unready = best;
  while (unready >= 0 && s.choice->is_ready(unready)) --unready;
  if (unready == best || (level < 0 && unready >= 0)) s.ask(unready);  // or those that are ready are too slow
  return level < 0 && s.broken ? best : level;                         // whoever computes with it gets the reason
}

std::vector<Engine::Gpu> Engine::gpus() {
  std::vector<Gpu> all = Vulkan::gpus();
#ifdef RIFE_HEXAGON
  const Hexagon::Unit unit = Hexagon::unit();
  const std::string what = unit.generation ? "v" + std::to_string(unit.generation) + ", " + std::to_string(unit.on_chip >> 20) + " MB" : "";
  for (Gpu& g : all)
    g.features.push_back({"dsp", "signal processor with matrix units", "Hexagon", what, unit.generation > 0, Hexagon::usable() ? RIFE_USED : RIFE_NOT_USED});
#endif
  return all;
}
