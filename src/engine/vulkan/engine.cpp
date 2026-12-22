// The network with Vulkan: frames of the host in and out, one submission per output frame.
#include "../engine.h"

#include <algorithm>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <mutex>

#include "../../core/failure.h"
#include "network.h"

namespace {

#ifdef RIFE_EMULATED
// For tests on Mesa's Vulkan for the CPU: which matrix step the kernels write out. RIFE_STEP: 64, 16 or plain
const Device* emulated() {
  static Device d;
  const char* const given = std::getenv("RIFE_STEP");
  const std::string step = given ? given : "16";
  d.M = d.N = step == "64" ? 64 : 16;
  d.lanes = step == "64" ? 64 : 32;
  d.fp32_sums = step == "16";
  d.plain = step == "plain";
  return &d;
}
#else
const Device* emulated() { return nullptr; }
#endif

}  // namespace

struct Engine::State {
  struct Job {  // what one call needs of its own, so that a call can copy while another one computes
    Buf in[2], out;
    VkCommandBuffer commands;
    VkFence done;
    VkQueryPool times;
    bool busy = false;
  };
  static constexpr int kJobs = 3;
  static constexpr uint64_t kNone = ~uint64_t{0};

  State(const Model& model, const rife_options& options, const rife_video& v);
  int slot_of(const rife_frame& f, int keep, bool& is_new);
  Job& take();
  void give_back(Job& job);

  rife_video video;
  Vulkan vk;
  Network net;
  std::vector<Program> encode;   // per slot
  std::vector<Program> between;  // [level][slot of a][slot of b]
  Program& program(int level, int a, int b) { return between[(level * Network::kSlots + a) * Network::kSlots + b]; }

  std::mutex order;  // of the submissions: the frames in the slots change with them
  uint64_t held[Network::kSlots];
  uint64_t used[Network::kSlots] = {};  // when, in calls
  uint64_t calls = 0;

  std::mutex jobs_mutex;
  std::condition_variable job_free;
  Job jobs[kJobs];

  // Time of a level = what it took when the model was opened x how much slower than that the last calls were
  mutable std::mutex time_mutex;
  std::vector<double> alone;
  double load = 1;
};

Engine::State::State(const Model& model, const rife_options& options, const rife_video& v)
    : video(v), vk(options.gpu, options.cache ? options.cache : "", emulated()), net(vk, model, v.height, v.width) {
  if (v.bits != 8 || v.subsample_x || v.subsample_y) throw Failure(RIFE_BAD_ARGUMENT, "this version takes RGB with 8 bits only");
  std::fill(std::begin(held), std::end(held), kNone);
  for (int s = 0; s < Network::kSlots; ++s) net.encode(encode.emplace_back(), s);
  for (const Level& l : model.levels)
    for (int a = 0; a < Network::kSlots; ++a)
      for (int b = 0; b < Network::kSlots; ++b) {
        between.emplace_back();
        if (a != b) net.interpolate(between.back(), a, b, l.block);
      }
  const size_t bytes = static_cast<size_t>(v.width) * v.height * 4;
  for (Job& j : jobs) {
    for (Buf& b : j.in) b = vk.buffer(bytes, true);
    j.out = vk.buffer(bytes, true);
    j.commands = vk.commands(), j.done = vk.fence(), j.times = vk.timestamps(2);
  }
  vk.save_cache();
}

// The slot that holds the frame, or the one that was not needed for the longest time
int Engine::State::slot_of(const rife_frame& f, int keep, bool& is_new) {
  int slot = -1;
  for (int s = 0; s < Network::kSlots; ++s)
    if (held[s] == f.id) slot = s;
  is_new = slot < 0;
  for (int s = 0; is_new && s < Network::kSlots; ++s)
    if (s != keep && (slot < 0 || used[s] < used[slot])) slot = s;
  held[slot] = f.id, used[slot] = calls;
  return slot;
}

Engine::State::Job& Engine::State::take() {
  std::unique_lock<std::mutex> lock(jobs_mutex);
  Job* job = nullptr;
  job_free.wait(lock, [&] {
    for (Job& j : jobs)
      if (!j.busy) job = &j;
    return job != nullptr;
  });
  job->busy = true;
  return *job;
}

void Engine::State::give_back(Job& job) {
  const std::lock_guard<std::mutex> lock(jobs_mutex);
  job.busy = false;
  job_free.notify_one();
}

