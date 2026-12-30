#include "shared.h"

#include <unistd.h>

#include <algorithm>
#include <iterator>
#include <string>

#include "../../core/compare.h"
#include "../../core/failure.h"

using namespace kernel_arguments;

namespace {

struct Format {
  VkFormat whole, plane[2];  // the second plane has U and V
  float scale;               // TextureArgs
};
// In the order of rife_format
constexpr Format kFormats[] = {
    {},
    {VK_FORMAT_R8G8B8A8_UNORM, {VK_FORMAT_R8G8B8A8_UNORM}, 1},
    {VK_FORMAT_B8G8R8A8_UNORM, {VK_FORMAT_B8G8R8A8_UNORM}, 1},
    {VK_FORMAT_A2B10G10R10_UNORM_PACK32, {VK_FORMAT_A2B10G10R10_UNORM_PACK32}, 1},
    {VK_FORMAT_R16G16B16A16_SFLOAT, {VK_FORMAT_R16G16B16A16_SFLOAT}, 1},
    {VK_FORMAT_G8_B8R8_2PLANE_420_UNORM, {VK_FORMAT_R8_UNORM, VK_FORMAT_R8G8_UNORM}, 1},
    {VK_FORMAT_G10X6_B10X6R10X6_2PLANE_420_UNORM_3PACK16, {VK_FORMAT_R16_UNORM, VK_FORMAT_R16G16_UNORM}, 65535.f / (1023 << 6)},  // 10 bits at the top of 16
};
int planes_of(const rife_memory_info& s) { return kFormats[s.format].plane[1] ? 2 : 1; }

VkExternalMemoryHandleTypeFlagBits kind_of(const rife_memory_info& s) {
  switch (s.kind) {
    case RIFE_OPAQUE_FD:
      return VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT;
    case RIFE_DMA_BUF:
      return VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;
    default:
      throw Failure(RIFE_BAD_ARGUMENT, "this system has no shared memory of this kind");
  }
}

PFN_vkVoidFunction find(const Vulkan& vk, const char* name) {
  auto f = vk.function(name);
  if (!f) f = vk.function((std::string(name) + "KHR").c_str());  // before it became a part of Vulkan
  if (!f) throw Failure(RIFE_FAILED, "the driver of " + vk.d.name + " cannot share memory: it has no " + name);
  return f;
}
template <class F>
F function(const Vulkan& vk, const char* name) {
  return reinterpret_cast<F>(find(vk, name));
}

int duplicate(intptr_t file) {  // for the driver, to which a descriptor belongs that it imports
  const int own = dup(static_cast<int>(file));
  if (own < 0) throw Failure(RIFE_BAD_ARGUMENT, "shared memory: a descriptor is not open");  // NVIDIA's driver does not notice
  return own;
}

}  // namespace

struct rife_memory {
  rife_memory(const Vulkan& vulkan, const rife_memory_info& info) : vk(vulkan), s(info) {}
  ~rife_memory() {
    for (const VkImageView v : view)
      if (v) vk.DestroyImageView(vk.dev, v, nullptr);
    if (image) vk.DestroyImage(vk.dev, image, nullptr);
    if (rows.b) vk.DestroyBuffer(vk.dev, rows.b, nullptr);
    if (memory) vk.FreeMemory(vk.dev, memory, nullptr);
    if (fence) vk.DestroySemaphore(vk.dev, fence, nullptr);
  }
  rife_memory(const rife_memory&) = delete;
  rife_memory& operator=(const rife_memory&) = delete;
  Img plane(int p) const {
    Img i;
    i.i = image, i.v = view[p];
    return i;
  }
  const Vulkan& vk;
  const rife_memory_info s;
  VkImage image = VK_NULL_HANDLE;
  VkImageView view[2] = {};
  Buf rows;
  VkDeviceMemory memory = VK_NULL_HANDLE;
  VkSemaphore fence = VK_NULL_HANDLE;
};

SharedFrames::SharedFrames(Vulkan& vk, const Frames& frames) : vk_(vk), frames_(frames) {}
SharedFrames::~SharedFrames() = default;  // no call runs any more, and each has waited for the GPU

rife_memory* SharedFrames::import(const rife_memory_info& s) {
  require_format(s);
  require_room(s, frames_.plane[0].size);
  auto m = std::make_unique<rife_memory>(vk_, s);
  import_memory(*m);
  if (s.fence) import_fence(*m);
  const std::lock_guard<std::mutex> lock(mutex_);
  memory_.push_back(std::move(m));
  return memory_.back().get();
}

