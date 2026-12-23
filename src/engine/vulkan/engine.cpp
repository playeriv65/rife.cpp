// The network with Vulkan: frames of the host in and out, one submission per output frame.
#include "../engine.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <memory>
#include <mutex>
#include <numeric>
#include <set>

#include "../../core/choice.h"
#include "../../core/compare.h"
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

}  // namespace

struct Engine::State {
  struct Job {  // what one call needs of its own, so that a call can copy while another one computes
    Buf in[2], out, motion, cells;
    VkCommandBuffer commands;
    VkFence done;
    VkQueryPool times;
    bool busy = false;
    int number = 0;
  };
  static constexpr int kJobs = 3;
  using Turn = std::pair<uint64_t, float>;  // number of the first frame, time

  State(const Model& model, const rife_options& options, const rife_video& v);
  Job& take(Turn turn);
  void give_back(Job& job);
  struct GiveBack {
    State& s;
    Job& job;
    ~GiveBack() { s.give_back(job); }
  };
  int slot_of(uint64_t id, int keep, bool& is_new);
  int place(Job& job, int i, const rife_frame& f, int keep);
  void deliver(Job& job, AHardwareBuffer* out, int chroma_location);
  void begin(const Job& job) const;
  void end(const Job& job);
  double finish(const Job& job) const;
  void hand_over(const Job& job, const rife_output& out) const;
  // Of a pair the one that is kept goes first, so that the other one does not push it out
  int first_of(const rife_frame& a, const rife_frame& b) const {
    return a.id != b.id && std::find(std::begin(held), std::end(held), b.id) != std::end(held) ? 1 : 0;
  }
  double compute(Job& job, const rife_frame& a, const rife_frame& b, float t, int level, float& ran_at, AHardwareBuffer* out);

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
  Cells cells[Frames::kSlots];         // of the frames `cells_of`
  uint64_t cells_of[Frames::kSlots];
  uint64_t calls = 0;

  std::mutex jobs_mutex;
  std::condition_variable jobs_change;
  std::multiset<Turn> waiting;
  Job jobs[kJobs];

  std::mutex choice_mutex;
  std::unique_ptr<LevelChoice> choice;  // with options.realtime
};

