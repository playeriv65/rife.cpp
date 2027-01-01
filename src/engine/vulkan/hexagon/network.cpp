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
#include "dsp/calls.h"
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

// For separate images, copy the entire linear layout, including the row pitch.
void transfer(Program& p, const Buf& from, const Buf& to) {
  p.emplace_back();
  p.back().role = "copy DSP map", p.back().from = from.b, p.back().to = to.b, p.back().bytes = from.size;
}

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
    for (VkEvent& e : results) f(e);
  }
  template <class F>
  F function(const char* name) const {
    return reinterpret_cast<F>(vk.function(name));
  }
  const Vulkan& vk;
  PFN_vkSetEvent set;
  PFN_vkResetEvent reset;
  VkEvent results[SLOTS + MAX_BLOCKS] = {};
};

// Before installing weights, reuse the first 16 KiB of the actual allocation. Neither direction uses the CPU mapping of rpcmem.
static void probe_import(Vulkan& vk, const Hexagon& dsp, const Buf& host) {
  const Buf shared = vk.shared_view(0, PROBE_BYTES);
  auto* bytes = reinterpret_cast<uint8_t*>(host.host);
  const VkBufferCopy region = {0, 0, PROBE_BYTES};
  for (unsigned round = 0; round < 2; ++round) {
    probe_fill(bytes, 2 * round);
    vk.run([&](VkCommandBuffer c) { vk.CmdCopyBuffer(c, host.b, shared.b, 1, &region); });
    dsp.probe(round);
    vk.run([&](VkCommandBuffer c) { vk.CmdCopyBuffer(c, shared.b, host.b, 1, &region); });
    if (!probe_matches(bytes, 2 * round + 1)) throw Failure(RIFE_FAILED, "DSP to GPU probe");
  }
}

