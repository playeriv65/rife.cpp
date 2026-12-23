// The network with Vulkan: frames of the host in and out, one submission per output frame.
#include "../engine.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <memory>
#include <mutex>
#include <numeric>
#include <set>
#include <thread>
#ifdef _WIN32
#include <windows.h>
#endif

#include "../../core/choice.h"
#include "../../core/failure.h"
#include "network.h"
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

struct Engine::State {
  struct Job {  // what one call needs of its own, so that a call can copy while another one computes
    Buf in[2], out, motion;
    std::vector<VkCommandBuffer> pieces;  // of the commands for a frame; one without a gap
    VkFence done;
    VkQueryPool times;
    bool busy = false;
    int number = 0;
  };
  static constexpr int kJobs = 3;
  static constexpr uint32_t kStamps = 512;
  using Turn = std::pair<uint64_t, float>;  // number of the first frame, time

  State(const Model& model, const rife_options& options, const rife_video& v);
  Job& take(Turn turn);
  void give_back(Job& job);
  int slot_of(uint64_t id, int keep, bool& is_new);
  double compute(Job& job, const rife_frame& a, const rife_frame& b, float t, int level, float& ran_at, AHardwareBuffer* out);

  std::unique_ptr<Network> make_network(Size picture);
  class Recording;
  void submit_pieces(Job& job, size_t pieces);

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
  };
  std::vector<Speed> speeds;  // of the levels
  struct Run {                // of a network, whose flow and mask are still there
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
  uint64_t calls = 0;

  // The pieces of a frame are submitted without `order`, but the frames keep it: each has a turn, and one without a gap goes when no other has pieces left
  std::atomic<float> gap{0};  // rife_set_gap
  std::mutex turn_mutex;
  std::condition_variable turn_change;
  uint64_t turn = 0, next_turn = 0;  // of frames in pieces: whose pieces are submitted now, and the first one that nobody has yet
  Clock::time_point quiet_until;     // the end of the last gap. Belongs to the frame whose turn it is, like the sleeper
  Sleeper sleeper;

  std::mutex jobs_mutex;
  std::condition_variable jobs_change;
  std::multiset<Turn> waiting;
  Job jobs[kJobs];

  std::mutex choice_mutex;
  std::unique_ptr<LevelChoice> choice;  // with options.realtime
};

Engine::State::State(const Model& model, const rife_options& options, const rife_video& v)
    : vk(options.gpu, options.cache ? options.cache : ""), frames(vk, v, model.filter), weights(vk, model), realtime(options.realtime), off(options.off) {
  std::fill(std::begin(held), std::end(held), kNone);
#ifdef __ANDROID__
  if (options.gpu_megahertz > 0) limit_clock(options.gpu_megahertz);
#endif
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
    speeds.push_back({it->get(), l.block});
  }
  for (int i = 0; i < kJobs; ++i) {
    Job& j = jobs[i];
    j.number = i;
    for (Buf& b : j.in) b = vk.buffer(frames.bytes, true);
    j.out = vk.buffer(frames.words * 4, true), j.motion = vk.buffer(frames.motion.size, true);
    j.done = vk.fence(), j.times = vk.timestamps(kStamps);
  }
}