Engine::State::State(const Model& model, const rife_options& options, const rife_video& v)
    : vk(options.gpu, options.cache ? options.cache : ""), frames(vk, v, model.filter), weights(vk, model), realtime(options.realtime), off(options.off) {
  std::fill(std::begin(held), std::end(held), kNone), std::fill(std::begin(cells_of), std::end(cells_of), kNone);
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
    j.commands = vk.commands(), j.done = vk.fence(), j.times = vk.timestamps(2);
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
    a.stride[i] = b.stride[i] = o.stride[i] = static_cast<ptrdiff_t>(s.frames.plane[i].given.w) * s.frames.plane[i].bytes;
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

void Engine::State::begin(const Job& job) const {
  vk.begin(job.commands);
  vk.barrier(job.commands);
  vk.CmdResetQueryPool(job.commands, job.times, 0, 2);
  vk.CmdWriteTimestamp(job.commands, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, job.times, 0);
}
void Engine::State::end(const Job& job) {
  vk.barrier(job.commands);
  vk.CmdWriteTimestamp(job.commands, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, job.times, 1);
  vk.end(job.commands);
  vk.submit(job.commands, job.done);
}
double Engine::State::finish(const Job& job) const {  // waits; the time between the two in milliseconds
  vk.wait(job.done);
  uint64_t ticks[2] = {};
  Vulkan::check(vk.GetQueryPoolResults(vk.dev, job.times, 0, 2, sizeof(ticks), ticks, 8, VK_QUERY_RESULT_64_BIT | VK_QUERY_RESULT_WAIT_BIT), "timestamps");
  return static_cast<double>(ticks[1] - ticks[0]) * vk.d.tick_ns / 1e6;
}

// Records: the frame into a slot, if none has it. `i`: 0 or 1, a job takes two; keep: the slot of the other one
int Engine::State::place(Job& job, int i, const rife_frame& f, int keep) {
  bool is_new = false;
  const int slot = slot_of(f.id, keep, is_new);
  if (!is_new) return slot;
  const VkCommandBuffer c = job.commands;
#ifdef __ANDROID__
  if (f.buffer) system_buffers().read(c, job.number, i, f.buffer, slot);
#endif
  size_t at = 0;
  for (int p = 0; p < 3 && !f.buffer; ++p) {
    const Frames::Plane& plane = frames.plane[p];
    const size_t row = static_cast<size_t>(plane.given.w) * plane.bytes;
    copy_rows(job.in[i].host + at, static_cast<ptrdiff_t>(row), static_cast<const char*>(f.plane[p]), f.stride[p], row, plane.given.h);
    vk.copy(c, job.in[i], at, frames.scaled() ? frames.whole[p] : frames.slot[slot].plane[p]);
    at += row * plane.given.h;
  }
  vk.barrier(c);
  if (frames.scaled() && !f.buffer)
    for (const Launch& l : frames.scale(slot, f.chroma_location)) vk.record(c, l);
  for (const Launch& l : frames.prepare(slot)) vk.record(c, l);
  for (const auto& n : networks) n->encoded[slot] = kNone;
  return slot;
}

// Records: the planes in frames.output to where the frame goes: out, or the job's own memory without one
void Engine::State::deliver(Job& job, AHardwareBuffer* out, int chroma_location) {
#ifdef __ANDROID__
  if (out) system_buffers().write(job.commands, job.number, out, chroma_location);
#else
  (void)chroma_location;
#endif
  const VkBufferCopy all = {0, 0, frames.words * 4};
  if (!out) vk.CmdCopyBuffer(job.commands, frames.output.b, job.out.b, 1, &all);
}

// The planes that `deliver` has left in the job's memory, when it is done
void Engine::State::hand_over(const Job& job, const rife_output& out) const {
  for (int p = 0; p < 3 && !out.buffer; ++p) {
    const Frames::Plane& plane = frames.plane[p];
    copy_rows(static_cast<char*>(out.plane[p]), out.stride[p], job.out.host + static_cast<size_t>(plane.at) * 4, static_cast<ptrdiff_t>(plane.row_words) * 4,
              static_cast<size_t>(plane.size.w) * plane.bytes, plane.size.h);
  }
}

// `ran_at`: for which time the network has run. out: where the frame goes instead of the job's own memory, or none
double Engine::State::compute(Job& job, const rife_frame& a, const rife_frame& b, float t, int level, float& ran_at, AHardwareBuffer* out) {
  const Speed& speed = speeds[level];
  {
    const std::lock_guard<std::mutex> lock(order);
    if (!speed.sized->network) speed.sized->network = make_network(speed.sized->size);
    ++calls;
    const size_t kernels = vk.pipelines().size();
    const VkCommandBuffer c = job.commands;
    begin(job);
    int slots[2] = {-1, -1};
    const rife_frame* const pair[2] = {&a, &b};
    const int first = first_of(a, b);
    for (const int i : {first, 1 - first}) {
      const rife_frame& f = *pair[i];
      const int slot = slots[i] = place(job, i, f, slots[1 - i]);
      if (speed.sized->encoded[slot] != f.id) {
        for (const Launch& l : speed.sized->network->encode(slot, f.full_range != 0)) vk.record(c, l);
        speed.sized->encoded[slot] = f.id;
      }
    }
    Network& network = *speed.sized->network;
    Interval& now = interval(a.id, b.id);
    if (std::find(now.times.begin(), now.times.end(), t) == now.times.end()) now.times.push_back(t);
    ran_at = now.alone ? t : Network::kMiddle;
    const Run wanted = {speed.sized, speed.block, a.id, b.id, ran_at};
    if (!(wanted == run))
      for (const Launch& l : network.flow_at(slots[0], slots[1], ran_at, speed.block)) vk.record(c, l);
    run = wanted;
    for (const Launch& l : network.output(slots[0], slots[1], t, ran_at, speed.block, a.chroma_location)) vk.record(c, l);
    vk.barrier(c);
    deliver(job, out, a.chroma_location);
    const VkBufferCopy lengths = {0, 0, frames.motion.size};
    vk.CmdCopyBuffer(c, frames.motion.b, job.motion.b, 1, &lengths);
    end(job);
    try {
      speed.sized->network->meanwhile();
    } catch (...) {
      vk.wait(job.done);  // the job may be used again
      throw;
    }
    if (vk.pipelines().size() > kernels) vk.save_cache();
  }
  const double ms = finish(job);
  {
    const float* const lengths = reinterpret_cast<const float*>(job.motion.host);
    constexpr int kPlaces = Frames::kMotions[0] * Frames::kMotions[1];
    const Size shown = frames.plane[0].size;
    const std::lock_guard<std::mutex> lock(order);
    interval(a.id, b.id).motion = std::accumulate(lengths, lengths + kPlaces, 0.0) / kPlaces * 1080 / std::min(shown.h, shown.w);
  }
  if (choice) {
    const std::lock_guard<std::mutex> lock(choice_mutex);
    choice->add(level, a.id, b.id, ms, std::chrono::steady_clock::now());
  }
  return ms;
}

double Engine::interpolate(const rife_frame& a, const rife_frame& b, float t, int level, const rife_output& out) {
  State& s = *state_;
  State::Job& job = s.take({a.id, t});
  const State::GiveBack give_back{s, job};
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
  s.hand_over(job, out);
  return ms;
}

double Engine::pass(const rife_frame& a, const rife_output& out) {
  State& s = *state_;
  const Vulkan& vk = s.vk;
  State::Job& job = s.take({a.id, 0.f});
  const State::GiveBack give_back{s, job};
  {
    const std::lock_guard<std::mutex> lock(s.order);
    ++s.calls;
    s.begin(job);
    const int slot = s.place(job, 0, a, -1);
    for (int p = 0; p < 3; ++p) {
      const Frames::Plane& plane = s.frames.plane[p];
      vk.copy(job.commands, s.frames.slot[slot].plane[p], s.frames.output, static_cast<size_t>(plane.at) * 4, plane.row_words * 4 / plane.bytes);
    }
    vk.barrier(job.commands);
    s.deliver(job, out.buffer, a.chroma_location);
    s.end(job);
  }
  const double ms = s.finish(job);
  s.hand_over(job, out);
  return ms;
}

rife_change Engine::compare(const rife_frame& a, const rife_frame& b) {
  State& s = *state_;
  Vulkan& vk = s.vk;
  State::Job& job = s.take({a.id, 0.f});
  const State::GiveBack give_back{s, job};
  const std::lock_guard<std::mutex> lock(s.order);
  ++s.calls;
  const VkCommandBuffer c = job.commands;
  vk.begin(c);
  vk.barrier(c);
  int slots[2] = {-1, -1};
  bool measured[2] = {};
  const rife_frame* const pair[2] = {&a, &b};
  for (const int i : {s.first_of(a, b), 1 - s.first_of(a, b)}) {
    const int slot = slots[i] = s.place(job, i, *pair[i], slots[1 - i]);
    if (s.cells_of[slot] == pair[i]->id) continue;
    for (const Launch& l : s.frames.shrink(slot, i)) vk.record(c, l);
    measured[i] = true;
  }
  if (measured[0] || measured[1]) {
    if (!job.cells.b) job.cells = vk.buffer(s.frames.cells.size, true);
    const VkBufferCopy all = {0, 0, s.frames.cells.size};
    vk.barrier(c);
    vk.CmdCopyBuffer(c, s.frames.cells.b, job.cells.b, 1, &all);
    vk.barrier(c);
    vk.end(c);
    vk.submit(c, job.done);
    vk.wait(job.done);
  } else {
    vk.end(c);
  }
  const int size = Cells::size(s.frames.video), h = s.frames.video.height / size, w = s.frames.video.width / size;
  for (int i = 0; i < 2; ++i)
    if (measured[i]) {
      const float* const from = reinterpret_cast<const float*>(job.cells.host) + static_cast<size_t>(i) * h * w;
      s.cells[slots[i]] = {h, w, std::vector<float>(from, from + static_cast<size_t>(h) * w)}, s.cells_of[slots[i]] = pair[i]->id;
    }
  return ::compare(s.cells[slots[0]], s.cells[slots[1]]);
}

double Engine::milliseconds(int level) const {
  const std::lock_guard<std::mutex> lock(state_->choice_mutex);
  return state_->choice ? state_->choice->milliseconds(level) : 0;
}

int Engine::pick(double most, int best) const {
  const std::lock_guard<std::mutex> lock(state_->choice_mutex);
  return state_->choice ? state_->choice->pick(most, best, std::chrono::steady_clock::now()) : best;
}

std::vector<Engine::Gpu> Engine::gpus() { return Vulkan::gpus(); }