void HexagonNetwork::share(Vulkan& vk, Hexagon& dsp, size_t bytes, const std::vector<uint16_t>& filters) {
  const size_t length = filters.size() * sizeof(uint16_t);
  using Heap = Hexagon::Heap;
  std::string why;
  bool direct = false, mapped = false;
  Buf host;
  try {
    vk.require_import();
    host = vk.buffer(PROBE_BYTES, true);
    direct = true;
  } catch (const Failure& e) {
    why = e.what();
  }
  if (direct)
    for (const Heap heap : {Heap::cached, Heap::uncached}) {
      if (!why.empty()) why += ", ";
      why += heap == Heap::cached ? "cached rpcmem: " : "uncached rpcmem: ";
      bool imported = false;
      try {
        dsp.allocate(bytes + length, heap);
        why += vk.share(dsp.dma_buf, dsp.size);
        imported = true;
        dsp.map();
        mapped = true;
        probe_import(vk, dsp, host);
        why += " direct (2 x 16384 bytes each way verified)";
        direct = true;
        break;
      } catch (const DspFailure&) {
        throw;  // the setup call timed out and ended the DSP process
      } catch (const Failure& e) {
        if (imported) vk.discard_import(), why += ": ";
        why += e.what();
        direct = false;
        if (mapped) break;  // keep the FastRPC mapping for staged transfers
        dsp.release();
      }
    }
  if (!direct) {
    if (!mapped) {
      dsp.allocate(bytes + length, Heap::uncached);
      dsp.map();
    }
    vk.stage(dsp.size);
    why += ", CPU copies via coherent Vulkan buffers and rpcmem";
    why += dsp.stage_latency();
  }
  dsp.shared_diagnostic = why;
  const Buf to = vk.shared_buffer(length);
  dsp.write(to.at, filters.data(), length);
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
    : Network(vulkan, w, f, picture, off),
      dsp(unit),
      index(dsp.load(description(picture))),
      events(vk.staged() || vk.dsp_timeline() ? nullptr : new Events(vulkan)) {}
HexagonNetwork::~HexagonNetwork() = default;

void HexagonNetwork::wait_for_result(Launch& l, uint32_t result) const {
  l.after = result;
  if (events && result) {
    l.event = events->results[result - 1];
    events->reset(vk.dev, l.event);
    l.after = 0;
  }
}

size_t HexagonNetwork::description(Size picture) {
  static_assert(SLOTS == Frames::kSlots && MAX_BLOCKS == kMaxBlocks, "dsp/net.h does not fit the engine");
  if (!vk.d.constant_registers) vk.refuse("the DSP works beside the kernels for pixels only");
  const Model& model = weights.model;
  static_assert(sizeof(NetDesc) <= WORDS && kWordSeen + 4 <= SHARED_START);
  const bool direct = !vk.staged();
  const Buf page = vk.shared_buffer(direct ? SHARED_START : sizeof(NetDesc));
  NetDesc d = {};
  describe(d, model, picture);
  if (direct) {
    // Each group writes 7 or 15 rows after the halo in head.slang.
    d.head_rows = vk.d.group_lanes < 256 ? 42 : 45;
    description_ = reinterpret_cast<NetDesc*>(dsp.memory + page.at);
    dsp.write(page.at, nullptr, SHARED_START);
    for (int i = WORDS; i <= kWordSeen; i += WORD_STEP) words.push_back(vk.shared_view(page.at + i, WORD_STEP));
  }
  for (int i = 0; i < SLOTS; ++i) {
    luma[i] = direct ? slots[i].luma_memory : vk.shared_buffer(slots[i].luma_memory.size);
    encoded[i] = direct ? slots[i].features_memory : vk.shared_buffer(slots[i].features_memory.size);
  }
  d.luma = plane(luma[0], slots[0].luma), d.features = plane(encoded[0], slots[0].features);
  d.luma_slot = plane(luma[1], slots[1].luma).at - d.luma.at;
  d.features_slot = plane(encoded[1], slots[1].features).at - d.features.at;
  if (plane(luma[2], slots[2].luma).at - d.luma.at != 2 * d.luma_slot || plane(encoded[2], slots[2].features).at - d.features.at != 2 * d.features_slot)
    throw Failure(RIFE_FAILED, "the slots do not follow each other");
  for (int k = 0; k < d.blocks; ++k) {
    const int hk = H / d.scale[k], wk = W / d.scale[k];
    result[k] = direct ? level[k] : vk.shared_buffer(level[k].size);
    d.flow[k] = plane(result[k], flow[k]), d.mask[k] = plane(result[k], mask[k]);
    if (d.scale[k] == 1) {
      rows = vk.shared_buffer(static_cast<size_t>(H) / 2 * (W / 2) * 32);
      d.half = {static_cast<uint32_t>(rows.at), static_cast<uint32_t>(W / 2 * 32)};
      continue;
    }
    for (int i = 0; i < 2; ++i) d.g[k][i] = plane(result[k], g[k][i]);
    ConvMap& m = cat[k];  // split by parity, 32 channels per pixel, no margin
    m.h = hk / 2, m.w = m.pitch = wk / 2, m.channels = m.ps = m.ps1 = 32, m.cs = 16, m.plane = m.h * m.w, m.parity = true;
    m.buf = vk.shared_buffer(static_cast<size_t>(4) * m.plane * 64);
    // The first input shader writes 16 of the 32 fp16 channels read by HMX.
    if (!k) {
      if (vk.staged())
        std::memset(m.buf.host, 0, m.buf.size);
      else
        dsp.write(m.buf.at, nullptr, m.buf.size);
    }
    d.cat[k] = {static_cast<uint32_t>(m.buf.at), static_cast<uint32_t>(m.w * 64)}, d.cat_plane[k] = static_cast<uint32_t>(m.plane * 64);
  }
  d.weights = dsp.weights, d.weight_bytes = dsp.weight_bytes;
  dsp.write(page.at, &d, sizeof(d));
  return page.at;
}

void HexagonNetwork::stage(Program& p, int number, int slot, const Buf& in, const Buf& out) {
  p.emplace_back();
  p.back().role = "DSP";
  p.back().dsp = [this, number, slot, in, out] {
    const auto copy = [&](const Buf& map, bool to_dsp) {
      const auto start = std::chrono::steady_clock::now();
      dsp.copy(relay, map.at, map.host, map.size, to_dsp);
      dsp.copy_ms += std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
      dsp.copied_bytes += map.size;
    };
    copy(in, true);
    DspReturn returned;
    std::string failed;
    relay.run(
        [&] {
          try {
            dsp.dsp_ms += dsp.run(index, number, number, slot)[1] / 1000;
          } catch (const std::exception& e) {
            failed = e.what();
          }
          returned.finish();
        },
        [&] { returned.wait(std::chrono::seconds(1), [&] { dsp.lose("the DSP stage did not return"); }); });
    if (!failed.empty()) dsp.lose(failed);
    dsp.require();
    copy(out, false);
  };
}

uint32_t* HexagonNetwork::word(int at) const { return reinterpret_cast<uint32_t*>(reinterpret_cast<char*>(description_) + at); }

void HexagonNetwork::wait(Program& p, uint32_t blocks) {
  p.emplace_back();
  p.back().role = "wait for the DSP", p.back().after = blocks + 1;  // cached with one new frame
}
void HexagonNetwork::tell(Program& p, int at, uint32_t value) const {
  p.emplace_back();
  p.back().role = "tell the DSP", p.back().word = words[(at - WORDS) / WORD_STEP], p.back().value = value;
}

Program HexagonNetwork::encode(int slot, bool full_range, int chroma_location) {
  if (vk.staged()) return Network::encode(slot, full_range, chroma_location);
  encodes.push_back(slot);
  for (const int w : {WORD_LUMA, WORD_FEATURES}) __atomic_store_n(word(w + slot * WORD_STEP), 0, __ATOMIC_RELEASE);
  Program p = Network::encode(slot, full_range, chroma_location);
  for (Launch& l : p)
    if (l.after) wait_for_result(l, static_cast<uint32_t>(encodes.size()));
  return p;
}
void HexagonNetwork::features(Program& p, int slot) {
  if (vk.staged()) {
    transfer(p, slots[slot].luma_memory, luma[slot]);
    stage(p, 0, slot, luma[slot], encoded[slot]);
    transfer(p, encoded[slot], slots[slot].features_memory);
    return;
  }
  tell(p, WORD_LUMA + slot * WORD_STEP, 1);
  if (weights.model.area_inputs) wait(p, 0);  // their means come next
}

Program HexagonNetwork::flow_at(int i, int j, float run, int last) {
  if (vk.staged()) return Network::flow_at(i, j, run, last);
  last_ = last;
  for (const int w : {static_cast<int>(WORD_INPUT), static_cast<int>(WORD_OUTPUT), kWordSeen}) __atomic_store_n(word(w), 0, __ATOMIC_RELEASE);
  Program p = Network::flow_at(i, j, run, last);
  // The cached program is the same with zero, one or two new frames. The DSP returns the encodes in order, then the blocks.
  for (Launch& l : p)
    if (l.after) wait_for_result(l, l.after - 1 + static_cast<uint32_t>(encodes.size()));
  return p;
}

void HexagonNetwork::coarse_block(Program& p, int k, bool last, int slot0, int slot1) {
  if (vk.staged()) {
    input(p, k, slot0, slot1, cat[k]);
    stage(p, k + 1, 0, cat[k].buf, result[k]);
    transfer(p, result[k], level[k]);
    return;
  }
  if (k || !weights.model.area_inputs) wait(p, k);
  input(p, k, slot0, slot1, cat[k]);
  tell(p, WORD_INPUT, input_word(description_, k, 0));
  if (last) wait(p, k + 1), tell(p, kWordSeen, 1);
}

void HexagonNetwork::full_resolution_block(Program& p, int k, int slot0, int slot1) {
  if (vk.staged()) {
    head(p, k, slot0, slot1, "b4_stem_rows", rows, W / 2, 0, 0, 0, H / 2);
    stage(p, k + 1, 0, rows, result[k]);
    transfer(p, result[k], level[k]);
    return;
  }
  wait(p, k);
  for (int y = 0; y < H / 2; y += description_->head_rows) {
    head(p, k, slot0, slot1, "b4_stem_rows", rows, W / 2, 0, 0, y, description_->head_rows);
    tell(p, WORD_INPUT, input_word(description_, k, y));
  }
  wait(p, k + 1), tell(p, kWordSeen, 1);
}

void HexagonNetwork::replay(int slot, int last) {
  encodes.assign(1, slot);
  last_ = last;
  for (const int w : {WORD_LUMA, WORD_FEATURES}) __atomic_store_n(word(w + slot * WORD_STEP), 0, __ATOMIC_RELEASE);
  for (const int w : {static_cast<int>(WORD_INPUT), static_cast<int>(WORD_OUTPUT), kWordSeen}) __atomic_store_n(word(w), 0, __ATOMIC_RELEASE);
  for (int i = 0; i < last + 2; ++i) Vulkan::check(events->reset(vk.dev, events->results[i]), "reset event");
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
  size_t next = 0;
  const auto advance = [&] {
    if (events)
      events->set(vk.dev, events->results[next++]);
    else
      vk.advance_dsp();
  };
  const auto signal = [&] {
    try {
      for (const int slot : slots_now) {
        wait_for(word(WORD_FEATURES + slot * WORD_STEP), 1, over);
        advance();
      }
      for (int k = 0; k <= last; ++k) {
        wait_for(word(WORD_OUTPUT), k + 1, over);
        advance();
      }
      if (last >= 0) wait_for(word(kWordSeen), 1, over);
      returned.wait(std::chrono::seconds(1), [&] { dsp.lose("the DSP call did not return after the last output"); });
    } catch (const std::exception& e) {
      stuck = e.what();
      if (events) events->each([&](VkEvent& event) { events->set(vk.dev, event); });
      if (!over) dsp.lose(stuck);
    }
  };
  relay.run(call, signal);
  if (!failed.empty() || !stuck.empty()) dsp.lose(failed.empty() ? stuck : failed);
  dsp.require();
}