std::unique_ptr<Network> Engine::State::make_network(Size picture) {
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

const Engine::State::Interval* Engine::State::before(const Interval& i) const {  // the one that ends where it begins; none after a cut or a jump
  for (const Interval& o : intervals)
    if (o.b == i.a && &o != &i) return &o;
  return nullptr;
}

// What an interval costs is decided when its first output is wanted. One output only, as between 50 and 60 frames per second, is best computed at its own time.
// In playback, fast motion between the last frames whose motion is known speaks for a run per output too; files look at the interval itself
// (Engine::interpolate)
Engine::State::Interval& Engine::State::interval(uint64_t a, uint64_t b) {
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
int Engine::State::slot_of(uint64_t id, int keep, bool& is_new) {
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
Engine::State::Job& Engine::State::take(Turn turn) {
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

void Engine::State::give_back(Job& job) {
  const std::lock_guard<std::mutex> lock(jobs_mutex);
  job.busy = false;
  jobs_change.notify_all();
}

Engine::Engine(const Model& model, const rife_options& options, const rife_video& video) : state_(new State(model, options, video)) {
  if (!options.realtime) return;
  // First with a time between the frames, from a run in the middle and from one of its own, and with the middle, which all take different kernels: that
  // compiles them and wakes the GPU up. Of the next three the shortest counts, as other programs may be using the GPU
  State& s = *state_;
  std::vector<char> grey(s.frames.bytes, 64), out(s.frames.bytes);
  rife_frame a{}, b{};
  rife_output o{};
  for (int i = 0; i < 3; ++i) {
    a.plane[i] = b.plane[i] = grey.data(), o.plane[i] = out.data();
    a.stride[i] = b.stride[i] = o.stride[i] = static_cast<ptrdiff_t>(s.frames.plane[i].size.w) * s.frames.plane[i].bytes;
  }
  uint64_t id = kNone;
  const float times[] = {0.25f, 0.25f, 0.5f, 0.5f, 0.5f, 0.5f};
  constexpr int kFirst = 3;
  std::vector<double> alone(s.speeds.size());
  for (int run = 0; run < 6; ++run)
    for (int l = 0; l < static_cast<int>(s.speeds.size()); ++l) {
      a.id = --id, b.id = --id;
      s.intervals = {{a.id, b.id, run == 1}};
      const double ms = interpolate(a, b, times[run], l, o);
      alone[l] = run > kFirst ? std::min(alone[l], ms) : ms;
    }
  s.intervals.clear();
  s.choice = std::make_unique<LevelChoice>(alone);
}

Engine::~Engine() = default;

// The commands for a frame: one submission, or pieces of about kPiece ms. How long a launch takes changes with the clock of the GPU and with what else it
// does, so frames in pieces are timed launch by launch, for the next one
class Engine::State::Recording {
 public:
  Recording(Vulkan& vulkan, Job& j, bool in_pieces) : vk(vulkan), job(j), cut(in_pieces) { begin(); }
  VkCommandBuffer commands() const { return job.pieces[pieces - 1]; }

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
    stamp();
    vk.end(commands());
  }
  // When the GPU is done: ms that it worked
  double finish() {
    std::vector<uint64_t> ticks(stamps);
    Vulkan::check(vk.GetQueryPoolResults(vk.dev, job.times, 0, stamps, ticks.size() * 8, ticks.data(), 8, VK_QUERY_RESULT_64_BIT | VK_QUERY_RESULT_WAIT_BIT),
                  "timestamps");
    double all = 0;
    for (const Part& p : parts) {
      const double ms = static_cast<double>(ticks[p.end] - ticks[p.end - 1]) * vk.d.tick_ns / 1e6;
      for (const auto& took : p.launches) *took = static_cast<float>(ms / static_cast<double>(p.launches.size()));
      all += ms;
    }
    return all;
  }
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
    if (pieces == 1) vk.CmdResetQueryPool(commands(), job.times, 0, kStamps);
    vk.CmdWriteTimestamp(commands(), VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, job.times, stamps++);
  }
  void stamp() {
    vk.CmdWriteTimestamp(commands(), VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, job.times, stamps);
    parts.push_back({stamps++, std::move(since)});
    since.clear();
  }

  Vulkan& vk;
  Job& job;
  const bool cut;
  float length = 0;  // of the piece so far, ms
  uint32_t stamps = 0;
  std::vector<std::shared_ptr<float>> since;  // the launches since the last timestamp
  std::vector<Part> parts;
};

// In the turn of the frame. A piece starts when the one before is done and the gap behind it is over
void Engine::State::submit_pieces(Job& job, size_t pieces) {
  for (size_t i = 0; i < pieces; ++i) {
    sleeper.until(quiet_until);
    const Clock::time_point start = Clock::now();
    vk.enqueue(job.pieces[i], job.done);
    vk.wait(job.done);
    const Clock::time_point now = Clock::now();
    quiet_until = now + std::chrono::duration_cast<Clock::duration>((now - start) * gap.load());
  }
}

// `ran_at`: for which time the network has run. out: where the frame goes instead of the job's own memory, or none
double Engine::State::compute(Job& job, const rife_frame& a, const rife_frame& b, float t, int level, float& ran_at, AHardwareBuffer* out) {
  const Speed& speed = speeds[level];
  std::unique_lock<std::mutex> lock(order);
  if (!speed.sized->network) speed.sized->network = make_network(speed.sized->size);
  ++calls;
  const size_t kernels = vk.pipelines().size();
  const bool in_pieces = gap > 0 && speed.sized->network->only_gpu();
  Recording work(vk, job, in_pieces);
  int slots[2] = {-1, -1};
  const rife_frame* const pair[2] = {&a, &b};
  // the one that is kept first, so that the other one does not push it out
  const int first = std::find(std::begin(held), std::end(held), b.id) != std::end(held) ? 1 : 0;
  for (const int i : {first, 1 - first}) {
    const rife_frame& f = *pair[i];
    bool is_new = false;
    const int slot = slots[i] = slot_of(f.id, slots[1 - i], is_new);
    if (is_new) {
      const VkCommandBuffer c = work.commands();
      size_t at = 0;
#ifdef __ANDROID__
      if (f.buffer) system_buffers().read(c, job.number, i, f.buffer, slot);
#endif
      for (int p = 0; p < 3 && !f.buffer; ++p) {
        const Frames::Plane& plane = frames.plane[p];
        const size_t row = static_cast<size_t>(plane.size.w) * plane.bytes;
        copy_rows(job.in[i].host + at, static_cast<ptrdiff_t>(row), static_cast<const char*>(f.plane[p]), f.stride[p], row, plane.size.h);
        vk.copy(c, job.in[i], at, frames.slot[slot].plane[p]);
        at += row * plane.size.h;
      }
      vk.barrier(c);
      for (const Launch& l : frames.prepare(slot)) work.add(l);
      for (const auto& n : networks) n->encoded[slot] = kNone;
    }
    if (speed.sized->encoded[slot] != f.id) {
      for (const Launch& l : speed.sized->network->encode(slot, f.full_range != 0)) work.add(l);
      speed.sized->encoded[slot] = f.id;
    }
  }
  Network& network = *speed.sized->network;
  Interval& now = interval(a.id, b.id);
  if (std::find(now.times.begin(), now.times.end(), t) == now.times.end()) now.times.push_back(t);
  ran_at = now.alone ? t : Network::kMiddle;
  const Run wanted = {speed.sized, speed.block, a.id, b.id, ran_at};
  if (!(wanted == run))
    for (const Launch& l : network.flow_at(slots[0], slots[1], ran_at, speed.block)) work.add(l);
  run = wanted;
  for (const Launch& l : network.output(slots[0], slots[1], t, ran_at, speed.block, a.chroma_location)) work.add(l);
  const VkCommandBuffer c = work.commands();
  vk.barrier(c);
#ifdef __ANDROID__
  if (out) system_buffers().write(c, job.number, out, a.chroma_location);
#endif
  const VkBufferCopy all = {0, 0, frames.words * 4};
  if (!out) vk.CmdCopyBuffer(c, frames.output.b, job.out.b, 1, &all);
  const VkBufferCopy lengths = {0, 0, frames.motion.size};
  vk.CmdCopyBuffer(c, frames.motion.b, job.motion.b, 1, &lengths);
  vk.barrier(c);
  work.end();
  const bool compiled = vk.pipelines().size() > kernels;
  if (in_pieces) {
    vk.send_setup();
    if (compiled) vk.save_cache();
    uint64_t mine = 0;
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
    submit_pieces(job, work.pieces);
  } else {
    {
      std::unique_lock<std::mutex> l(turn_mutex);
      turn_change.wait(l, [&] { return turn == next_turn; });
    }
    vk.submit(job.pieces.front(), job.done);
    try {
      network.meanwhile();
    } catch (...) {
      vk.wait(job.done);  // the job may be used again
      throw;
    }
    if (compiled) vk.save_cache();
    lock.unlock();
    vk.wait(job.done);
  }
  lock.lock();
  const double ms = work.finish();
  const float* const motions = reinterpret_cast<const float*>(job.motion.host);
  constexpr int kPlaces = Frames::kMotions[0] * Frames::kMotions[1];
  const Size shown = frames.plane[0].size;
  interval(a.id, b.id).motion = std::accumulate(motions, motions + kPlaces, 0.0) / kPlaces * 1080 / std::min(shown.h, shown.w);
  lock.unlock();
  if (choice) {
    const std::lock_guard<std::mutex> lock(choice_mutex);
    choice->add(level, a.id, b.id, ms, std::chrono::steady_clock::now());
  }
  return ms;
}

double Engine::interpolate(const rife_frame& a, const rife_frame& b, float t, int level, const rife_output& out) {
  State& s = *state_;
  State::Job& job = s.take({a.id, t});
  struct GiveBack {
    State& s;
    State::Job& job;
    ~GiveBack() { s.give_back(job); }
  } const give_back{s, job};
  float ran_at = 0;
  double ms = s.compute(job, a, b, t, level, ran_at, out.buffer);
  if (!s.realtime && ran_at != t) {
    bool again = false;
    {
      const std::lock_guard<std::mutex> lock(s.order);
      State::Interval& now = s.interval(a.id, b.id);
      again = now.motion > Network::kFast;
      now.alone |= again;
    }
    if (again) ms += s.compute(job, a, b, t, level, ran_at, out.buffer);
  }
  for (int p = 0; p < 3 && !out.buffer; ++p) {
    const Frames::Plane& plane = s.frames.plane[p];
    copy_rows(static_cast<char*>(out.plane[p]), out.stride[p], job.out.host + static_cast<size_t>(plane.at) * 4, static_cast<ptrdiff_t>(plane.row_words) * 4,
              static_cast<size_t>(plane.size.w) * plane.bytes, plane.size.h);
  }
  return ms;
}

double Engine::milliseconds(int level) const {
  const std::lock_guard<std::mutex> lock(state_->choice_mutex);
  return state_->choice ? state_->choice->milliseconds(level) : 0;
}

void Engine::set_gap(float gap) { state_->gap = gap; }

int Engine::pick(double most, int best) const {
  const std::lock_guard<std::mutex> lock(state_->choice_mutex);
  return state_->choice ? state_->choice->pick(most, best, std::chrono::steady_clock::now()) : best;
}

std::vector<Engine::Gpu> Engine::gpus() { return Vulkan::gpus(); }
