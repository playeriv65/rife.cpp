#include "android.h"

#include <android/hardware_buffer.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <vulkan/vulkan_android.h>

#include <algorithm>
#include <cstring>
#include <iterator>
#include <string>

#include "../../core/failure.h"
#include "../shaders/args.h"

namespace {
constexpr size_t kKept = 48;  // a decoder has up to 20 buffers, a screen a few
constexpr VkExternalMemoryHandleTypeFlagBits kKind = VK_EXTERNAL_MEMORY_HANDLE_TYPE_ANDROID_HARDWARE_BUFFER_BIT_ANDROID;
template <class F>
F function(const Vulkan& vk, const char* name) {
  return reinterpret_cast<F>(vk.function(name));
}
}  // namespace

// Qualcomm's kernel driver lets a process register one profile for the clock of the GPU: include/uapi/linux/msm_kgsl.h, KGSL_PROP_DCVS_PROFILE. The call goes
// through the file that the Vulkan driver has open
void limit_clock(int megahertz) {
  constexpr uint32_t kProfile = 0x33;
  uint32_t attributes[14];                                                // struct kgsl_dcvs_attrs: the second one is the highest clock in MHz
  std::fill(std::begin(attributes), std::end(attributes), ~uint32_t{0});  // not used
  attributes[1] = static_cast<uint32_t>(megahertz);
  struct {
    uint64_t attributes;
    uint32_t bytes, padding;
  } profile = {reinterpret_cast<uintptr_t>(attributes), sizeof(attributes), 0};
  struct {
    uint32_t type;
    void* value;
    size_t bytes;
  } property = {kProfile, &profile, sizeof(profile)};
  for (int file = 0; file < 1024; ++file) {
    char name[64];
    const ssize_t length = readlink(("/proc/self/fd/" + std::to_string(file)).c_str(), name, sizeof(name));
    if (length <= 0 || std::string(name, length) != "/dev/kgsl-3d0") continue;
    ioctl(file, _IOW(0x09, 0x32, property), &property);  // IOCTL_KGSL_SETPROPERTY; an error leaves the clock as it was
    return;
  }
}

struct SystemBuffers::Imported {
  Imported(const Vulkan& vulkan, AHardwareBuffer* b) : vk(vulkan), buffer(b) { AHardwareBuffer_acquire(b); }
  ~Imported() {
    if (view) vk.DestroyImageView(vk.dev, view, nullptr);
    if (image) vk.DestroyImage(vk.dev, image, nullptr);
    if (memory) vk.FreeMemory(vk.dev, memory, nullptr);
    AHardwareBuffer_release(buffer);
  }
  Imported(const Imported&) = delete;
  Imported& operator=(const Imported&) = delete;
  const Vulkan& vk;
  AHardwareBuffer* buffer;
  Size size{};
  VkImage image = VK_NULL_HANDLE;
  VkImageView view = VK_NULL_HANDLE;
  VkDeviceMemory memory = VK_NULL_HANDLE;
  uint64_t used = 0;
};

SystemBuffers::SystemBuffers(Vulkan& vk, const Frames& frames) : vk_(vk), frames_(frames) {
  if (!vk.system_buffers()) throw Failure(RIFE_FAILED, vk.d.name + " cannot use buffers of the system");
  if (frames.video.rgb || !frames.video.subsample_x || !frames.video.subsample_y) throw Failure(RIFE_BAD_ARGUMENT, "buffers of the system are for 4:2:0 only");
}

SystemBuffers::~SystemBuffers() {
  vk_.DeviceWaitIdle(vk_.dev);
  buffers_.clear();
  if (sampler_) vk_.DestroySampler(vk_.dev, sampler_, nullptr);
  if (conversion_) function<PFN_vkDestroySamplerYcbcrConversion>(vk_, "vkDestroySamplerYcbcrConversion")(vk_.dev, conversion_, nullptr);
}

