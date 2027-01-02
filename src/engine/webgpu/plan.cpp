// The network for WebGPU, as data. ../vulkan/network.cpp decides which buffers, images and launches there are; here the class Vulkan that it talks to has
// another body, which only passes them on to a host outside of WebAssembly (web/src/engine.ts). That one makes the WebGPU objects and records the launches of a
// call, whose list `rife_web_interpolate` returns. Nothing in here waits for a GPU.
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <deque>
#include <limits>
#include <memory>
#include <string>
#include <tuple>
#include <vector>

#include "../../core/choice.h"
#include "../../core/compare.h"
#include "../../core/failure.h"
#include "../../core/intervals.h"
#include "../../core/levels.h"
#include "../../core/new_rate.h"
#include "../../core/warm_up.h"
#include "../vulkan/network.h"
#include "../vulkan/opponents.h"

#define HOST(name) __attribute__((import_module("host"), import_name(#name))) extern "C" void host_##name
#define EXPORT(name) extern "C" __attribute__((export_name(#name)))

HOST(buffer)(uint32_t id, uint32_t bytes);
// memory, at: how a launch names the image when it writes it: as a buffer with this number, from this byte on. No such buffer is made, the kernels for WebGPU
// write images; memory 0: only the image itself is named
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

Vulkan::Vulkan(int, const std::string&, bool, const std::string&) {
  d.plain = d.in_order = true, d.M = d.N = 16, d.lanes = 32;  // as Vulkan does for a GPU without matrix units
}
Vulkan::~Vulkan() = default;

Buf Vulkan::buffer(size_t size, bool, bool) {
  Buf b;
  if (size > std::numeric_limits<size_t>::max() - 15) refuse("a buffer is too large for WebAssembly");
  b.size = std::max<size_t>(aligned(size, 16), 16), b.b = handle<VkBuffer>(++made);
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
    // The plan names buffer kernels for rows of four texels. WebGPU writes the images directly.
    i.w = w, i.h = h, i.texel = t.bytes, i.at = end, i.pitch = aligned(static_cast<size_t>(w) * t.bytes, std::max(16, 4 * t.bytes));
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
  host_launch(++made, kernel.name.c_str(), kernel.constants.data(), static_cast<int>(kernel.constants.size()), b.data(), static_cast<int>(b.size()),
              role.c_str());
  Launch l{kernel, role, nullptr, handle<VkDescriptorSet>(made), args, {gx, gy, gz}};
  return l;
}

// What network.cpp calls for GPUs that WebGPU does not show: with matrix units, on-chip memory
Buf Vulkan::tile_buffer(size_t, size_t&) { refuse("on-chip memory"); }
void Vulkan::download(const Buf&, void*, size_t) { refuse("waiting"); }
void Vulkan::run(const std::function<void(VkCommandBuffer)>&, const std::function<void()>&) { refuse("waiting"); }
const std::map<std::string, Spirv>& embedded_kernels() {
  static const std::map<std::string, Spirv> none;
  return none;
}
const std::map<std::string, Spirv>& opponent_kernels() { return embedded_kernels(); }

