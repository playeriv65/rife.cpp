#include "network.h"

#include <algorithm>
#include <chrono>
#include <cstring>
#include <exception>
#include <thread>

#include "../../../core/failure.h"
#include "filters.h"

extern "C" {
#include "dsp/net.h"
}

namespace {

constexpr int kWordSeen = WORD_FEATURES + SLOTS * WORD_STEP;  // from the GPU to the host: it is behind its last wait

// Sleeps until the word has the value: the core wakes when another unit writes its cache line, at the latest after the 100 us of the kernel's event stream. A
// loop without it would keep a core at full power
void wait_for(const uint32_t* word, uint32_t value) {
  constexpr auto kLimit = std::chrono::seconds(3);
  const auto start = std::chrono::steady_clock::now();
  for (;;) {
    uint32_t now = 0;  // NOLINT(misc-const-correctness): the instructions below write it
    asm volatile("ldaxr %w0, [%1]\n cmp %w0, %w2\n b.hs 1f\n wfe\n 1:" : "=&r"(now) : "r"(word), "r"(value) : "cc", "memory");
    if (now >= value) return;
    if (std::chrono::steady_clock::now() - start > kLimit) throw Failure(RIFE_FAILED, "GPU and DSP wait for each other");
  }
}

Plane plane(const Buf& memory, const Img& image) { return {static_cast<uint32_t>(memory.at + image.at), static_cast<uint32_t>(image.pitch)}; }

}  // namespace

struct HexagonNetwork::Events {
  explicit Events(const Vulkan& vulkan) : vk(vulkan) {
    const auto create = function<PFN_vkCreateEvent>("vkCreateEvent");
    const VkEventCreateInfo ci = {VK_STRUCTURE_TYPE_EVENT_CREATE_INFO};
    each([&](VkEvent& e) { Vulkan::check(create(vk.dev, &ci, nullptr, &e), "event"); });
    set = function<PFN_vkSetEvent>("vkSetEvent"), reset = function<PFN_vkResetEvent>("vkResetEvent");
  }
  ~Events() {
    const auto destroy = function<PFN_vkDestroyEvent>("vkDestroyEvent");
    each([&](VkEvent& e) { destroy(vk.dev, e, nullptr); });
  }
  Events(const Events&) = delete;
  Events& operator=(const Events&) = delete;
  template <class F>
  void each(F f) {
    for (VkEvent& e : features) f(e);
    for (VkEvent& e : blocks) f(e);
  }
  template <class F>
  F function(const char* name) const {
    return reinterpret_cast<F>(vk.function(name));
  }
  const Vulkan& vk;
  PFN_vkSetEvent set;
  PFN_vkResetEvent reset;
  VkEvent features[SLOTS] = {}, blocks[MAX_BLOCKS] = {};
};

size_t HexagonNetwork::memory(const Model& model, Size picture) {
  const int multiple = model.padding();
  const size_t pixels = static_cast<size_t>(::tiles(picture.h, multiple)) * multiple * ::tiles(picture.w, multiple) * multiple;
  size_t bytes = pixels * (2 + 8) * SLOTS + hexagon_filters(model).size() * 2;
  for (const Block& b : model.blocks) bytes += b.scale == 1 ? pixels * (8 + 2) + pixels / 4 * 32 : pixels / b.scale / b.scale * (3 * 8 + 2 + 64);
  return bytes + bytes / 16 + (1 << 20);  // rows and maps start at round addresses
}

HexagonNetwork::HexagonNetwork(Vulkan& vulkan, Hexagon& unit, PackedWeights& w, const Frames& f, Size picture)
    : Network(vulkan, w, f, picture, false), dsp(unit), events(new Events(vulkan)) {
  static_assert(SLOTS == Frames::kSlots && MAX_BLOCKS == kMaxBlocks, "dsp/net.h does not fit the engine");
  static_assert(sizeof(NetDesc) <= WORDS && kWordSeen + 4 <= SHARED_START, "the description runs into the words");
  if (!vk.d.whole_pixels()) vk.refuse("the DSP works beside the kernels for pixels only");
  const Model& model = weights.model;
  const Buf page = vk.shared_buffer(SHARED_START);
  d = reinterpret_cast<NetDesc*>(dsp.memory + page.at);
  std::memset(static_cast<void*>(d), 0, SHARED_START);
  for (int i = WORDS; i <= kWordSeen; i += WORD_STEP) words.push_back(vk.shared_view(page.at + i, WORD_STEP));
  d->H = H, d->W = W, d->blocks = static_cast<int>(model.blocks.size());
  d->luma = plane(slots[0].luma_memory, slots[0].luma), d->features = plane(slots[0].features_memory, slots[0].features);
  d->luma_slot = plane(slots[1].luma_memory, slots[1].luma).at - d->luma.at;
  d->features_slot = plane(slots[1].features_memory, slots[1].features).at - d->features.at;
  if (plane(slots[2].luma_memory, slots[2].luma).at - d->luma.at != 2 * d->luma_slot) throw Failure(RIFE_FAILED, "the slots do not follow each other");
  for (int k = 0; k < d->blocks; ++k) {
    const Block& b = model.blocks[k];
    const int n = static_cast<int>(b.dilations.size()), hk = H / b.scale, wk = W / b.scale;
    if (n > MAX_RES) throw Failure(RIFE_BAD_MODEL, "the DSP has room for " + std::to_string(MAX_RES) + " ResConvs per block");
    d->scale[k] = b.scale, d->mid[k] = b.entry, d->width[k] = b.width, d->res[k] = n;
    for (int j = 0; j < n; ++j) d->dilation[k][j] = b.dilations[j];
    d->flow[k] = plane(level[k], flow[k]), d->mask[k] = plane(level[k], mask[k]);
    if (b.scale == 1) {
      rows = vk.shared_buffer(static_cast<size_t>(H) / 2 * (W / 2) * 32);
      d->half = {static_cast<uint32_t>(rows.at), static_cast<uint32_t>(W / 2 * 32)};
      continue;
    }
    for (int i = 0; i < 2; ++i) d->g[k][i] = plane(level[k], g[k][i]);
    ConvMap& m = cat[k];  // split by parity, 32 channels per pixel, no margin
    m.h = hk / 2, m.w = m.pitch = wk / 2, m.channels = m.ps = m.ps1 = 32, m.cs = 16, m.plane = m.h * m.w, m.parity = true;
    m.buf = vk.shared_buffer(static_cast<size_t>(4) * m.plane * 64);
    d->cat[k] = {static_cast<uint32_t>(m.buf.at), static_cast<uint32_t>(m.w * 64)}, d->cat_plane[k] = static_cast<uint32_t>(m.plane * 64);
  }
  const std::vector<uint16_t> filters = hexagon_filters(model);
  const Buf to = vk.shared_buffer(filters.size() * 2);
  std::memcpy(dsp.memory + to.at, filters.data(), filters.size() * 2);
  d->weights = static_cast<uint32_t>(to.at), d->weight_bytes = static_cast<uint32_t>(filters.size() * 2);
  index = dsp.load(page.at);
}
HexagonNetwork::~HexagonNetwork() = default;