const SystemBuffers::Imported& SystemBuffers::import(AHardwareBuffer* buffer, bool output) {
  std::unique_ptr<Imported>& known = buffers_[buffer];
  if (known) {
    known->used = ++calls_;
    return *known;
  }
  auto b = std::make_unique<Imported>(vk_, buffer);
  AHardwareBuffer_Desc size;
  AHardwareBuffer_describe(buffer, &size);
  b->size = {static_cast<int>(size.height), static_cast<int>(size.width)};
  VkAndroidHardwareBufferFormatPropertiesANDROID format = {VK_STRUCTURE_TYPE_ANDROID_HARDWARE_BUFFER_FORMAT_PROPERTIES_ANDROID};
  VkAndroidHardwareBufferPropertiesANDROID properties = {VK_STRUCTURE_TYPE_ANDROID_HARDWARE_BUFFER_PROPERTIES_ANDROID, &format};
  Vulkan::check(function<PFN_vkGetAndroidHardwareBufferPropertiesANDROID>(vk_, "vkGetAndroidHardwareBufferPropertiesANDROID")(vk_.dev, buffer, &properties),
                "a buffer of the system");

  // To read: whatever the format is, in the way that the sampler knows. To write: the kernels' format for the output
  const VkFormat wanted = frames_.video.bits > 8 ? VK_FORMAT_A2B10G10R10_UNORM_PACK32 : VK_FORMAT_R8G8B8A8_UNORM;
  if (output && format.format != wanted) throw Failure(RIFE_BAD_ARGUMENT, "the output buffer is not R8G8B8A8, or R10G10B10A2 for more than 8 bits");
  const Size n = frames_.plane[0].size;
  if (output && !(b->size == n) && !(b->size == Size{n.w, n.h})) throw Failure(RIFE_BAD_ARGUMENT, "the output buffer does not have the size of the video");
  const Size given = frames_.plane[0].given;
  if (!output && (b->size.h < given.h || b->size.w < given.w))
    throw Failure(RIFE_BAD_ARGUMENT, "the decoder's buffer is smaller than the frames that are given");
  const VkExternalFormatANDROID external = {VK_STRUCTURE_TYPE_EXTERNAL_FORMAT_ANDROID, nullptr, output ? 0 : format.externalFormat};
  const VkExternalMemoryImageCreateInfo memory = {VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO, &external, kKind};
  const VkImageCreateInfo image = {VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
                                   &memory,
                                   0,
                                   VK_IMAGE_TYPE_2D,
                                   output ? wanted : VK_FORMAT_UNDEFINED,
                                   {size.width, size.height, 1},
                                   1,
                                   1,
                                   VK_SAMPLE_COUNT_1_BIT,
                                   VK_IMAGE_TILING_OPTIMAL,
                                   static_cast<VkImageUsageFlags>(output ? VK_IMAGE_USAGE_STORAGE_BIT : VK_IMAGE_USAGE_SAMPLED_BIT)};
  Vulkan::check(vk_.CreateImage(vk_.dev, &image, nullptr, &b->image), "image of a buffer of the system");
  const VkMemoryDedicatedAllocateInfo alone = {VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO, nullptr, b->image};
  const VkImportAndroidHardwareBufferInfoANDROID from = {VK_STRUCTURE_TYPE_IMPORT_ANDROID_HARDWARE_BUFFER_INFO_ANDROID, &alone, buffer};
  uint32_t type = 0;
  while (!(properties.memoryTypeBits >> type & 1)) ++type;
  const VkMemoryAllocateInfo allocation = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &from, properties.allocationSize, type};
  Vulkan::check(vk_.AllocateMemory(vk_.dev, &allocation, nullptr, &b->memory), "memory of a buffer of the system");
  Vulkan::check(vk_.BindImageMemory(vk_.dev, b->image, b->memory, 0), "memory of a buffer of the system");

  if (!output) {
    if (!conversion_) {
      // Colour where it is stored, between the pixels of the luma: the engine knows itself where it belongs (Network::output)
      const VkSamplerYcbcrConversionCreateInfo ci = {VK_STRUCTURE_TYPE_SAMPLER_YCBCR_CONVERSION_CREATE_INFO,
                                                     &external,
                                                     VK_FORMAT_UNDEFINED,
                                                     VK_SAMPLER_YCBCR_MODEL_CONVERSION_RGB_IDENTITY,
                                                     VK_SAMPLER_YCBCR_RANGE_ITU_FULL,
                                                     {},
                                                     VK_CHROMA_LOCATION_MIDPOINT,
                                                     VK_CHROMA_LOCATION_MIDPOINT,
                                                     VK_FILTER_LINEAR,
                                                     VK_FALSE};
      Vulkan::check(function<PFN_vkCreateSamplerYcbcrConversion>(vk_, "vkCreateSamplerYcbcrConversion")(vk_.dev, &ci, nullptr, &conversion_), "sampler");
      const VkSamplerYcbcrConversionInfo use = {VK_STRUCTURE_TYPE_SAMPLER_YCBCR_CONVERSION_INFO, nullptr, conversion_};
      VkSamplerCreateInfo si = {VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO, &use, 0, VK_FILTER_LINEAR, VK_FILTER_LINEAR};
      si.addressModeU = si.addressModeV = si.addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
      Vulkan::check(vk_.CreateSampler(vk_.dev, &si, nullptr, &sampler_), "sampler");
      layout_ = format.externalFormat, matrix_ = format.suggestedYcbcrModel, full_range_ = format.suggestedYcbcrRange == VK_SAMPLER_YCBCR_RANGE_ITU_FULL;
    }
    if (layout_ != format.externalFormat) throw Failure(RIFE_FAILED, "the layout of the buffers has changed within a video");
  }
  const VkSamplerYcbcrConversionInfo use = {VK_STRUCTURE_TYPE_SAMPLER_YCBCR_CONVERSION_INFO, nullptr, conversion_};
  const VkImageViewCreateInfo view = {VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, output ? nullptr : &use, 0, b->image, VK_IMAGE_VIEW_TYPE_2D, image.format, {},
                                      {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}};
  Vulkan::check(vk_.CreateImageView(vk_.dev, &view, nullptr, &b->view), "image of a buffer of the system");

  while (buffers_.size() > kKept) {
    vk_.DeviceWaitIdle(vk_.dev);  // rare: buffers change when a video begins
    const auto oldest = std::min_element(buffers_.begin(), buffers_.end(), [](const auto& x, const auto& y) {
      return (x.second ? x.second->used : UINT64_MAX) < (y.second ? y.second->used : UINT64_MAX);
    });
    buffers_.erase(oldest);
  }
  b->used = ++calls_;
  buffers_[buffer] = std::move(b);
  return *buffers_[buffer];
}

