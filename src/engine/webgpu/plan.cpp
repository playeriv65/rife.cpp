// The network for WebGPU, as data. ../vulkan/network.cpp decides which buffers, images and launches there are; here the class Vulkan that it talks to has another
// body, which only passes them on to a host outside of WebAssembly (web/src/engine.ts). That one makes the WebGPU objects and records the launches of a call,
// whose list `rife_web_interpolate` returns. Nothing in here waits for a GPU.
#include <algorithm>
#include <cstdint>
#include <cstring>
#include <deque>
#include <memory>
#include <string>
#include <vector>

#include "../../core/failure.h"
#include "../vulkan/network.h"

#define HOST(name) __attribute__((import_module("host"), import_name(#name))) extern "C" void host_##name
#define EXPORT(name) extern "C" __attribute__((export_name(#name)))

HOST(buffer)(uint32_t id, uint32_t bytes);
// memory, at: how a launch names the image when it writes it: as a buffer with this number, from this byte on. No such buffer is made, the kernels for WebGPU write
// images; memory 0: only the image itself is named
HOST(image)(uint32_t id, int w, int h, int format, uint32_t memory, uint32_t at);
HOST(write)(uint32_t buffer, const void* data, uint32_t bytes);
struct Binding {
  uint32_t kind, id, at;  // VkDescriptorType, first byte
};
HOST(launch)(uint32_t id, const char* kernel, const int* constants, int constant_count, const Binding* binds, int bind_count, const char* role);

namespace {

template <class T>
T handle(uint32_t id) {
  return reinterpret_cast<T>(static_cast<uintptr_t>(id));
}
template <class T>
uint32_t number(T h) {
  return static_cast<uint32_t>(reinterpret_cast<uintptr_t>(h));
}
uint32_t made = 0;  // objects so far: their numbers begin with 1

}  // namespace

Vulkan::Vulkan(int, const std::string&, bool) {
  d.plain = true, d.M = d.N = 16, d.lanes = 32;  // as Vulkan does for a GPU without matrix units
}
Vulkan::~Vulkan() = default;

Buf Vulkan::buffer(size_t size, bool) {
  Buf b;
  b.size = std::max<size_t>(tiles(static_cast<int>(size), 16) * 16, 16), b.b = handle<VkBuffer>(++made);
  host_buffer(made, b.size);
  return b;
}

Img Vulkan::image(int w, int h, VkFormat format, int texel, bool, size_t*) {
  Img i;
  i.i = handle<VkImage>(++made), i.v = handle<VkImageView>(made), i.w = w, i.h = h, i.texel = texel;
  host_image(made, w, h, format, 0, 0);
  return i;
}

std::vector<Img> Vulkan::images(int w, int h, const std::vector<Texel>& texels, Buf* whole) {
  std::vector<Img> all;
  size_t end = 0;
  for (const Texel& t : texels) {
    Img i;
    i.w = w, i.h = h, i.texel = t.bytes, i.at = end, i.pitch = static_cast<size_t>(tiles(w * t.bytes, 16)) * 16;
    end += i.pitch * h;
    all.push_back(i);
  }
  whole->size = end, whole->b = handle<VkBuffer>(++made);
  for (size_t k = 0; k < all.size(); ++k) {
    Img& i = all[k];
    i.i = handle<VkImage>(++made), i.v = handle<VkImageView>(made);
    host_image(made, w, h, texels[k].format, number(whole->b), i.at);
  }
  return all;
}

VkSampler Vulkan::sampler(SamplerKind kind) { return handle<VkSampler>(kind + 1); }
bool Vulkan::filters(VkFormat, SamplerKind kind) const { return kind != CUBIC; }
void Vulkan::upload(const Buf& b, const void* data, size_t bytes) { host_write(number(b.b), data, bytes); }
size_t Vulkan::tile_heap() const { return 0; }
void Vulkan::refuse(const std::string& why) const { throw Failure(RIFE_NO_DEVICE, "this browser cannot run the engine: " + why); }

Launch Vulkan::launch(const Kernel& kernel, const std::string& role, const std::vector<Bind>& binds, const std::vector<char>& args, uint32_t gx, uint32_t gy,
                      uint32_t gz) {
  std::vector<Binding> b;
  for (const Bind& x : binds) {
    const bool image = x.type == VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER || x.type == VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
    b.push_back({static_cast<uint32_t>(x.type), image ? number(x.image.imageView) : number(x.buffer.buffer), static_cast<uint32_t>(x.buffer.offset)});
  }
  host_launch(++made, kernel.name.c_str(), kernel.constants.data(), static_cast<int>(kernel.constants.size()), b.data(), static_cast<int>(b.size()), role.c_str());
  Launch l{kernel, role, VK_NULL_HANDLE, VK_NULL_HANDLE, handle<VkDescriptorSet>(made), args, {gx, gy, gz}};
  return l;
}