Engine::Engine(const Model& model, const rife_options& options, const rife_video& video) : state_(new State(model, options, video)) {
  // Every level once to wake the GPU up, then to measure it
  State& s = *state_;
  std::vector<uint8_t> grey(static_cast<size_t>(video.width) * video.height, 128), out(grey.size());
  rife_frame a{}, b{};
  rife_output o{};
  for (int i = 0; i < 3; ++i) a.plane[i] = b.plane[i] = grey.data(), o.plane[i] = out.data(), a.stride[i] = b.stride[i] = o.stride[i] = video.width;
  s.alone.assign(model.levels.size(), 0);
  for (int run = 0; run < 2; ++run)
    for (int l = 0; l < static_cast<int>(model.levels.size()); ++l) {
      a.id = State::kNone - 1 - 2 * run, b.id = a.id - 1;
      s.load = 1, s.alone[l] = 0;
      interpolate(a, b, 0.5f, l, o);
    }
  s.load = 1;
  std::fill(std::begin(s.held), std::end(s.held), State::kNone);
}

Engine::~Engine() = default;

void Engine::interpolate(const rife_frame& a, const rife_frame& b, float t, int level, const rife_output& out) {
  State& s = *state_;
  const Vulkan& vk = s.vk;
  State::Job& job = s.take();
  struct GiveBack {
    State& s;
    State::Job& job;
    ~GiveBack() { s.give_back(job); }
  } const give_back{s, job};
  const int w = s.video.width, h = s.video.height;
  const VkBufferImageCopy all = {0, 0, 0, {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1}, {0, 0, 0}, {static_cast<uint32_t>(w), static_cast<uint32_t>(h), 1}};
  {
    const std::lock_guard<std::mutex> lock(s.order);
    ++s.calls;
    const VkCommandBuffer c = job.commands;
    vk.begin(c);
    vk.barrier(c);
    vk.CmdResetQueryPool(c, job.times, 0, 2);
    vk.CmdWriteTimestamp(c, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, job.times, 0);
    int slots[2] = {-1, -1};
    const rife_frame* const frames[2] = {&a, &b};
    // the one that is kept first, so that the other one does not push it out
    const int first = std::find(std::begin(s.held), std::end(s.held), b.id) != std::end(s.held) ? 1 : 0;
    for (const int i : {first, 1 - first}) {
      bool is_new = false;
      slots[i] = s.slot_of(*frames[i], slots[1 - i], is_new);
      if (!is_new) continue;
      uint8_t* to = reinterpret_cast<uint8_t*>(job.in[i].host);
      for (int y = 0; y < h; ++y) {
        const auto row = [&](int p) { return static_cast<const uint8_t*>(frames[i]->plane[p]) + y * frames[i]->stride[p]; };
        const uint8_t *red = row(0), *green = row(1), *blue = row(2);
        for (int x = 0; x < w; ++x, to += 4) to[0] = blue[x], to[1] = green[x], to[2] = red[x], to[3] = 0;
      }
      vk.CmdCopyBufferToImage(c, job.in[i].b, s.net.frame[slots[i]].i, VK_IMAGE_LAYOUT_GENERAL, 1, &all);
      vk.barrier(c);
      for (const Launch& l : s.encode[slots[i]]) vk.record(c, l);
    }
    Program& p = s.program(level, slots[0], slots[1]);
    Network::set_time(p, t);
    for (const Launch& l : p) vk.record(c, l);
    vk.barrier(c);
    vk.CmdCopyImageToBuffer(c, s.net.output.i, VK_IMAGE_LAYOUT_GENERAL, job.out.b, 1, &all);
    vk.barrier(c);
    vk.CmdWriteTimestamp(c, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, job.times, 1);
    vk.submit(c, job.done);
  }
  vk.wait(job.done);
  uint64_t ticks[2] = {};
  Vulkan::check(vk.GetQueryPoolResults(vk.dev, job.times, 0, 2, sizeof(ticks), ticks, 8, VK_QUERY_RESULT_64_BIT | VK_QUERY_RESULT_WAIT_BIT), "timestamps");
  {
    const double ms = static_cast<double>(ticks[1] - ticks[0]) * vk.d.tick_ns / 1e6;
    const std::lock_guard<std::mutex> lock(s.time_mutex);
    if (s.alone[level] == 0) s.alone[level] = ms;
    s.load += 0.1 * (ms / s.alone[level] - s.load);
  }
  const uint8_t* from = reinterpret_cast<const uint8_t*>(job.out.host);
  for (int y = 0; y < h; ++y) {
    const auto row = [&](int p) { return static_cast<uint8_t*>(out.plane[p]) + y * out.stride[p]; };
    uint8_t *red = row(0), *green = row(1), *blue = row(2);
    for (int x = 0; x < w; ++x, from += 4) blue[x] = from[0], green[x] = from[1], red[x] = from[2];
  }
}

double Engine::milliseconds(int level) const {
  const std::lock_guard<std::mutex> lock(state_->time_mutex);
  return state_->alone[level] * state_->load;
}

std::vector<Engine::Gpu> Engine::gpus() { return Vulkan::gpus(); }
