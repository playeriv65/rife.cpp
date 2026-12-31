#include "network.h"

#include <asm/hwcap.h>
#include <sys/auxv.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstring>
#include <exception>

#include "../../../core/failure.h"

extern "C" {
#include "dsp/net.h"
}

namespace {

constexpr int kWordSeen = WORD_FEATURES + SLOTS * WORD_STEP;  // from the GPU to the host: it is behind its last wait

// WFE must also wake if the DSP stops without writing the word. Only use it with the kernel's periodic event stream.
bool use_wfe() {
  static const bool enabled = getauxval(AT_HWCAP) & HWCAP_EVTSTRM;
  return enabled;
}

void wait_for(const uint32_t* word, uint32_t value, const std::atomic<bool>& over) {
  constexpr auto kLimit = std::chrono::seconds(1);  // the work of a frame is over in 0.05
  const auto start = std::chrono::steady_clock::now();
  const bool events = use_wfe();
  for (;;) {
    uint32_t now = 0;  // NOLINT(misc-const-correctness): the instructions below write it
    if (events)
      asm volatile("ldaxr %w0, [%1]\n cmp %w0, %w2\n b.hs 1f\n wfe\n 1:" : "=&r"(now) : "r"(word), "r"(value) : "cc", "memory");
    else
      now = __atomic_load_n(word, __ATOMIC_ACQUIRE);
    if (now >= value) return;
    if (over) throw Failure(RIFE_FAILED, "the DSP has stopped");
    if (std::chrono::steady_clock::now() - start > kLimit) throw Failure(RIFE_FAILED, "GPU and DSP wait for each other");
  }
}

Plane plane(const Buf& memory, const Img& image) { return {static_cast<uint32_t>(memory.at + image.at), static_cast<uint32_t>(image.pitch)}; }

// The network for this size of its picture, without its addresses
void describe(NetDesc& d, const Model& model, Size picture) {
  d.H = picture.h, d.W = picture.w, d.blocks = static_cast<int>(model.blocks.size());
  for (int k = 0; k < d.blocks; ++k) {
    const Block& b = model.blocks[k];
    const int n = static_cast<int>(b.dilations.size());
    if (n > MAX_RES) throw Failure(RIFE_BAD_MODEL, "the DSP has room for " + std::to_string(MAX_RES) + " ResConvs per block");
    d.scale[k] = b.scale, d.mid[k] = b.entry, d.width[k] = b.width, d.res[k] = n;
    for (int j = 0; j < n; ++j) d.dilation[k][j] = b.dilations[j];
  }
}

}  // namespace

bool HexagonNetwork::fits(const Hexagon& dsp, const Model& model, Size picture) {
  // Its programs write features at half resolution. A full-resolution block has an image stem, whose filters the GPU has, and flow and mask on the grid of its
  // ResConvs
  if (model.feature_stride != 2) return false;
  for (const Block& b : model.blocks)
    if (b.scale == 1 && !(b.image_stem && b.output_stride == 4)) return false;
  NetDesc d = {};
  describe(d, model, picture);
  return dsp.fits(d);
}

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

void HexagonNetwork::share(Vulkan& vk, Hexagon& dsp, size_t bytes, const std::vector<uint16_t>& filters) {
  const size_t length = filters.size() * sizeof(uint16_t);
  dsp.allocate(bytes + length);
  vk.share(dsp.dma_buf, dsp.size);
  const Buf to = vk.shared_buffer(length);
  std::memcpy(dsp.memory + to.at, filters.data(), length);
  dsp.weights = static_cast<uint32_t>(to.at), dsp.weight_bytes = static_cast<uint32_t>(length);
}

size_t HexagonNetwork::memory(const Model& model, Size picture) {
  const size_t pixels = static_cast<size_t>(picture.h) * picture.w;
  size_t bytes = pixels * 2 * SLOTS + pixels / 4 * 8 * SLOTS;
  for (const Block& b : model.blocks) {
    const size_t grid = pixels / b.scale / b.scale;
    bytes += b.scale == 1 ? pixels / 16 * (8 + 2) + pixels / 4 * 32 : grid * (3 * 8 + 2 + 64);
    if (model.area_inputs && b.scale > 1) bytes += grid * ((2 + 8) * SLOTS + 8);  // means of every frame, and the flow that the block has read
  }
  return bytes + bytes / 16 + (1 << 20);  // rows and maps start at round addresses
}

HexagonNetwork::HexagonNetwork(Vulkan& vulkan, Hexagon& unit, PackedWeights& w, const Frames& f, Size picture, int off)
    : Network(vulkan, w, f, picture, off), dsp(unit), index(dsp.load(description(picture))), events(new Events(vulkan)) {}
HexagonNetwork::~HexagonNetwork() = default;

