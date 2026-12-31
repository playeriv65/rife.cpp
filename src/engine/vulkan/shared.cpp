#include "shared.h"

#ifdef _WIN32
#include <windows.h>
#undef CreateSemaphore  // a function of Vulkan has this name too
#include <vulkan/vulkan_win32.h>
#else
#include <unistd.h>
#endif

#include <algorithm>
#include <iterator>
#include <string>
#include <utility>

#include "../../core/compare.h"
#include "direct3d.h"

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
#ifdef _WIN32
    case RIFE_OPAQUE_WIN32:
      return VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_WIN32_BIT;
#else
    case RIFE_OPAQUE_FD:
      return VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT;
    case RIFE_DMA_BUF:
      return VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT;
#endif
    default:
      throw Failure(RIFE_BAD_ARGUMENT, "this system has no shared memory of this kind");
  }
}

#ifndef _WIN32
int duplicate(intptr_t file) {  // for the driver, to which a descriptor belongs that it imports
  const int own = dup(static_cast<int>(file));
  if (own < 0) throw Failure(RIFE_BAD_ARGUMENT, "shared memory: a descriptor is not open");  // NVIDIA's driver does not notice
  return own;
}
#endif

}  // namespace

// An image that is all of an allocation of somebody else
struct SharedFrames::Texture {
  Texture(const Vulkan& vk, VkExternalMemoryHandleTypeFlagBits kind, intptr_t handle, uint64_t size, const Format& format, Size n, bool written);
  ~Texture() {
    for (const VkImageView v : view)
      if (v) vk.DestroyImageView(vk.dev, v, nullptr);
    if (image) vk.DestroyImage(vk.dev, image, nullptr);
    if (memory) vk.FreeMemory(vk.dev, memory, nullptr);
  }
  Texture(const Texture&) = delete;
  Texture& operator=(const Texture&) = delete;
  Img plane(int p) const {
    Img i;
    i.i = image, i.v = view[p];
    return i;
  }
  const Vulkan& vk;
  VkImage image = VK_NULL_HANDLE;
  VkImageView view[2] = {};
  VkDeviceMemory memory = VK_NULL_HANDLE;
};

struct rife_memory {
  rife_memory(const Vulkan& vulkan, const rife_memory_info& info) : vk(vulkan), s(info) {}
  ~rife_memory() {
    if (rows.b) vk.DestroyBuffer(vk.dev, rows.b, nullptr);
    if (memory) vk.FreeMemory(vk.dev, memory, nullptr);
    if (fence) vk.DestroySemaphore(vk.dev, fence, nullptr);
  }
  rife_memory(const rife_memory&) = delete;
  rife_memory& operator=(const rife_memory&) = delete;
  const Vulkan& vk;
  rife_memory_info s;
  std::unique_ptr<SharedFrames::Texture> texture;  // none: rows, or it has to be copied
  Buf rows;
  VkDeviceMemory memory = VK_NULL_HANDLE;  // of the rows
  VkSemaphore fence = VK_NULL_HANDLE;
#ifdef _WIN32
  std::unique_ptr<direct3d::Texture> direct3d;  // the caller's
#endif
};

struct SharedFrames::Copied {  // textures of ours, and the same opened by Vulkan
#ifdef _WIN32
  direct3d::Copies copies;
  std::unique_ptr<Texture> plane[2];
#endif
};

static void require(bool ok, const char* what) {
  if (!ok) throw Failure(RIFE_BAD_ARGUMENT, std::string("shared memory: ") + what);
}

