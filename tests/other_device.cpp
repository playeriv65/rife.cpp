// Another program on the same GPU, for tests/test_shared_memory.py: a Vulkan device of its own that makes memory and a fence, gives their file descriptors
// away, and writes and reads pictures there. It writes only when it is let: `gate`.
#include <algorithm>
#include <cstring>
#include <memory>
#include <vector>

#include "../src/engine/vulkan/shared_memory.h"
#include "../src/engine/vulkan/vulkan.h"

namespace {

struct Memory {
  VkBuffer rows = VK_NULL_HANDLE;
  VkImage image = VK_NULL_HANDLE;
  VkDeviceMemory memory = VK_NULL_HANDLE;
  std::vector<VkBufferImageCopy> parts;  // planes, one behind the other in what the test gives
  size_t bytes = 0;                      // of those
};

struct Other {
  explicit Other(int gpu) : vk(gpu, "") {
    vk.GetDeviceQueue(vk.dev, vk.family(), 0, &queue);
    done = vk.fence(), gate = timeline(false);
    try {
      fence = timeline(true);
    } catch (const std::exception&) {  // Mesa's Vulkan for the CPU gives none away
      fence = timeline(false), gives_fence = false;
    }
  }
  ~Other() {
    vk.DeviceWaitIdle(vk.dev);
    for (const Memory& m : all) {
      if (m.rows) vk.DestroyBuffer(vk.dev, m.rows, nullptr);
      if (m.image) vk.DestroyImage(vk.dev, m.image, nullptr);
      vk.FreeMemory(vk.dev, m.memory, nullptr);
    }
    for (const VkSemaphore s : {fence, gate}) vk.DestroySemaphore(vk.dev, s, nullptr);
  }
  VkSemaphore timeline(bool given) {
    const VkExportSemaphoreCreateInfo as = {VK_STRUCTURE_TYPE_EXPORT_SEMAPHORE_CREATE_INFO, nullptr, VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_OPAQUE_FD_BIT};
    const VkSemaphoreTypeCreateInfo counts = {VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO, given ? &as : nullptr, VK_SEMAPHORE_TYPE_TIMELINE, 0};
    const VkSemaphoreCreateInfo ci = {VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO, &counts};
    VkSemaphore s = VK_NULL_HANDLE;
    Vulkan::check(vk.CreateSemaphore(vk.dev, &ci, nullptr, &s), "semaphore");
    return s;
  }
  // Submits: waits for `after`, does f, and signals `then`
  template <class F>
  void submit(VkSemaphore after, uint64_t after_value, VkSemaphore then, uint64_t then_value, VkFence finished, F f) {
    const VkCommandBuffer c = vk.commands();
    vk.begin(c);
    f(c);
    vk.barrier(c);
    vk.end(c);
    const VkPipelineStageFlags stage = VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
    const VkTimelineSemaphoreSubmitInfo values = {VK_STRUCTURE_TYPE_TIMELINE_SEMAPHORE_SUBMIT_INFO, nullptr, 1, &after_value, then ? 1u : 0u, &then_value};
    const VkSubmitInfo si = {VK_STRUCTURE_TYPE_SUBMIT_INFO, &values, 1, &after, &stage, 1, &c, then ? 1u : 0u, &then};
    Vulkan::check(vk.QueueSubmit(queue, 1, &si, finished), "submit");
  }
  void own(VkCommandBuffer c, const Memory& m, bool acquire) const {
    if (!m.image) return;  // the picture of a buffer needs no layout
    const uint32_t from = acquire ? VK_QUEUE_FAMILY_EXTERNAL : vk.family(), to = acquire ? vk.family() : VK_QUEUE_FAMILY_EXTERNAL;
    const VkImageMemoryBarrier b = {VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
                                    nullptr,
                                    VK_ACCESS_MEMORY_WRITE_BIT,
                                    VK_ACCESS_MEMORY_READ_BIT,
                                    VK_IMAGE_LAYOUT_GENERAL,
                                    VK_IMAGE_LAYOUT_GENERAL,
                                    from,
                                    to,
                                    m.image,
                                    {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}};
    vk.CmdPipelineBarrier(c, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 0, nullptr, 0, nullptr, 1, &b);
  }