// What network.cpp calls for GPUs that WebGPU does not show: with matrix units, on-chip memory
Buf Vulkan::tile_buffer(size_t, size_t&) { refuse("on-chip memory"); }
void Vulkan::download(const Buf&, void*, size_t) { refuse("waiting"); }
void Vulkan::run(const Program&, const std::function<void()>&) { refuse("waiting"); }
const std::map<std::string, Spirv>& embedded_kernels() {
  static const std::map<std::string, Spirv> none;
  return none;
}

namespace {

constexpr uint64_t kNone = ~uint64_t{0};

// One step of a call for the host: a frame of the caller goes into the planes of a slot, or a launch
struct Step {
  uint32_t launch;    // 0: a frame
  uint32_t args, bytes, groups[3];  // of a frame: `args` is which of the two, `bytes` its slot
};

class Player {
 public:
  Player(Model m, const rife_video& v, const Device& device, bool realtime, int lines, int off)
      : model(std::move(m)), vk(0, ""), frames(set(vk, device), v, model.filter), weights(vk, model), off_(off) {
    for (const Level& l : model.levels_for(v.width, v.height, realtime)) {
      const Size size = picture_size(v, l.lines, lines, model.padding());
      auto it = std::find_if(networks_.begin(), networks_.end(), [&](const auto& n) { return n->size == size; });
      if (it == networks_.end()) networks_.push_back(std::make_unique<Sized>(Sized{size, nullptr, {kNone, kNone, kNone}})), it = networks_.end() - 1;
      speeds.push_back({it->get(), l.block});
    }
    forget();
  }

  void forget() {
    std::fill(std::begin(held_), std::end(held_), kNone);
    for (const auto& n : networks_) std::fill(std::begin(n->encoded), std::end(n->encoded), kNone);
    run_ = {}, intervals_.clear();
  }

  // Every kernel that a level may need is known to the host after this
  void prepare(int level) {
    const struct {
      float t;
      bool alone;
    } kinds[] = {{0.25f, false}, {0.25f, true}, {0.5f, false}};
    uint64_t id = 0;
    for (const auto& kind : kinds) {
      intervals_ = {{id, id + 1, kind.alone}};
      interpolate(id, id + 1, kind.t, level, true);
      id += 2;
    }
    forget();
  }

  // As State::compute of ../vulkan/engine.cpp
  const std::vector<Step>& interpolate(uint64_t a, uint64_t b, float t, int level, bool full_range) {
    steps_.clear(), launches_.clear();
    const Speed& speed = speeds[level];
    if (!speed.sized->network) speed.sized->network = std::make_unique<Network>(vk, weights, frames, speed.sized->size, off_);
    Network& network = *speed.sized->network;
    ++calls_;
    const uint64_t pair[] = {a, b};
    int slots[] = {-1, -1};
    const int first = std::find(std::begin(held_), std::end(held_), b) != std::end(held_) ? 1 : 0;
    for (const int i : {first, 1 - first}) {
      const int slot = slots[i] = place(pair[i], slots[1 - i], i);
      if (speed.sized->encoded[slot] == pair[i]) continue;
      add(network.encode(slot, full_range));
      speed.sized->encoded[slot] = pair[i];
    }
    const float ran_at = interval(a, b, t).alone ? t : Network::kMiddle;
    const Run wanted = {speed.sized, speed.block, a, b, ran_at};
    if (!(wanted == run_)) add(network.flow_at(slots[0], slots[1], ran_at, speed.block));
    run_ = wanted;
    add(network.output(slots[0], slots[1], t, ran_at, speed.block, 1));
    size_t n = 0;
    for (Step& s : steps_)
      if (s.launch) s.args = static_cast<uint32_t>(reinterpret_cast<uintptr_t>(launches_[n++].args.data()));
    return steps_;
  }

  // The mean length of the motion that the last run between two frames has measured (motion.slang), in pixels of the frame
  void moved(uint64_t a, uint64_t b, double pixels) {
    const Size shown = frames.plane[0].size;
    for (Interval& i : intervals_)
      if (i.a == a && i.b == b) i.motion = pixels * 1080 / std::min(shown.h, shown.w);
  }

  const Model model;
  Vulkan vk;
  Frames frames;
  PackedWeights weights;
  struct Sized {
    Size size;
    std::unique_ptr<Network> network;
    uint64_t encoded[Frames::kSlots];
  };
  struct Speed {
    Sized* sized;
    int block;
  };
  std::vector<Speed> speeds;

 private:
  struct Run {
    const Sized* sized = nullptr;
    int block = 0;
    uint64_t a = kNone, b = kNone;
    float t = 0;
    bool operator==(const Run& o) const { return sized == o.sized && block == o.block && a == o.a && b == o.b && t == o.t; }
  };
  struct Interval {
    uint64_t a, b;
    bool alone;
    std::vector<float> times = {};
    double motion = -1;
  };

  static Vulkan& set(Vulkan& vk, const Device& d) {
    vk.d.fp32 = d.fp32, vk.d.busy = d.busy, vk.d.group_memory = d.group_memory;
    return vk;
  }

  void add(const Program& p) {
    for (const Launch& l : p) {
      launches_.push_back(l);
      steps_.push_back({number(l.set), 0, static_cast<uint32_t>(l.args.size()), {l.groups[0], l.groups[1], l.groups[2]}});
    }
  }