void SharedFrames::free(rife_memory* memory) {
  const std::lock_guard<std::mutex> lock(mutex_);
  const auto it = std::find_if(memory_.begin(), memory_.end(), [&](const auto& m) { return m.get() == memory; });
  if (it != memory_.end()) memory_.erase(it);
}

bool SharedFrames::owns(const rife_memory* memory) const {
  const std::lock_guard<std::mutex> lock(mutex_);
  return std::any_of(memory_.begin(), memory_.end(), [&](const auto& m) { return m.get() == memory; });
}

void SharedFrames::import_memory(rife_memory& m) const {
  const rife_memory_info& s = m.s;
  const VkExternalMemoryHandleTypeFlagBits kind = kind_of(s);
  VkMemoryRequirements needed;
  if (s.format == RIFE_ROWS) {
    const VkExternalMemoryBufferCreateInfo shared = {VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_BUFFER_CREATE_INFO, nullptr, kind};
    const VkBufferCreateInfo ci = {VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, &shared, 0, s.size, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT};
    Vulkan::check(vk_.CreateBuffer(vk_.dev, &ci, nullptr, &m.rows.b), "buffer in shared memory");
    vk_.GetBufferMemoryRequirements(vk_.dev, m.rows.b, &needed);
  } else {
    const VkExternalMemoryImageCreateInfo shared = {VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO, nullptr, kind};
    const VkImageCreateInfo ci = {VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
                                  &shared,
                                  planes_of(s) == 2 ? VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT | VK_IMAGE_CREATE_EXTENDED_USAGE_BIT : VkImageCreateFlags{0},
                                  VK_IMAGE_TYPE_2D,
                                  kFormats[s.format].whole,
                                  {static_cast<uint32_t>(s.width), static_cast<uint32_t>(s.height), 1},
                                  1,
                                  1,
                                  VK_SAMPLE_COUNT_1_BIT,
                                  VK_IMAGE_TILING_OPTIMAL,
                                  VK_IMAGE_USAGE_SAMPLED_BIT | (s.written ? VkImageUsageFlags{VK_IMAGE_USAGE_STORAGE_BIT} : 0)};
    if (!vk_.imports(ci, kind)) throw Failure(RIFE_FAILED, "the driver of " + vk_.d.name + " does not share textures of this kind and format");
    Vulkan::check(vk_.CreateImage(vk_.dev, &ci, nullptr, &m.image), "image in shared memory");
    vk_.GetImageMemoryRequirements(vk_.dev, m.image, &needed);
  }

  const std::string what = "the driver does not take this shared memory. It must have the format and size that are given, and be on " + vk_.d.name;
  uint32_t types = needed.memoryTypeBits;
  const VkMemoryDedicatedAllocateInfo alone = {VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO, nullptr, m.image};
  const void* const next = m.image ? &alone : nullptr;
  if (s.kind == RIFE_DMA_BUF) {
    VkMemoryFdPropertiesKHR of = {VK_STRUCTURE_TYPE_MEMORY_FD_PROPERTIES_KHR};
    Vulkan::check(function<PFN_vkGetMemoryFdPropertiesKHR>(vk_, "vkGetMemoryFdPropertiesKHR")(vk_.dev, kind, static_cast<int>(s.handle), &of), what);
    types &= of.memoryTypeBits;
  }
  const int file = duplicate(s.handle);
  const VkImportMemoryFdInfoKHR from = {VK_STRUCTURE_TYPE_IMPORT_MEMORY_FD_INFO_KHR, next, kind, file};
  if (s.size && s.size < needed.size) throw Failure(RIFE_BAD_ARGUMENT, "shared memory: the size is smaller than what the driver needs for it");
  const auto type = static_cast<uint32_t>(vk_.memory_type(types, 0, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT));
  const VkMemoryAllocateInfo ai = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &from, s.size ? s.size : needed.size, type};
  const VkResult made = vk_.AllocateMemory(vk_.dev, &ai, nullptr, &m.memory);
  if (made != VK_SUCCESS) close(file);
  Vulkan::check(made, what);
  if (m.rows.b) return Vulkan::check(vk_.BindBufferMemory(vk_.dev, m.rows.b, m.memory, 0), "buffer in shared memory");
  Vulkan::check(vk_.BindImageMemory(vk_.dev, m.image, m.memory, 0), "image in shared memory");
  for (int p = 0; p < planes_of(s); ++p) {
    const VkImageAspectFlags part = planes_of(s) == 1 ? VK_IMAGE_ASPECT_COLOR_BIT : p ? VK_IMAGE_ASPECT_PLANE_1_BIT : VK_IMAGE_ASPECT_PLANE_0_BIT;
    const VkImageViewCreateInfo vi = {
        VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, nullptr, 0, m.image, VK_IMAGE_VIEW_TYPE_2D, kFormats[s.format].plane[p], {}, {part, 0, 1, 0, 1}};
    Vulkan::check(vk_.CreateImageView(vk_.dev, &vi, nullptr, &m.view[p]), "image in shared memory");
  }
}