  Vulkan vk;
  VkQueue queue = VK_NULL_HANDLE;
  VkSemaphore fence, gate;
  VkFence done;
  bool gives_fence = true;
  std::vector<Memory> all;
};

int descriptor(const Vulkan& vk, VkDeviceMemory m, VkExternalMemoryHandleTypeFlagBits kind) {
  const VkMemoryGetFdInfoKHR of = {VK_STRUCTURE_TYPE_MEMORY_GET_FD_INFO_KHR, nullptr, m, kind};
  int file = -1;
  Vulkan::check(reinterpret_cast<PFN_vkGetMemoryFdKHR>(vk.function("vkGetMemoryFdKHR"))(vk.dev, &of, &file), "descriptor");
  return file;
}

thread_local std::string error;
template <class F>
auto guarded(F f) -> decltype(f()) {
  try {
    return f();
  } catch (const std::exception& e) {
    error = e.what();
    return {};
  }
}

}  // namespace

#define EXPORT extern "C" __attribute__((visibility("default")))

EXPORT const char* other_error() { return error.c_str(); }
EXPORT Other* other_open(int gpu) {
  return guarded([&] { return new Other(gpu); });
}
EXPORT void other_close(Other* o) { delete o; }

EXPORT int other_fence(Other* o) {  // 0: it cannot
  if (!o->gives_fence) return 0;
  const VkSemaphoreGetFdInfoKHR of = {VK_STRUCTURE_TYPE_SEMAPHORE_GET_FD_INFO_KHR, nullptr, o->fence, VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_OPAQUE_FD_BIT};
  int file = -1;
  reinterpret_cast<PFN_vkGetSemaphoreFdKHR>(o->vk.function("vkGetSemaphoreFdKHR"))(o->vk.dev, &of, &file);
  return file;
}

// format 0: a buffer of `bytes`, else an image. Returns its number from 1 on; 0: other_error
EXPORT int other_memory(Other* o, int format, int texel, int w, int h, size_t bytes, int dma_buf, int* file, uint64_t* size) {
  return guarded([&] {
    const Vulkan& vk = o->vk;
    const VkExternalMemoryHandleTypeFlagBits kind = dma_buf ? VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT : VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT;
    Memory m;
    VkMemoryRequirements r;
    const auto width = static_cast<uint32_t>(w), height = static_cast<uint32_t>(h);
    if (!format) {
      const VkExternalMemoryBufferCreateInfo shared = {VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_BUFFER_CREATE_INFO, nullptr, kind};
      const VkBufferCreateInfo ci = {VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, &shared, 0, bytes,
                                     VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT};
      Vulkan::check(vk.CreateBuffer(vk.dev, &ci, nullptr, &m.rows), "buffer");
      vk.GetBufferMemoryRequirements(vk.dev, m.rows, &r);
      m.bytes = bytes;
    } else {
      const bool two = texel < 0;  // luma and colour, of so many bytes per sample
      const VkExternalMemoryImageCreateInfo shared = {VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO, nullptr, kind};
      const VkImageCreateInfo ci = {
          VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
          &shared,
          two ? VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT | VK_IMAGE_CREATE_EXTENDED_USAGE_BIT : VkImageCreateFlags{0},
          VK_IMAGE_TYPE_2D,
          static_cast<VkFormat>(format),
          {width, height, 1},
          1,
          1,
          VK_SAMPLE_COUNT_1_BIT,
          VK_IMAGE_TILING_OPTIMAL,
          VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_STORAGE_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT};
      Vulkan::check(vk.CreateImage(vk.dev, &ci, nullptr, &m.image), "image");
      vk.GetImageMemoryRequirements(vk.dev, m.image, &r);
      if (two) {
        const size_t luma = static_cast<size_t>(w) * h * -texel;
        m.parts = {{0, 0, 0, {VK_IMAGE_ASPECT_PLANE_0_BIT, 0, 0, 1}, {}, {width, height, 1}},
                   {luma, 0, 0, {VK_IMAGE_ASPECT_PLANE_1_BIT, 0, 0, 1}, {}, {width / 2, height / 2, 1}}};
        m.bytes = luma / 2 * 3;
      } else {
        m.parts = {{0, 0, 0, {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1}, {}, {width, height, 1}}};
        m.bytes = static_cast<size_t>(w) * h * texel;
      }
    }
    const VkMemoryDedicatedAllocateInfo alone = {VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO, nullptr, m.image};
    const VkExportMemoryAllocateInfo as = {VK_STRUCTURE_TYPE_EXPORT_MEMORY_ALLOCATE_INFO, m.image ? &alone : nullptr,
                                           static_cast<VkExternalMemoryHandleTypeFlags>(kind)};
    const auto type = static_cast<uint32_t>(vk.memory_type(r.memoryTypeBits, 0, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT));
    const VkMemoryAllocateInfo ai = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &as, r.size, type};
    Vulkan::check(vk.AllocateMemory(vk.dev, &ai, nullptr, &m.memory), "memory");
    if (m.rows) Vulkan::check(vk.BindBufferMemory(vk.dev, m.rows, m.memory, 0), "memory");
    if (m.image) Vulkan::check(vk.BindImageMemory(vk.dev, m.image, m.memory, 0), "memory");
    if (m.image)
      o->vk.run([&](VkCommandBuffer c) {  // from its first layout to that of all others
        const VkImageMemoryBarrier b = {VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
                                        nullptr,
                                        0,
                                        VK_ACCESS_MEMORY_WRITE_BIT,
                                        VK_IMAGE_LAYOUT_UNDEFINED,
                                        VK_IMAGE_LAYOUT_GENERAL,
                                        vk.family(),
                                        vk.family(),
                                        m.image,
                                        {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}};
        vk.CmdPipelineBarrier(c, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 0, nullptr, 0, nullptr, 1, &b);
      });
    *file = descriptor(vk, m.memory, kind), *size = r.size;
    o->all.push_back(m);
    return static_cast<int>(o->all.size());
  });
}