  int place(uint64_t id, int keep, int which) {
    int slot = static_cast<int>(std::find(std::begin(held_), std::end(held_), id) - std::begin(held_));
    if (slot < Frames::kSlots) return used_[slot] = calls_, slot;
    slot = -1;
    for (int s = 0; s < Frames::kSlots; ++s)
      if (s != keep && (slot < 0 || used_[s] < used_[slot])) slot = s;
    held_[slot] = id, used_[slot] = calls_;
    steps_.push_back({0, static_cast<uint32_t>(which), static_cast<uint32_t>(slot), {}});
    add(frames.prepare(slot));
    for (const auto& n : networks_) n->encoded[slot] = kNone;
    return slot;
  }

  const Interval* before(const Interval& i) const {
    for (const Interval& o : intervals_)
      if (o.b == i.a && &o != &i) return &o;
    return nullptr;
  }
  Interval& interval(uint64_t a, uint64_t b, float t) {
    auto it = std::find_if(intervals_.begin(), intervals_.end(), [&](const Interval& i) { return i.a == a && i.b == b; });
    if (it == intervals_.end()) {
      if (intervals_.size() == 8) intervals_.pop_front();
      intervals_.push_back({a, b, false}), it = intervals_.end() - 1;
      const Interval* last = before(*it);
      it->alone = (off_ & RIFE_SHARED_RUN) || (last && last->times.size() == 1);
      while (last && last->motion < 0) last = before(*last);
      it->alone |= last && last->motion > Network::kFast;
    }
    if (std::find(it->times.begin(), it->times.end(), t) == it->times.end()) it->times.push_back(t);
    return *it;
  }

  std::vector<std::unique_ptr<Sized>> networks_;
  const int off_;
  uint64_t held_[Frames::kSlots], used_[Frames::kSlots] = {}, calls_ = 0;
  Run run_;
  std::deque<Interval> intervals_;
  std::vector<Step> steps_;
  std::vector<Launch> launches_;
};

std::unique_ptr<Player> player;
std::string failure;

template <class F>
bool failed(F f) {
  try {
    f();
    return false;
  } catch (const std::exception& e) {
    failure = e.what();
    return true;
  }
}

}  // namespace

// One network per instance of the module. A function that fails returns 1, and rife_web_error has the reason
EXPORT(rife_web_error) const char* rife_web_error() { return failure.c_str(); }
EXPORT(rife_web_memory) void* rife_web_memory(uint32_t bytes) { return new char[bytes]; }
EXPORT(rife_web_release) void rife_web_release(char* memory) { delete[] memory; }

struct Settings {
  rife_video video;
  int realtime, network_height, off;  // rife_options
  int fp32;           // Device
  int busy, group_memory;
};
EXPORT(rife_web_open) int rife_web_open(const char* model, uint32_t bytes, const int* values) {
  return failed([&] {
    Settings s;
    static_assert(sizeof(Settings) == 15 * sizeof(int));
    std::memcpy(&s, values, sizeof(s));
    Device d;
    d.fp32 = s.fp32, d.busy = s.busy, d.group_memory = s.group_memory;
    player = std::make_unique<Player>(Model(std::vector<char>(model, model + bytes), "given"), s.video, d, s.realtime, s.network_height, s.off);
  });
}

// Numbers for the host: the images of the planes per slot, the buffers of the output and of the motion, per plane of the output its first word and words per row, and
// per level the picture's lines and columns and the last block
EXPORT(rife_web_layout) const std::vector<uint32_t>* rife_web_layout() {
  static std::vector<uint32_t> v;
  v = {static_cast<uint32_t>(player->speeds.size())};
  for (const auto& s : player->frames.slot)
    for (const Img& i : s.plane) v.push_back(number(i.i));
  v.insert(v.end(), {number(player->frames.output.b), number(player->frames.motion.b)});
  for (const auto& p : player->frames.plane)
    for (const int n : {p.size.w, p.size.h, p.at, p.row_words}) v.push_back(n);
  for (const auto& s : player->speeds)
    for (const int n : {s.sized->size.h, s.sized->size.w, s.block}) v.push_back(n);
  return &v;
}
EXPORT(rife_web_list) const void* rife_web_list(const std::vector<uint32_t>* v) { return v->data(); }
EXPORT(rife_web_prepare) int rife_web_prepare(int level) {
  return failed([&] { player->prepare(level); });
}
EXPORT(rife_web_forget) void rife_web_forget() { player->forget(); }

// The steps of a call, `count` of them (Step); negative: failed. They stay until the next call
EXPORT(rife_web_interpolate) int rife_web_interpolate(uint32_t a, uint32_t b, float t, int level, int full_range, const Step** steps) {
  int count = -1;
  if (failed([&] {
    const std::vector<Step>& all = player->interpolate(a, b, t, level, full_range);
    *steps = all.data(), count = static_cast<int>(all.size());
      }))
    return -1;
  return count;
}
EXPORT(rife_web_moved) void rife_web_moved(uint32_t a, uint32_t b, double pixels) { player->moved(a, b, pixels); }