void SharedFrames::import_fence(rife_memory& m) const {
  const std::string what = "the driver of " + vk_.d.name + " does not take this fence";
  if (!vk_.d.timelines) throw Failure(RIFE_FAILED, what + ": it has no timeline semaphores");
  const VkSemaphoreTypeCreateInfo counts = {VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO, nullptr, VK_SEMAPHORE_TYPE_TIMELINE, 0};
  const VkSemaphoreCreateInfo ci = {VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO, &counts};
  Vulkan::check(vk_.CreateSemaphore(vk_.dev, &ci, nullptr, &m.fence), "fence");
  const auto import = function<PFN_vkImportSemaphoreFdKHR>(vk_, "vkImportSemaphoreFdKHR");
  const int file = duplicate(m.s.fence);
  constexpr VkExternalSemaphoreHandleTypeFlagBits kKind = VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_OPAQUE_FD_BIT;
  const VkImportSemaphoreFdInfoKHR from = {VK_STRUCTURE_TYPE_IMPORT_SEMAPHORE_FD_INFO_KHR, nullptr, m.fence, 0, kKind, file};
  const VkResult made = import(vk_.dev, &from);
  if (made != VK_SUCCESS) close(file);
  Vulkan::check(made, what);
}

// By the processor, not by the GPU: work that the GPU has and that waits for nothing could never be taken back
void SharedFrames::wait(const rife_shared& use) const {
  constexpr uint64_t kLongest = 2'000'000'000;
  if ((use.wait || use.signal) && !use.memory->fence) throw Failure(RIFE_BAD_ARGUMENT, "this shared memory was imported without a fence");
  if (!use.wait) return;
  const VkSemaphoreWaitInfo of = {VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO, nullptr, 0, 1, &use.memory->fence, &use.wait};
  const VkResult r = function<PFN_vkWaitSemaphores>(vk_, "vkWaitSemaphores")(vk_.dev, &of, kLongest);
  if (r == VK_TIMEOUT) throw Failure(RIFE_FAILED, "the fence of a frame or an output has not reached " + std::to_string(use.wait) + " after 2 seconds");
  Vulkan::check(r, "a fence of another program");
}

void SharedFrames::signal(const rife_shared& use) const {
  if (!use.signal) return;
  const VkSemaphoreSignalInfo of = {VK_STRUCTURE_TYPE_SEMAPHORE_SIGNAL_INFO, nullptr, use.memory->fence, use.signal};
  Vulkan::check(function<PFN_vkSignalSemaphore>(vk_, "vkSignalSemaphore")(vk_.dev, &of), "a fence of another program");
}

// Between the engine and whoever else uses the memory
void SharedFrames::own(VkCommandBuffer c, const rife_memory& m, bool acquire) const {
  constexpr VkAccessFlags kAccess = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT;
  const VkAccessFlags before = acquire ? 0 : kAccess, after = acquire ? kAccess : 0;
  const uint32_t from = acquire ? VK_QUEUE_FAMILY_EXTERNAL : vk_.family(), to = acquire ? vk_.family() : VK_QUEUE_FAMILY_EXTERNAL;
  const VkImageSubresourceRange all = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
  const VkImageMemoryBarrier image = {
      VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, nullptr, before, after, VK_IMAGE_LAYOUT_GENERAL, VK_IMAGE_LAYOUT_GENERAL, from, to, m.image, all};
  const VkBufferMemoryBarrier rows = {VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER, nullptr, before, after, from, to, m.rows.b, 0, VK_WHOLE_SIZE};
  vk_.CmdPipelineBarrier(c, acquire ? VK_PIPELINE_STAGE_ALL_COMMANDS_BIT : VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                         acquire ? VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT : VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 0, nullptr, m.image ? 0 : 1, &rows,
                         m.image ? 1 : 0, &image);
}

void SharedFrames::run(VkCommandBuffer c, Launch& l, const Kernel& kernel, const std::vector<Bind>& binds, const void* args, size_t bytes, Size n) const {
  const std::vector<char> values(static_cast<const char*>(args), static_cast<const char*>(args) + bytes);
  if (l.pipe)
    vk_.bind(l, binds), l.args = values;
  else
    l = vk_.launch(kernel, "shared memory", binds, values, static_cast<uint32_t>(n.w), static_cast<uint32_t>(n.h));
  vk_.record(c, l);
}