namespace {

// The memory behind a handle, for a buffer or an image that needs so much of it. alone: the image that is all of it
VkDeviceMemory opened(const Vulkan& vk, VkExternalMemoryHandleTypeFlagBits kind, intptr_t handle, uint64_t size, const VkMemoryRequirements& needed,
                      const VkMemoryDedicatedAllocateInfo* alone) {
  const std::string what = "the driver does not take this shared memory. It must have the format and size that are given, and be on " + vk.d.name;
  uint32_t types = needed.memoryTypeBits;
#ifdef _WIN32
  auto* const file = reinterpret_cast<HANDLE>(handle);  // NOLINT(performance-no-int-to-ptr): the driver takes a reference to what is behind it
  if (kind != VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_WIN32_BIT) {
    VkMemoryWin32HandlePropertiesKHR of = {VK_STRUCTURE_TYPE_MEMORY_WIN32_HANDLE_PROPERTIES_KHR};
    Vulkan::check(function<PFN_vkGetMemoryWin32HandlePropertiesKHR>(vk, "vkGetMemoryWin32HandlePropertiesKHR")(vk.dev, kind, file, &of), what);
    types &= of.memoryTypeBits;
  }
  const VkImportMemoryWin32HandleInfoKHR from = {VK_STRUCTURE_TYPE_IMPORT_MEMORY_WIN32_HANDLE_INFO_KHR, alone, kind, file, nullptr};
#else
  if (kind == VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT) {
    VkMemoryFdPropertiesKHR of = {VK_STRUCTURE_TYPE_MEMORY_FD_PROPERTIES_KHR};
    Vulkan::check(function<PFN_vkGetMemoryFdPropertiesKHR>(vk, "vkGetMemoryFdPropertiesKHR")(vk.dev, kind, static_cast<int>(handle), &of), what);
    types &= of.memoryTypeBits;
  }
#endif
  if (size && size < needed.size) throw Failure(RIFE_BAD_ARGUMENT, "shared memory: the size is smaller than what the driver needs for it");
  const auto type = static_cast<uint32_t>(vk.memory_type(types, 0, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT));
#ifndef _WIN32
  const int file = duplicate(handle);
  const VkImportMemoryFdInfoKHR from = {VK_STRUCTURE_TYPE_IMPORT_MEMORY_FD_INFO_KHR, alone, kind, file};
#endif
  const VkMemoryAllocateInfo ai = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &from, size ? size : needed.size, type};
  VkDeviceMemory memory = VK_NULL_HANDLE;
  const VkResult made = vk.AllocateMemory(vk.dev, &ai, nullptr, &memory);
#ifndef _WIN32
  if (made != VK_SUCCESS) close(file);
#endif
  Vulkan::check(made, what);
  return memory;
}

}  // namespace

SharedFrames::Texture::Texture(const Vulkan& vulkan, VkExternalMemoryHandleTypeFlagBits kind, intptr_t handle, uint64_t size, const Format& format, Size n,
                               bool written)
    : vk(vulkan) {
  const int planes = format.plane[1] ? 2 : 1;
  for (int p = 0; written && p < planes; ++p)
    if (!vk.writes(format.plane[p])) throw Failure(RIFE_NO_DEVICE, "the GPU cannot write this texture plane without a shader format");
  const VkExternalMemoryImageCreateInfo shared = {VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO, nullptr,
                                                  static_cast<VkExternalMemoryHandleTypeFlags>(kind)};
  const VkImageCreateInfo ci = {VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
                                &shared,
                                planes == 2 ? VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT | VK_IMAGE_CREATE_EXTENDED_USAGE_BIT : VkImageCreateFlags{0},
                                VK_IMAGE_TYPE_2D,
                                format.whole,
                                {static_cast<uint32_t>(n.w), static_cast<uint32_t>(n.h), 1},
                                1,
                                1,
                                VK_SAMPLE_COUNT_1_BIT,
                                VK_IMAGE_TILING_OPTIMAL,
                                VK_IMAGE_USAGE_SAMPLED_BIT | (written ? VkImageUsageFlags{VK_IMAGE_USAGE_STORAGE_BIT} : 0)};
  if (!vk.supports(ci, kind)) throw Failure(RIFE_FAILED, "the driver of " + vk.d.name + " does not share textures of this kind and format");
  Vulkan::check(vk.CreateImage(vk.dev, &ci, nullptr, &image), "image in shared memory");
  VkMemoryRequirements needed;
  vk.GetImageMemoryRequirements(vk.dev, image, &needed);
  const VkMemoryDedicatedAllocateInfo alone = {VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO, nullptr, image};
  memory = opened(vk, kind, handle, size, needed, &alone);
  Vulkan::check(vk.BindImageMemory(vk.dev, image, memory, 0), "image in shared memory");
  for (int p = 0; p < planes; ++p) {
    const VkImageAspectFlags part = planes == 1 ? VK_IMAGE_ASPECT_COLOR_BIT : p ? VK_IMAGE_ASPECT_PLANE_1_BIT : VK_IMAGE_ASPECT_PLANE_0_BIT;
    const VkImageViewCreateInfo vi = {
        VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, nullptr, 0, image, VK_IMAGE_VIEW_TYPE_2D, format.plane[p], {}, {part, 0, 1, 0, 1}};
    Vulkan::check(vk.CreateImageView(vk.dev, &vi, nullptr, &view[p]), "image in shared memory");
  }
}