size_t HexagonNetwork::description(Size picture) {
  static_assert(SLOTS == Frames::kSlots && MAX_BLOCKS == kMaxBlocks, "dsp/net.h does not fit the engine");
  static_assert(sizeof(NetDesc) <= WORDS && kWordSeen + 4 <= SHARED_START, "the description runs into the words");
  if (!vk.d.constant_registers) vk.refuse("the DSP works beside the kernels for pixels only");
  const Model& model = weights.model;
  const Buf page = vk.shared_buffer(SHARED_START);
  d = reinterpret_cast<NetDesc*>(dsp.memory + page.at);
  std::memset(static_cast<void*>(d), 0, SHARED_START);
  for (int i = WORDS; i <= kWordSeen; i += WORD_STEP) words.push_back(vk.shared_view(page.at + i, WORD_STEP));
  describe(*d, model, picture);
  d->luma = plane(slots[0].luma_memory, slots[0].luma), d->features = plane(slots[0].features_memory, slots[0].features);
  d->luma_slot = plane(slots[1].luma_memory, slots[1].luma).at - d->luma.at;
  d->features_slot = plane(slots[1].features_memory, slots[1].features).at - d->features.at;
  if (plane(slots[2].luma_memory, slots[2].luma).at - d->luma.at != 2 * d->luma_slot) throw Failure(RIFE_FAILED, "the slots do not follow each other");
  for (int k = 0; k < d->blocks; ++k) {
    const int hk = H / d->scale[k], wk = W / d->scale[k];
    d->flow[k] = plane(level[k], flow[k]), d->mask[k] = plane(level[k], mask[k]);
    if (d->scale[k] == 1) {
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
  d->weights = dsp.weights, d->weight_bytes = dsp.weight_bytes;
  return page.at;
}

uint32_t* HexagonNetwork::word(int at) const { return reinterpret_cast<uint32_t*>(reinterpret_cast<char*>(d) + at); }

void HexagonNetwork::wait(Program& p, std::vector<VkEvent> list) const {
  p.emplace_back();
  p.back().role = "wait for the DSP", p.back().after = std::move(list);
}
void HexagonNetwork::tell(Program& p, int at, uint32_t value) const {
  p.emplace_back();
  p.back().role = "tell the DSP", p.back().word = words[(at - WORDS) / WORD_STEP], p.back().value = value;
}

Program HexagonNetwork::encode(int slot, bool full_range, int chroma_location) {
  encodes.push_back(slot);
  for (const int w : {WORD_LUMA, WORD_FEATURES}) __atomic_store_n(word(w + slot * WORD_STEP), 0, __ATOMIC_RELEASE);
  events->reset(vk.dev, events->features[slot]);
  return Network::encode(slot, full_range, chroma_location);
}
void HexagonNetwork::features(Program& p, int slot) {
  tell(p, WORD_LUMA + slot * WORD_STEP, 1);
  if (weights.model.area_inputs) wait(p, {events->features[slot]});  // their means come next
}

Program HexagonNetwork::flow_at(int i, int j, float run, int last) {
  last_ = last;
  for (const int w : {static_cast<int>(WORD_INPUT), static_cast<int>(WORD_OUTPUT), kWordSeen}) __atomic_store_n(word(w), 0, __ATOMIC_RELEASE);
  for (const VkEvent e : events->blocks) events->reset(vk.dev, e);
  return Network::flow_at(i, j, run, last);
}

void HexagonNetwork::coarse_block(Program& p, int k, bool last, int slot0, int slot1) {
  if (k)
    wait(p, {events->blocks[k - 1]});
  else
    wait(p, {events->features[slot0], events->features[slot1]});
  input(p, k, slot0, slot1, cat[k]);
  tell(p, WORD_INPUT, input_word(d, k, 0));
  if (last) wait(p, {events->blocks[k]}), tell(p, kWordSeen, 1);
}

void HexagonNetwork::full_resolution_block(Program& p, int k, int slot0, int slot1) {
  wait(p, {events->blocks[k - 1]});
  for (int y = 0; y < H / 2; y += HEAD_ROWS) {
    head(p, k, slot0, slot1, "b4_stem_rows", rows, W / 2, 0, 0, y, HEAD_ROWS);
    tell(p, WORD_INPUT, input_word(d, k, y));
  }
  wait(p, {events->blocks[k]}), tell(p, kWordSeen, 1);
}

void HexagonNetwork::meanwhile() {
  const std::vector<int> slots_now = std::move(encodes);
  const int last = last_;
  encodes.clear(), last_ = -1;
  if (slots_now.empty() && last < 0) return;
  std::string failed, stuck;
  std::atomic<bool> over{false};
  DspReturn returned;
  const auto call = [&] {
    try {
      for (size_t i = 0; i < slots_now.size(); ++i) dsp.run(index, 0, i + 1 == slots_now.size() ? last + 1 : 0, slots_now[i]);
      if (slots_now.empty() && last >= 0) dsp.run(index, 1, last + 1, 0);
    } catch (const std::exception& e) {
      failed = e.what(), over = true;
    }
    returned.finish();
  };
  const auto signal = [&] {
    try {
      const auto await = [&](int at, uint32_t value, VkEvent event) {
        wait_for(word(at), value, over);
        if (event) events->set(vk.dev, event);
      };
      for (const int slot : slots_now) await(WORD_FEATURES + slot * WORD_STEP, 1, events->features[slot]);
      for (int k = 0; k <= last; ++k) await(WORD_OUTPUT, k + 1, events->blocks[k]);
      if (last >= 0) await(kWordSeen, 1, VK_NULL_HANDLE);
      returned.wait(std::chrono::seconds(1), [&] { dsp.lose("the DSP call did not return after the last output"); });
    } catch (const std::exception& e) {
      stuck = e.what();
      events->each([&](VkEvent& event) { events->set(vk.dev, event); });  // so that the GPU comes to an end
      if (!over) dsp.lose(stuck);
    }
  };
  relay.run(call, signal);
  if (!failed.empty() || !stuck.empty()) dsp.lose(failed.empty() ? stuck : failed);
  dsp.require();
}