// Returns at once. The GPU writes when the gate has the value `gate`, and then the fence gets `value`
EXPORT bool other_write(Other* o, int memory, const void* data, uint64_t gate, uint64_t value) {
  return guarded([&] {
    const Memory& m = o->all.at(static_cast<size_t>(memory) - 1);
    const Buf from = o->vk.buffer(m.bytes, true);
    std::memcpy(from.host, data, m.bytes);
    o->submit(o->gate, gate, o->fence, value, VK_NULL_HANDLE, [&](VkCommandBuffer c) {
      o->own(c, m, true);
      if (m.image)
        o->vk.CmdCopyBufferToImage(c, from.b, m.image, VK_IMAGE_LAYOUT_GENERAL, static_cast<uint32_t>(m.parts.size()), m.parts.data());
      else
        o->vk.copy(c, from, Buf{m.rows}, m.bytes);
      o->own(c, m, false);
    });
    return true;
  });
}
EXPORT void other_let(Other* o, uint64_t gate) {
  const VkSemaphoreSignalInfo si = {VK_STRUCTURE_TYPE_SEMAPHORE_SIGNAL_INFO, nullptr, o->gate, gate};
  reinterpret_cast<PFN_vkSignalSemaphore>(o->vk.function("vkSignalSemaphore"))(o->vk.dev, &si);
}
EXPORT void other_wait(Other* o) { o->vk.DeviceWaitIdle(o->vk.dev); }
// What is there when the fence has the value
EXPORT bool other_read(Other* o, int memory, void* data, uint64_t value) {
  return guarded([&] {
    const Memory& m = o->all.at(static_cast<size_t>(memory) - 1);
    const Buf to = o->vk.buffer(m.bytes, true);
    o->submit(o->fence, value, VK_NULL_HANDLE, 0, o->done, [&](VkCommandBuffer c) {
      o->own(c, m, true);
      if (m.image)
        o->vk.CmdCopyImageToBuffer(c, m.image, VK_IMAGE_LAYOUT_GENERAL, to.b, static_cast<uint32_t>(m.parts.size()), m.parts.data());
      else
        o->vk.copy(c, Buf{m.rows}, to, m.bytes);
      o->own(c, m, false);
    });
    o->vk.wait(o->done);
    std::memcpy(data, to.host, m.bytes);
    return true;
  });
}

EXPORT uint32_t shared_types(uint32_t external, uint32_t buffer) {
  VkPhysicalDeviceMemoryProperties mem = {};
  for (const uint32_t flags : {0x1u, 0xbu, 0xfu, 0x1u, 0x7u, 0x21u, 0x11u}) mem.memoryTypes[mem.memoryTypeCount++].propertyFlags = flags;
  return shared_memory_types(mem, external, buffer);
}