namespace {

constexpr uint64_t kNone = ~uint64_t{0};

// One step of a call for the host: a frame of the caller goes into the planes of a slot, or a launch
struct HostStep {
  uint32_t launch;                  // 0: a frame
  uint32_t args, bytes, groups[3];  // of a frame: `args` is which of the two, `bytes` its slot
};

class Player {
 public:
  Player(Model m, const rife_video& v, const Device& device, bool realtime, int lines, int off, int chroma_location)
      : model(std::move(m)),
        vk(0, ""),
        frames(set(vk, device), v, model.filter),
        weights(vk, model),
        realtime_(realtime),
        off_(off),
        chroma_location_(chroma_location),
        intervals_(off, realtime, v),
        levels(model.levels_for(v.width, v.height), static_cast<int>(model.blocks.size())) {
    for (const Level& l : levels.all) {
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
    run_ = begun_ = {}, intervals_ = {off_, realtime_, frames.video}, cells_.clear();
    if (opponents_) opponents_->forget();
  }

  // An area of the output is made by another method from now on, if it is one. After `prepare_beside`, which comes first, the host knows every kernel for that
  void beside(rife_method method, const rife_area& area) { beside_ = {method, area}; }
  void prepare_beside(rife_method method, const rife_area& area) {
    if (!opponents_) opponents_ = std::make_unique<Opponents>(vk, frames);
    const int slots[] = {0, 1}, next[] = {1, 0};
    const uint64_t ids[] = {0, 1}, then[] = {1, 2};
    opponents_->beside(method, slots, ids, 0.5f, true, chroma_location_, area);
    opponents_->beside(method, next, then, 0.5f, true, chroma_location_, area);  // MEMC goes on from the motion before
    opponents_->forget();
  }

  // Every kernel that a level may need is known to the host after this
  void prepare(int level) {
    frames.prepare(0), frames.shrink(0, 0);
    network(*speeds[level].sized).every_kernel(speeds[level].block);
  }

  // A frame that has just arrived: what can be computed of it alone, for the next call of `interpolate`, and its cells (../../core/compare.h)
  const std::vector<HostStep>& take(uint64_t id, int level, bool full_range) {
    steps_.clear(), launches_.clear();
    ++calls_;
    Sized& sized = *speeds[level].sized;
    const int slot = place(id, -1, 0, came_);  // instead of the oldest: a player that runs behind has not used the latest ones yet
    encode(sized, slot, id, full_range);
    add(frames.shrink(slot, 0));
    return finished();
  }

  void seen(uint64_t id, Cells cells) {
    if (cells_.size() == 4) cells_.pop_front();
    cells_.push_back({id, std::move(cells)});
  }
  rife_change change(uint64_t a, uint64_t b) const {
    const Cells* found[2] = {};
    for (const auto& [id, cells] : cells_)
      for (const int i : {0, 1})
        if (id == (i ? b : a)) found[i] = &cells;
    if (!found[0] || !found[1]) throw Failure(RIFE_BAD_ARGUMENT, "only frames that have just been taken can be compared");
    return compare(*found[0], *found[1]);
  }

  // As State::compute of ../vulkan/engine.cpp
  const std::vector<HostStep>& interpolate(uint64_t a, uint64_t b, float t, int level, int outputs, bool full_range) {
    steps_.clear(), launches_.clear();
    const Speed& speed = speeds[level];
    ++calls_;
    const uint64_t pair[] = {a, b};
    int slots[] = {-1, -1};
    const int first = std::find(std::begin(held_), std::end(held_), b) != std::end(held_) ? 1 : 0;
    for (const int i : {first, 1 - first}) {
      slots[i] = place(pair[i], slots[1 - i], i, used_);
      encode(*speed.sized, slots[i], pair[i], full_range);
    }
    Network& network = this->network(*speed.sized);
    const float ran_at = intervals_.alone(a, b, t, outputs) ? t : Network::kMiddle;
    const Run wanted = {speed.sized, speed.block, a, b, ran_at};
    if (wanted != run_ && wanted == begun_)
      add(network.finish(slots[0], slots[1], ran_at, speed.block));
    else if (wanted != run_)
      add(network.flow_at(slots[0], slots[1], ran_at, speed.block));
    if (wanted != run_) begun_ = {};
    run_ = wanted;
    add(network.output(slots[0], slots[1], t, ran_at, speed.block, chroma_location_, beside_.method ? opponents_->others(beside_.area) : 0));
    if (beside_.method) add(opponents_->beside(beside_.method, slots, pair, t, full_range, chroma_location_, beside_.area));
    return finished();
  }

  // The frame b has just arrived, and outputs of the interval before are still to come: what the network can compute of the next interval already, so that its
  // first output does not have to wait for a whole run. No steps if that is not possible or probably of no use
  const std::vector<HostStep>& ahead(uint64_t a, uint64_t b, int level, bool full_range) {
    steps_.clear(), launches_.clear();
    const Speed& speed = speeds[level];
    const Run wanted = {speed.sized, speed.block, a, b, Network::kMiddle};
    const uint64_t pair[] = {a, b};
    int slots[2];
    for (const int i : {0, 1}) slots[i] = static_cast<int>(std::find(std::begin(held_), std::end(held_), pair[i]) - std::begin(held_));
    if (slots[0] == Frames::kSlots || slots[1] == Frames::kSlots || wanted == run_ || wanted == begun_ || !intervals_.will_share(a)) return steps_;
    Network& network = this->network(*speed.sized);
    if (!network.splits(Network::kMiddle, speed.block)) return steps_;
    for (const int i : {0, 1}) encode(*speed.sized, slots[i], pair[i], full_range);
    add(network.blocks_at(slots[0], slots[1], Network::kMiddle, speed.block));
    begun_ = wanted;
    // Without the correction an output reads what the blocks have just written over
    if (std::get<0>(run_) == speed.sized && !network.splits(std::get<4>(run_), std::get<1>(run_))) run_ = {};
    return finished();
  }

  // Whether what `ahead` gave last is still of use
  bool begun() const { return begun_ != Run{}; }

  // Whether the last output, of the time t, shares a run in a file: `moved` says whether that was right
  bool shared(float t) const { return !realtime_ && std::get<float>(run_) != t; }

  // pixels: the mean length of the motion that the last run between two frames has measured (motion.slang)
  bool moved(uint64_t a, uint64_t b, double pixels) { return intervals_.moved(a, b, pixels); }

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
  const Levels levels;

 private:
  using Run = std::tuple<const Sized*, int, uint64_t, uint64_t, float>;  // as State::Run of ../vulkan/engine.cpp

  static Vulkan& set(Vulkan& vk, const Device& d) {
    vk.d.fp16 = d.fp16, vk.d.fp32 = d.fp32, vk.d.addresses = d.addresses, vk.d.busy = d.busy, vk.d.group_memory = d.group_memory,
    vk.d.shared_in_buffer = d.shared_in_buffer, vk.d.ahead = d.ahead, vk.d.constant_registers = d.constant_registers, vk.d.code_images = true;
    return vk;
  }

  Network& network(Sized& sized) {
    if (!sized.network) sized.network = std::make_unique<Network>(vk, weights, frames, sized.size, off_);
    return *sized.network;
  }
  void encode(Sized& sized, int slot, uint64_t id, bool full_range) {
    if (sized.encoded[slot] == id) return;
    add(network(sized).encode(slot, full_range, chroma_location_));
    sized.encoded[slot] = id;
  }
  const std::vector<HostStep>& finished() {  // the arguments stay where they are from now on
    size_t n = 0;
    for (HostStep& s : steps_)
      if (s.launch) s.args = static_cast<uint32_t>(reinterpret_cast<uintptr_t>(launches_[n++].args.data()));
    return steps_;
  }

  void add(const Program& p) {
    for (const Launch& l : p) {
      launches_.push_back(l);
      steps_.push_back({number(l.set), 0, static_cast<uint32_t>(l.args.size()), {l.groups[0], l.groups[1], l.groups[2]}});
    }
  }

  int place(uint64_t id, int keep, int which, const uint64_t* order) {
    int slot = static_cast<int>(std::find(std::begin(held_), std::end(held_), id) - std::begin(held_));
    if (slot < Frames::kSlots) return used_[slot] = calls_, slot;
    slot = -1;
    for (int s = 0; s < Frames::kSlots; ++s)
      if (s != keep && (slot < 0 || order[s] < order[slot])) slot = s;
    held_[slot] = id, used_[slot] = came_[slot] = calls_;
    steps_.push_back({0, static_cast<uint32_t>(which), static_cast<uint32_t>(slot), {}});
    add(frames.prepare(slot));
    for (const auto& n : networks_) n->encoded[slot] = kNone;
    return slot;
  }

  std::vector<std::unique_ptr<Sized>> networks_;
  std::unique_ptr<Opponents> opponents_;  // made when a picture first has two halves
  struct {
    rife_method method = {};
    rife_area area = {};
  } beside_;
  const bool realtime_;
  const int off_, chroma_location_;
  uint64_t held_[Frames::kSlots], used_[Frames::kSlots] = {}, came_[Frames::kSlots] = {}, calls_ = 0;
  Run run_, begun_;  // whose flow the outputs read; whose blocks have run since, but no more
  Intervals intervals_;
  std::deque<std::pair<uint64_t, Cells>> cells_;
  std::vector<HostStep> steps_;
  std::vector<Launch> launches_;
};

std::unique_ptr<Player> player;
std::unique_ptr<LevelChoice> choice;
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
  int nvidia;                         // WGSL cannot request round-to-nearest for half conversions
  int fp16, busy, group_memory, shared_in_buffer, maps_in_images;
  int chroma_location;  // rife_frame
};
EXPORT(rife_web_open) int rife_web_open(const char* model, uint32_t bytes, const int* values) {
  return failed([&] {
    Settings s;
    static_assert(sizeof(Settings) == 19 * sizeof(int));
    std::memcpy(&s, values, sizeof(s));
    Device d;
    d.fp32 = s.nvidia, d.fp16 = s.fp16, d.busy = s.busy, d.group_memory = s.group_memory, d.shared_in_buffer = s.shared_in_buffer,
    d.constant_registers = s.maps_in_images, d.ahead = s.realtime;
    player =
        std::make_unique<Player>(Model(std::vector<char>(model, model + bytes), "given"), s.video, d, s.realtime, s.network_height, s.off, s.chroma_location);
  });
}

// Numbers for the host: the images of the planes per slot, the buffers of the output, of the motion and of the cells with the
// bytes of a frame's cells, per plane of the output its first word and words per
// row, and per level the picture's lines and columns and the last block
EXPORT(rife_web_layout) const std::vector<uint32_t>* rife_web_layout() {
  static std::vector<uint32_t> v;
  player->frames.shrink(0, 0);  // makes the buffer of the cells
  v = {static_cast<uint32_t>(player->speeds.size())};
  for (const auto& s : player->frames.slot)
    for (const Img& i : s.plane) v.push_back(number(i.i));
  v.insert(v.end(), {number(player->frames.output.b), number(player->frames.motion.b), number(player->frames.cells.b),
                     static_cast<uint32_t>(player->frames.cells.size / 2)});
  for (const auto& p : player->frames.plane)
    for (const int n : {p.size.w, p.size.h, p.at, p.row_words}) v.push_back(n);
  for (const auto& s : player->speeds)
    for (const int n : {s.sized->size.h, s.sized->size.w, s.block}) v.push_back(n);
  return &v;
}
EXPORT(rife_web_list) const void* rife_web_list(const std::vector<uint32_t>* v) { return v->data(); }
EXPORT(rife_web_sees_rgb) int rife_web_sees_rgb() { return player->model.rgb; }  // the kernels that this takes are a file of their own
EXPORT(rife_web_prepare) int rife_web_prepare(int level) {
  return failed([&] { player->prepare(level); });
}
EXPORT(rife_web_forget) void rife_web_forget() { player->forget(); }

// The steps of a call, `count` of them (HostStep); negative: failed. They stay until the next call
template <class F>
int steps_of(const HostStep** steps, F f) {
  int count = -1;
  failed([&] {
    const std::vector<HostStep>& all = f();
    *steps = all.data(), count = static_cast<int>(all.size());
  });
  return count;
}
EXPORT(rife_web_interpolate) int rife_web_interpolate(uint32_t a, uint32_t b, float t, int level, int outputs, int full_range, const HostStep** steps) {
  return steps_of(steps, [&]() -> auto& { return player->interpolate(a, b, t, level, outputs, full_range); });
}
EXPORT(rife_web_ahead) int rife_web_ahead(uint32_t a, uint32_t b, int level, int full_range, const HostStep** steps) {
  return steps_of(steps, [&]() -> auto& { return player->ahead(a, b, level, full_range); });
}
EXPORT(rife_web_begun) int rife_web_begun() { return player->begun(); }
EXPORT(rife_web_beside) void rife_web_beside(int method, int x, int y, int width, int height) {
  player->beside(static_cast<rife_method>(method), {x, y, width, height});
}
EXPORT(rife_web_prepare_beside) int rife_web_prepare_beside(int method, int x, int y, int width, int height) {
  return failed([&] { player->prepare_beside(static_cast<rife_method>(method), {x, y, width, height}); });
}
EXPORT(rife_web_shared) int rife_web_shared(float t) { return player->shared(t); }
EXPORT(rife_web_moved) int rife_web_moved(uint32_t a, uint32_t b, double pixels) { return player->moved(a, b, pixels); }

EXPORT(rife_web_take) int rife_web_take(uint32_t id, int level, int full_range, const HostStep** steps) {
  return steps_of(steps, [&]() -> auto& { return player->take(id, level, full_range); });
}
EXPORT(rife_web_seen) void rife_web_seen(uint32_t id, const float* cells) { player->seen(id, Cells(player->frames.video, cells)); }  // as `take` has them made
// Instead of `take`: the caller has the first plane, in rows without gaps
EXPORT(rife_web_look) void rife_web_look(uint32_t id, const void* luma) {
  const rife_video& v = player->frames.video;
  rife_frame f{};
  f.plane[0] = luma, f.stride[0] = static_cast<ptrdiff_t>(v.width) * (v.bits > 8 ? 2 : 1);
  player->seen(id, cells_of(v, f));
}
// 0: b follows a, 1: it is another scene, 2: the same picture again; -1: failed
EXPORT(rife_web_change) int rife_web_change(uint32_t a, uint32_t b) {
  int kind = -1;
  failed([&] {
    const rife_change c = player->change(a, b);
    kind = c.cut > kCut ? 1 : c.brightest < kSame ? 2 : 0;
  });
  return kind;
}

// Levels by name, ../../core/levels.h
EXPORT(rife_web_level_name) const char* rife_web_level_name(int level) {
  static std::string name;
  return (name = name_of(player->levels.all[level])).c_str();
}
EXPORT(rife_web_find_level) int rife_web_find_level(const char* name, int* stays) {  // -1 and `failure`: there is none
  const Levels::Wish wish = player->levels.find(name);
  *stays = wish.stays;
  if (wish.level < 0) failure = no_level(name, player->levels.of_model);
  return wish.level;
}
EXPORT(rife_web_automatic) int rife_web_automatic(int level) {
  const std::vector<int>& some = player->levels.automatic;
  return std::find(some.begin(), some.end(), level) != some.end();
}
// `levels` of `model.list` (docs/cli.md) as JSON; no other network needs to be open for it. NULL and `failure`: it is no model
EXPORT(rife_web_levels) const char* rife_web_levels(const char* model, uint32_t bytes) {
  static std::string text;
  const auto quoted = [](const std::string& s) { return '"' + s + '"'; };
  const int bad = failed([&] {
    const Model m(std::vector<char>(model, model + bytes), "given");
    text = "[";
    for (const int lines : {1080, 1440, 2160}) {
      const Levels levels(m.levels_for(lines, lines));
      std::string all, automatic;
      for (const Level& l : levels.all) all += (all.empty() ? "" : ",") + quoted(name_of(l));
      for (const int l : levels.automatic) automatic += (automatic.empty() ? "" : ",") + quoted(name_of(levels.all[l]));
      text += (text.size() > 1 ? ",{" : "{") + quoted("lines") + ":" + std::to_string(lines) + ",\"all\":[" + all + "],\"automatic\":[" + automatic + "]";
      for (const Preset p : {SMOOTH, BALANCED, QUALITY}) text += "," + quoted(kPresets[p]) + ":" + quoted(name_of(levels.all[levels.of(p)]));
      text += "}";
    }
    text += "]";
  });
  return bad ? nullptr : text.c_str();
}
// What the presets are on this GPU: while `next` names a level, somebody times it and says so. hint: `place` of the search for another size, -1: none
std::unique_ptr<PresetSearch> search;
EXPORT(rife_web_search) void rife_web_search(int hint) { search = std::make_unique<PresetSearch>(player->levels, hint); }
// The same for a model whose network is not open: levels are counted as in `all` of rife_web_levels. Not 0 and `failure`: it is no model
EXPORT(rife_web_search_in) int rife_web_search_in(const char* model, uint32_t bytes, int lines) {
  return failed([&] {
    const Model m(std::vector<char>(model, model + bytes), "given");
    search = std::make_unique<PresetSearch>(Levels(m.levels_for(lines, lines)), -1);
  });
}
EXPORT(rife_web_search_next) int rife_web_search_next() { return search->next(); }
EXPORT(rife_web_search_took) int rife_web_search_took(int level, double ms) { return search->took(level, ms); }
EXPORT(rife_web_search_close) int rife_web_search_close(double ms) { return PresetSearch::is_close(ms); }
EXPORT(rife_web_search_settled) int rife_web_search_settled(int preset, int fps) { return search->settled(static_cast<Preset>(preset), fps); }
EXPORT(rife_web_search_found) int rife_web_search_found(int preset, int fps) { return search->of(static_cast<Preset>(preset), fps); }
EXPORT(rife_web_search_keeps_up) int rife_web_search_keeps_up(int fps) { return search->keeps_up(fps); }
EXPORT(rife_web_search_place) int rife_web_search_place() { return search->place(); }

// When a speed test begins to count, ../../core/warm_up.h. now: ms of any clock
std::unique_ptr<WarmUp> warm_up;
EXPORT(rife_web_warm_up) void rife_web_warm_up(int first, double tick, int brief) { warm_up = std::make_unique<WarmUp>(first != 0, tick, brief != 0); }
EXPORT(rife_web_warm_up_begin) void rife_web_warm_up_begin(double now, double span) { warm_up->begin(now, span, 101); }
EXPORT(rife_web_warm_up_add) int rife_web_warm_up_add(double ms, double now) { return warm_up->add(ms, now); }
EXPORT(rife_web_warm_up_settled) int rife_web_warm_up_settled() { return warm_up->settled(); }

// The choice of the level while a video plays, ../../core/choice.h. ms: of one new frame per level when nothing else runs, 0 where it is not known; used: the
// level to begin with, -1: any; now: ms of any clock
LevelChoice::Time at(double now) {
  return LevelChoice::Time(std::chrono::duration_cast<LevelChoice::Time::duration>(std::chrono::duration<double, std::milli>(now)));
}
EXPORT(rife_web_choose) void rife_web_choose(const double* ms, int used, double now) {
  choice = std::make_unique<LevelChoice>(std::vector<double>(ms, ms + player->levels.size()), player->levels.automatic, used, at(now));
}
EXPORT(rife_web_took) void rife_web_took(int level, uint32_t a, uint32_t b, double ms, double now) { choice->add(level, a, b, ms, at(now)); }
EXPORT(rife_web_turn) void rife_web_turn(int late, double now) { choice->turn(late, at(now)); }
EXPORT(rife_web_pick) int rife_web_pick(double most, int best, double now) { return choice->pick(most, best, at(now)); }

// Files with a new frame rate, ../../core/new_rate.h; these need no network
// `text` is a rate or a multiple of `own`. Returns 1 and `failure` if it is none, 2 if it changes nothing
EXPORT(rife_web_rate) int rife_web_rate(const char* text, const Fraction* own, const Fraction* grid, Fraction* rate) {
  if (failed([&] { *rate = rate_of(text, *own); })) return 1;
  return changes(*rate, *own, *grid) ? 0 : 2;
}
std::unique_ptr<NewRate> file;
EXPORT(rife_web_file) void rife_web_file(const Fraction* fps, const Fraction* grid, double tick, const Fraction* rate, double slowdown) {
  file = std::make_unique<NewRate>(*fps, *grid, tick, *rate, SpeedCurve(1 / slowdown));
}
EXPORT(rife_web_file_expected) double rife_web_file_expected(double seconds) { return static_cast<double>(file->expected(seconds)); }
EXPORT(rife_web_file_add) void rife_web_file_add(double time) { file->add(time); }
EXPORT(rife_web_file_end) void rife_web_file_end() { file->end(); }
EXPORT(rife_web_file_wants) int rife_web_file_wants(int n) { return file->wants(n); }
EXPORT(rife_web_file_at) double rife_web_file_at(int n) {  // NaN: the end
  const std::optional<Position> at = file->at(n);
  return at ? at->t : std::numeric_limits<double>::quiet_NaN();
}
EXPORT(rife_web_file_shown) int rife_web_file_shown(double t) { return static_cast<int>(file->shown(t)); }
EXPORT(rife_web_file_beside) int rife_web_file_beside(int n) { return file->beside(n); }