// Between the GPU and whoever else uses the buffer: the decoder, the display
void SystemBuffers::own(VkCommandBuffer c, const Imported& b, bool acquire, bool output) const {
  constexpr VkAccessFlags kAccess = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT;
  const uint32_t others = VK_QUEUE_FAMILY_FOREIGN_EXT, us = vk_.family();
  const VkImageMemoryBarrier barrier = {VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
                                        nullptr,
                                        acquire ? 0 : kAccess,
                                        acquire ? kAccess : 0,
                                        acquire && output ? VK_IMAGE_LAYOUT_UNDEFINED : VK_IMAGE_LAYOUT_GENERAL,
                                        VK_IMAGE_LAYOUT_GENERAL,
                                        acquire ? others : us,
                                        acquire ? us : others,
                                        b.image,
                                        {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}};
  vk_.CmdPipelineBarrier(c, acquire ? VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT : VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                         acquire ? VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT : VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0, 0, nullptr, 0, nullptr, 1, &barrier);
}

void SystemBuffers::read(VkCommandBuffer c, int job, int which, AHardwareBuffer* from, int slot) {
  const Imported& b = import(from, false);
  const Img* planes = frames_.scaled() ? frames_.whole : frames_.slot[slot].plane;
  const Size n = frames_.plane[0].given;
  Img image;
  image.i = b.image, image.v = b.view;
  const std::vector<Bind> binds = {Bind::fixed(image, sampler_), planes[0], planes[1], planes[2]};
  Launch& l = read_[job][which];
  kernel_arguments::SystemFrameArgs a = {};
  a.inv = {1.f / static_cast<float>(b.size.w), 1.f / static_cast<float>(b.size.h)}, a.h = n.h, a.w = n.w, a.gain = 1 / frames_.gain;
  if (l.pipe) {
    vk_.bind(l, binds);
    std::memcpy(l.args.data(), &a, sizeof(a));
  } else {
    l = vk_.launch(frames_.plane[0].bytes > 1 ? "system_frame_16" : "system_frame", "frame from the system", binds, a, static_cast<uint32_t>(tiles(n.w, 32)),
                   static_cast<uint32_t>(tiles(n.h, 16)));
  }
  own(c, b, true, false);
  vk_.record(c, l);
  own(c, b, false, false);
}

void SystemBuffers::write(VkCommandBuffer c, int job, AHardwareBuffer* to, int chroma_location) {
  const Imported& b = import(to, true);
  const Size n = frames_.plane[0].size;
  Img image;
  image.i = b.image, image.v = b.view;
  const std::vector<Bind> binds = {frames_.output, image};
  const bool turned = b.size.h != n.h;
  Launch& l = write_[job][turned];
  if (l.pipe) {
    vk_.bind(l, binds);
  } else {
    kernel_arguments::SystemOutputArgs a = {};
    for (int i = 0; i < 3; ++i) a.at[i] = frames_.plane[i].at, a.pitch[i] = frames_.plane[i].row_words;
    a.shift = frames_.chroma_shift(chroma_location), a.h = n.h, a.w = n.w;
    const bool wide = matrix_ == VK_SAMPLER_YCBCR_MODEL_CONVERSION_YCBCR_2020, old = matrix_ == VK_SAMPLER_YCBCR_MODEL_CONVERSION_YCBCR_601;
    const int red = wide ? 2627 : old ? 2990 : 2126, blue = wide ? 593 : old ? 1140 : 722;
    l = vk_.launch(Kernel(frames_.video.bits > 8 ? "system_output_16" : "system_output", {red, blue, full_range_, frames_.video.bits, turned}),
                   "output for the system", binds, a, static_cast<uint32_t>(tiles(b.size.w, 16)), static_cast<uint32_t>(tiles(b.size.h, 16)));
  }
  own(c, b, true, true);
  vk_.record(c, l);
  own(c, b, false, true);
}