static void require(bool ok, const char* what) {
  if (!ok) throw Failure(RIFE_BAD_ARGUMENT, std::string("shared memory: ") + what);
}

void SharedFrames::require_format(const rife_memory_info& s) const {
  const rife_video& v = frames_.video;
  require(s.format >= RIFE_ROWS && s.format < static_cast<int>(std::size(kFormats)), "there is no such format");
  require(!s.modifier, "of a dma-buf only rows can be read (modifier 0, linear), no layout of a driver");
  if (s.format == RIFE_ROWS) return require(frames_.samples, "rows need a video with an order (rife_order)");
  require(s.kind != RIFE_DMA_BUF, "a dma-buf can only have rows (RIFE_ROWS)");
  if (planes_of(s) == 1) return require(v.rgb, "a texture in RGB is for videos in RGB");
  require(!v.rgb && v.subsample_x && v.subsample_y, "NV12 and P010 are for videos in 4:2:0");
}

// n: of the frame
void SharedFrames::require_room(const rife_memory_info& s, Size n) const {
  if (s.format != RIFE_ROWS) return require(s.width >= n.w && s.height >= n.h, "the texture is smaller than the frame");
  // `pack` writes four pixels at a time, or two of 16 bits
  require(s.stride % 4 == 0 && s.stride >= static_cast<ptrdiff_t>(tiles(n.w, 4)) * 4 * frames_.samples * frames_.packed_bytes,
          "the stride is no multiple of 4 bytes, or has no room for a multiple of 4 pixels");
  require(s.offset % 256 == 0 && s.size >= s.offset + static_cast<uint64_t>(s.stride) * n.h, "the offset is no multiple of 256 bytes, or the size too small");
}

void SharedFrames::read(VkCommandBuffer c, int job, int which, const rife_memory& m, int slot) {
  const rife_memory_info& s = m.s;
  const Size n = frames_.plane[0].given;
  require_room(s, n);
  const Size groups = {tiles(n.h, 8), tiles(n.w, 16)};
  const Img* const to = frames_.scaled() ? frames_.whole : frames_.slot[slot].plane;
  own(c, m, true);
  if (s.format == RIFE_ROWS) {
    const PackArgs a = {{}, n.h, n.w, 0, static_cast<int>(s.stride / 4), frames_.samples, Samples(frames_.video).blue_first ? 2 : 0, 0};
    run(c, launches_[job][which][0], frames_.sized("unpack", frames_.packed_bytes), {Bind::part(m.rows, s.offset), to[0], to[1], to[2]}, &a, sizeof(a), groups);
  } else {
    const VkSampler sampler = vk_.sampler(Vulkan::NEAREST);
    const TextureArgs a = {{}, {}, n.h, n.w, planes_of(s), kFormats[s.format].scale, frames_.codes, frames_.one};
    run(c, launches_[job][which][1], frames_.sized("texture_in", frames_.plane[0].bytes),
        {{m.plane(0), sampler}, {m.plane(planes_of(s) - 1), sampler}, to[0], to[1], to[2]}, &a, sizeof(a), groups);
  }
  own(c, m, false);
}

void SharedFrames::write(VkCommandBuffer c, int job, const rife_memory& m) {
  const rife_memory_info& s = m.s;
  require(s.written || s.format == RIFE_ROWS, "the texture was not imported for outputs (`written`)");
  const Size n = frames_.plane[0].size;
  own(c, m, true);
  if (s.format == RIFE_ROWS) {
    const PackArgs a = frames_.pack_args(static_cast<int>(s.stride / 4));
    run(c, launches_[job][2][0], frames_.sized("pack", frames_.packed_bytes), {frames_.output, Bind::part(m.rows, s.offset)}, &a, sizeof(a),
        {tiles(n.h, 8), tiles(frames_.plane[0].row_words, 16)});
  } else {
    TextureArgs a = {{}, {}, n.h, n.w, planes_of(s), kFormats[s.format].scale, frames_.codes, frames_.one};
    for (int p = 0; p < 3; ++p) a.at[p] = frames_.plane[p].at, a.pitch[p] = frames_.plane[p].row_words;
    run(c, launches_[job][2][1], frames_.sized("texture_out", frames_.plane[0].bytes), {frames_.output, m.plane(0), m.plane(planes_of(s) - 1)}, &a, sizeof(a),
        {tiles(n.h, 8), tiles(n.w, 16)});
  }
  own(c, m, false);
}