uint32_t* HexagonNetwork::word(int at) const { return reinterpret_cast<uint32_t*>(reinterpret_cast<char*>(d) + at); }

void HexagonNetwork::wait(Program& p, std::vector<VkEvent> list) const {
  p.emplace_back();
  p.back().role = "wait for the DSP", p.back().after = std::move(list);
}
void HexagonNetwork::tell(Program& p, int at, uint32_t value) const {
  p.emplace_back();
  p.back().role = "tell the DSP", p.back().word = words[(at - WORDS) / WORD_STEP], p.back().value = value;
}

Program HexagonNetwork::encode(int slot, bool full_range) {
  encodes.push_back(slot);
  for (const int w : {WORD_LUMA, WORD_FEATURES}) __atomic_store_n(word(w + slot * WORD_STEP), 0, __ATOMIC_RELEASE);
  events->reset(vk.dev, events->features[slot]);
  return Network::encode(slot, full_range);
}
void HexagonNetwork::features(Program& p, int slot) { tell(p, WORD_LUMA + slot * WORD_STEP, 1); }

Program HexagonNetwork::interpolate(int i, int j, float t, int last, int chroma_location) {
  last_ = last;
  for (const int w : {static_cast<int>(WORD_INPUT), static_cast<int>(WORD_OUTPUT), kWordSeen}) __atomic_store_n(word(w), 0, __ATOMIC_RELEASE);
  for (const VkEvent e : events->blocks) events->reset(vk.dev, e);
  return Network::interpolate(i, j, t, last, chroma_location);
}

void HexagonNetwork::coarse_block(Program& p, int k, bool last, Pair pair) {
  if (k)
    wait(p, {events->blocks[k - 1]});
  else
    wait(p, {events->features[pair.i], events->features[pair.j]});
  input(p, k, pair, cat[k]);
  tell(p, WORD_INPUT, input_word(d, k, 0));
  if (last) wait(p, {events->blocks[k]}), tell(p, kWordSeen, 1);
}

void HexagonNetwork::full_resolution_block(Program& p, int k, Pair pair) {
  wait(p, {events->blocks[k - 1]});
  const Bind filter = weights.constants("block." + std::to_string(k) + ".entry.0", "", [](const Layer& l) { return uniform(l, ::rows(0, 12)); });
  for (int y = 0; y < H / 2; y += HEAD_ROWS) {
    head(p, k, pair, "b4_head_rows", rows, filter, W / 2, 0, 0, y, HEAD_ROWS);
    tell(p, WORD_INPUT, input_word(d, k, y));
  }
  wait(p, {events->blocks[k]}), tell(p, kWordSeen, 1);
  output(p, k, pair);
}

void HexagonNetwork::meanwhile() {
  const std::vector<int> slots_now = std::move(encodes);
  const int last = last_;
  encodes.clear(), last_ = -1;
  std::exception_ptr failed;
  std::thread work([&] {
    try {
      for (size_t i = 0; i < slots_now.size(); ++i) {
        const bool all = i + 1 == slots_now.size();
        dsp.run(index, 0, all ? last + 1 : 0, slots_now[i]);
      }
      if (slots_now.empty() && last >= 0) dsp.run(index, 1, last + 1, 0);
    } catch (...) {
      failed = std::current_exception();
    }
  });
  std::exception_ptr stuck;
  try {
    for (const int slot : slots_now) wait_for(word(WORD_FEATURES + slot * WORD_STEP), 1), events->set(vk.dev, events->features[slot]);
    for (int k = 0; k <= last; ++k) wait_for(word(WORD_OUTPUT), k + 1), events->set(vk.dev, events->blocks[k]);
    if (last >= 0) wait_for(word(kWordSeen), 1);
  } catch (...) {
    stuck = std::current_exception();
    events->each([&](VkEvent& e) { events->set(vk.dev, e); });  // so that the GPU comes to an end
  }
  work.join();
  for (const std::exception_ptr& e : {failed, stuck})
    if (e) std::rethrow_exception(e);
}