#ifdef _WIN32
static std::unique_ptr<SharedFrames::Texture> open_direct3d(const Vulkan& vk, const direct3d::Handle& h, const Format& format, Size n, bool written) {
  const auto kind = h.twelve ? VK_EXTERNAL_MEMORY_HANDLE_TYPE_D3D12_RESOURCE_BIT : VK_EXTERNAL_MEMORY_HANDLE_TYPE_D3D11_TEXTURE_BIT;
  const std::unique_ptr<void, decltype(&CloseHandle)> closes(h.handle, &CloseHandle);
  return std::make_unique<SharedFrames::Texture>(vk, kind, reinterpret_cast<intptr_t>(h.handle), 0, format, n, written);
}
#endif

SharedFrames::SharedFrames(Vulkan& vk, const Frames& frames) : vk_(vk), frames_(frames) {}
SharedFrames::~SharedFrames() = default;  // no call runs any more, and each has waited for the GPU

rife_memory* SharedFrames::import(const rife_memory_info& given) {
  auto m = std::make_unique<rife_memory>(vk_, given);
  rife_memory_info& s = m->s;  // NOLINT(misc-const-correctness): on Windows it is filled in
#ifdef _WIN32
  if (s.kind == RIFE_D3D11_TEXTURE || s.kind == RIFE_D3D12_RESOURCE) m->direct3d = std::make_unique<direct3d::Texture>(s);
#endif
  require_format(s);
  require_room(s, frames_.plane[0].size);
#ifdef _WIN32
  if (m->direct3d) {
    require(m->direct3d->is_on(vk_.d.luid), "the texture is on another GPU than the network (rife_gpu_of_adapter)");
    s.written = m->direct3d->writable();
    // NVIDIA's driver lays both planes out for its video units, another way than Vulkan's image has them (seen in pyrowave, MIT). AMD's are the same in both
    if (const direct3d::Handle h = planes_of(s) == 1 || vk_.d.planes_alike ? m->direct3d->open() : direct3d::Handle(); h.handle)
      m->texture = open_direct3d(vk_, h, kFormats[s.format], {s.height, s.width}, s.written);
  } else
#endif
  {
    if (s.format == RIFE_ROWS)
      import_rows(*m);
    else
      m->texture = std::make_unique<Texture>(vk_, kind_of(s), s.handle, s.size, kFormats[s.format], Size{s.height, s.width}, s.written);
    if (s.fence) import_fence(*m);
  }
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

void SharedFrames::import_rows(rife_memory& m) const {
  const VkExternalMemoryBufferCreateInfo shared = {VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_BUFFER_CREATE_INFO, nullptr,
                                                   static_cast<VkExternalMemoryHandleTypeFlags>(kind_of(m.s))};
  const VkBufferCreateInfo ci = {VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, &shared, 0, m.s.size, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT};
  vk_.require_buffer(ci.usage, kind_of(m.s), VK_EXTERNAL_MEMORY_FEATURE_IMPORTABLE_BIT);
  m.rows.size = m.s.size;
  Vulkan::check(vk_.CreateBuffer(vk_.dev, &ci, nullptr, &m.rows.b), "buffer in shared memory");
  VkMemoryRequirements needed;
  vk_.GetBufferMemoryRequirements(vk_.dev, m.rows.b, &needed);
  m.memory = opened(vk_, kind_of(m.s), m.s.handle, m.s.size, needed, nullptr);
  Vulkan::check(vk_.BindBufferMemory(vk_.dev, m.rows.b, m.memory, 0), "buffer in shared memory");
}

void SharedFrames::import_fence(rife_memory& m) const {
  const std::string what = "the driver of " + vk_.d.name + " does not take this fence";
  if (!vk_.d.timelines) throw Failure(RIFE_FAILED, what + ": it has no timeline semaphores");
  const VkSemaphoreTypeCreateInfo counts = {VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO, nullptr, VK_SEMAPHORE_TYPE_TIMELINE, 0};
  const VkSemaphoreCreateInfo ci = {VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO, &counts};
  Vulkan::check(vk_.CreateSemaphore(vk_.dev, &ci, nullptr, &m.fence), "fence");
#ifdef _WIN32
  const auto handle = reinterpret_cast<HANDLE>(m.s.fence);
  constexpr VkExternalSemaphoreHandleTypeFlagBits kKind = VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_OPAQUE_WIN32_BIT;
  const VkImportSemaphoreWin32HandleInfoKHR from = {VK_STRUCTURE_TYPE_IMPORT_SEMAPHORE_WIN32_HANDLE_INFO_KHR, nullptr, m.fence, 0, kKind, handle, nullptr};
  Vulkan::check(function<PFN_vkImportSemaphoreWin32HandleKHR>(vk_, "vkImportSemaphoreWin32HandleKHR")(vk_.dev, &from), what);
#else
  const auto import = function<PFN_vkImportSemaphoreFdKHR>(vk_, "vkImportSemaphoreFdKHR");
  const int file = duplicate(m.s.fence);
  constexpr VkExternalSemaphoreHandleTypeFlagBits kKind = VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_OPAQUE_FD_BIT;
  const VkImportSemaphoreFdInfoKHR from = {VK_STRUCTURE_TYPE_IMPORT_SEMAPHORE_FD_INFO_KHR, nullptr, m.fence, 0, kKind, file};
  const VkResult made = import(vk_.dev, &from);
  if (made != VK_SUCCESS) close(file);
  Vulkan::check(made, what);
#endif
}

// By the processor, not by the GPU: work that the GPU has and that waits for nothing could never be taken back
void SharedFrames::wait(const rife_shared& use) const {
#ifdef _WIN32
  if (use.memory->direct3d) return use.memory->direct3d->wait(use.wait);
#endif
  constexpr uint64_t kLongest = 2'000'000'000;
  if ((use.wait || use.signal) && !use.memory->fence) throw Failure(RIFE_BAD_ARGUMENT, "this shared memory was imported without a fence");
  if (!use.wait) return;
  const VkSemaphoreWaitInfo of = {VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO, nullptr, 0, 1, &use.memory->fence, &use.wait};
  const VkResult r = function<PFN_vkWaitSemaphores>(vk_, "vkWaitSemaphores")(vk_.dev, &of, kLongest);
  if (r == VK_TIMEOUT) throw Failure(RIFE_FAILED, "the fence of a frame or an output has not reached " + std::to_string(use.wait) + " after 2 seconds");
  Vulkan::check(r, "a fence of another program");
}

void SharedFrames::arrive(int job) {
  for (const auto& wait : std::exchange(pending_[job], {})) wait();
}

void SharedFrames::deliver(int job, const rife_shared& use) {
#ifdef _WIN32
  if (const auto& theirs = use.memory->direct3d) {
    if (use.memory->texture && use.memory->s.written) return theirs->signal(use.signal);
    return copied_[job][2]->copies.out(*theirs, use.slice, use.signal);
  }
#else
  (void)job;
#endif
  if (!use.signal) return;
  const VkSemaphoreSignalInfo of = {VK_STRUCTURE_TYPE_SEMAPHORE_SIGNAL_INFO, nullptr, use.memory->fence, use.signal};
  Vulkan::check(function<PFN_vkSignalSemaphore>(vk_, "vkSignalSemaphore")(vk_.dev, &of), "a fence of another program");
}

// The caller's texture where Vulkan has opened it and may use it so, else copies: made now, for a frame
void SharedFrames::textures(int job, int which, const rife_shared& use, const Texture* two[2]) {
  const rife_memory& m = *use.memory;
  const bool output = which == 2;
  two[0] = two[1] = m.texture.get();
#ifdef _WIN32
  if (!m.direct3d) return;
  require(use.slice >= 0 && use.slice < m.direct3d->slices(), "the texture does not have this slice");
  if (m.texture && (!output || m.s.written)) return pending_[job].push_back(m.direct3d->begin());
  std::unique_ptr<Copied>& c = copied_[job][which];
  if (!c || !c->copies.fits(*m.direct3d)) {
    c.reset();
    const Size n = output ? frames_.plane[0].size : frames_.plane[0].given;
    const Format& format = kFormats[m.s.format];
    std::unique_ptr<Copied> made(new Copied{{*m.direct3d, n.w, n.h, output, !vk_.d.planes_alike}, {}});
    const int even = planes_of(m.s) - 1, count = made->copies.count();
    for (int p = 0; p < count; ++p) {
      const Format one = {format.plane[p], {format.plane[p]}, 1};
      made->plane[p] = open_direct3d(vk_, made->copies.open(p), count == 2 ? one : format, {((n.h + even) & ~even) >> p, ((n.w + even) & ~even) >> p}, output);
    }
    c = std::move(made);
  }
  if (!output) c->copies.in(*m.direct3d, use.slice);
  pending_[job].push_back(c->copies.waiting());  // of an output: the picture before may still be on its way out
  two[0] = c->plane[0].get(), two[1] = c->plane[c->copies.count() - 1].get();
#else
  (void)job, (void)output;
#endif
}

// Between the engine and whoever else uses the memory
void SharedFrames::own(VkCommandBuffer c, const Texture* const two[2], const rife_memory& m, bool acquire) const {
  constexpr VkAccessFlags kAccess = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT;
  const VkAccessFlags before = acquire ? 0 : kAccess, after = acquire ? kAccess : 0;
  const uint32_t from = acquire ? VK_QUEUE_FAMILY_EXTERNAL : vk_.family(), to = acquire ? vk_.family() : VK_QUEUE_FAMILY_EXTERNAL;
  VkImageMemoryBarrier images[2];
  for (int p = 0; p < 2; ++p)
    images[p] = {VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
                 nullptr,
                 before,
                 after,
                 VK_IMAGE_LAYOUT_GENERAL,
                 VK_IMAGE_LAYOUT_GENERAL,
                 from,
                 to,
                 two[p] ? two[p]->image : VK_NULL_HANDLE,
                 {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}};
  const VkBufferMemoryBarrier rows = {VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER, nullptr, before, after, from, to, m.rows.b, 0, VK_WHOLE_SIZE};
  const uint32_t count = !two[0] ? 0 : two[0] == two[1] ? 1 : 2;
  vk_.CmdPipelineBarrier(c, acquire ? VK_PIPELINE_STAGE_ALL_COMMANDS_BIT : VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                         acquire ? VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT : VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 0, nullptr, count ? 0 : 1, &rows, count,
                         images);
}

void SharedFrames::run(VkCommandBuffer c, Launch& l, const Kernel& kernel, const std::vector<Bind>& binds, const void* args, size_t bytes, Size n) const {
  const std::vector<char> values(static_cast<const char*>(args), static_cast<const char*>(args) + bytes);
  if (l.pipe)
    vk_.bind(l, binds), l.args = values;
  else
    l = vk_.launch(kernel, "shared memory", binds, values, static_cast<uint32_t>(n.w), static_cast<uint32_t>(n.h));
  vk_.record(c, l);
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
  require(s.offset % 256 == 0 && s.offset <= s.size && static_cast<uint64_t>(s.stride) <= (s.size - s.offset) / n.h,
          "the offset is no multiple of 256 bytes, or the size too small");
}

// The last plane: of the one image, or the second one
Img SharedFrames::plane_of(const Texture* const two[2], int p) { return two[1]->plane(two[0] == two[1] ? p : 0); }

void SharedFrames::read(VkCommandBuffer c, int job, int which, const rife_shared& use, int slot) {
  const rife_memory& m = *use.memory;
  const rife_memory_info& s = m.s;
  const Size n = frames_.plane[0].given;
  require_room(s, n);
  const Size groups = {tiles(n.h, 8), tiles(n.w, 16)};
  const Img* const to = frames_.scaled() ? frames_.whole : frames_.slot[slot].plane;
  const Texture* two[2];
  textures(job, which, use, two);
  own(c, two, m, true);
  if (s.format == RIFE_ROWS) {
    const PackArgs a = {{}, n.h, n.w, 0, static_cast<int>(s.stride / 4), frames_.samples, Samples(frames_.video).blue_first ? 2 : 0, 0};
    run(c, launches_[job][which][0], frames_.sized("unpack", frames_.packed_bytes),
        {Bind::part(m.rows, s.offset, static_cast<uint64_t>(s.stride) * n.h), to[0], to[1], to[2]}, &a, sizeof(a), groups);
  } else {
    const VkSampler sampler = vk_.sampler(Vulkan::NEAREST);
    const TextureArgs a = {{}, {}, n.h, n.w, planes_of(s), kFormats[s.format].scale, frames_.codes, frames_.one};
    run(c, launches_[job][which][1], frames_.sized("texture_in", frames_.plane[0].bytes),
        {{two[0]->plane(0), sampler}, {plane_of(two, planes_of(s) - 1), sampler}, to[0], to[1], to[2]}, &a, sizeof(a), groups);
  }
  own(c, two, m, false);
}

void SharedFrames::write(VkCommandBuffer c, int job, const rife_shared& use) {
  const rife_memory& m = *use.memory;
  const rife_memory_info& s = m.s;
  require(s.written || s.format == RIFE_ROWS || s.kind >= RIFE_D3D11_TEXTURE, "the texture was not imported for outputs (`written`)");
  const Size n = frames_.plane[0].size;
  const Texture* two[2];
  textures(job, 2, use, two);
  own(c, two, m, true);
  if (s.format == RIFE_ROWS) {
    const PackArgs a = frames_.pack_args(static_cast<int>(s.stride / 4));
    run(c, launches_[job][2][0], frames_.sized("pack", frames_.packed_bytes),
        {frames_.output, Bind::part(m.rows, s.offset, static_cast<uint64_t>(s.stride) * n.h)}, &a, sizeof(a),
        {tiles(n.h, 8), tiles(frames_.plane[0].row_words, 16)});
  } else {
    TextureArgs a = {{}, {}, n.h, n.w, planes_of(s), kFormats[s.format].scale, frames_.codes, frames_.one};
    for (int p = 0; p < 3; ++p) a.at[p] = frames_.plane[p].at, a.pitch[p] = frames_.plane[p].row_words;
    run(c, launches_[job][2][1], frames_.sized("texture_out", frames_.plane[0].bytes), {frames_.output, two[0]->plane(0), plane_of(two, planes_of(s) - 1)}, &a,
        sizeof(a), {tiles(n.h, 8), tiles(n.w, 16)});
  }
  own(c, two, m, false);
}
