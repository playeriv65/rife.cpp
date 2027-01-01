#include "android.h"

#include <android/hardware_buffer.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <vulkan/vulkan_android.h>

#include <algorithm>
#include <cerrno>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <string>

#include "../../core/failure.h"
#include "../shaders/args.h"

namespace fs = std::filesystem;

namespace {
constexpr size_t kKept = 48;  // a decoder has up to 20 buffers, a screen a few
constexpr VkExternalMemoryHandleTypeFlagBits kKind = VK_EXTERNAL_MEMORY_HANDLE_TYPE_ANDROID_HARDWARE_BUFFER_BIT_ANDROID;
template <class F>
F function(const Vulkan& vk, const char* name) {
  return reinterpret_cast<F>(vk.function(name));
}
}  // namespace

// Requests to Qualcomm's kernel driver: include/uapi/linux/msm_kgsl.h, IOCTL_KGSL_SETPROPERTY. They return an errno
static int set_property(int file, uint32_t type, void* value, size_t bytes) {
  struct {
    uint32_t type;
    void* value;
    size_t bytes;
  } property = {type, value, bytes};
  return ioctl(file, _IOW(0x09, 0x32, property), &property) ? errno : 0;
}

// The GPU does not go below a share of its highest clock, in percent, while it works for this context. Lasts as long as the context
static int ask_at_least(const DriverContext& context, const uint32_t* percent) {
  struct {
    uint32_t type, context;
    const void* data;
    size_t bytes;
  } constraint = {1, context.id, percent, sizeof(*percent)};                 // KGSL_CONSTRAINT_PWRLEVEL
  return set_property(context.file, 0x12, &constraint, sizeof(constraint));  // KGSL_PROP_PWR_CONSTRAINT
}

// The GPU does not go above this clock while it works for this process alone. The driver takes that once, and only while the GPU is awake: else it says 0 and
// forgets it
static int ask_at_most(int file, int megahertz) {
  uint32_t attributes[14];                                                // struct kgsl_dcvs_attrs: the second one is the highest clock in MHz
  std::fill(std::begin(attributes), std::end(attributes), ~uint32_t{0});  // not used
  attributes[1] = static_cast<uint32_t>(megahertz);
  struct {
    uint64_t attributes;
    uint32_t bytes, padding;
  } profile = {reinterpret_cast<uintptr_t>(attributes), sizeof(attributes), 0};
  return set_property(file, 0x33, &profile, sizeof(profile));  // KGSL_PROP_DCVS_PROFILE
}

std::set<DriverContext> driver_contexts() {
  constexpr uint32_t kMost = 1024;  // bound the probe: each id is checked with the driver
  std::set<DriverContext> all;
  std::error_code none;
  for (const auto& entry : fs::directory_iterator("/proc/self/fd", none)) {
    if (fs::read_symlink(entry.path(), none) != "/dev/kgsl-3d0") continue;
    const int file = std::stoi(entry.path().filename().string());
    // A request without data changes nothing. The driver looks for the context first (EINVAL), then for the data (EFAULT)
    for (uint32_t id = 1; id < kMost; ++id)
      if (ask_at_least({file, id}, nullptr) == EFAULT) all.insert({file, id});
  }
  return all;
}

void Vulkan::ask_for_clock(int megahertz) {
  if (contexts_.empty()) return;
  uint64_t highest = 0;
  for (const char* path : {"/sys/class/kgsl/kgsl-3d0/gpu_available_frequencies", "/sys/class/kgsl/kgsl-3d0/devfreq/available_frequencies"}) {
    std::ifstream frequencies(path);
    for (uint64_t hz; frequencies >> hz;) highest = std::max(highest, hz);
    if (highest) break;
  }
  // SELinux can hide both tables. Keep the tested playback curve on this GPU (700 MHz requests a 58% floor, docs/android.md).
  if (!highest && d.name == "Adreno (TM) 840") highest = 1200000000;
  const uint32_t percent = highest ? static_cast<uint32_t>(std::clamp<uint64_t>(100000000ull * megahertz / highest, 2, 100)) : 0;
  const auto ask_all = [&] { return std::all_of(contexts_.begin(), contexts_.end(), [&](const DriverContext& c) { return !ask_at_least(c, &percent); }); };
  // Older GPUs know the lowest and the highest clock only: there the driver goes on as it wants
  if (percent && !ask_all()) return;

  // The Vulkan driver asks for the highest clock with every submission that computes, until the queue has drawn once: a pass with an attachment that it clears.
  // Then it takes its last request back, so ours comes after it. A limit alone is not enough: the GPU drops it as soon as another program uses it, and until it
  // has slept, which it does not while a film plays (docs/android.md)
  constexpr uint32_t kSize = 16;
  constexpr VkFormat kFormat = VK_FORMAT_R8G8B8A8_UNORM;
  const VkImage image = make_image(kSize, kSize, kFormat, false, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT);
  VkMemoryRequirements needed;
  GetImageMemoryRequirements(dev, image, &needed);
  const Place place = on_gpu(needed);
  check(BindImageMemory(dev, image, place.memory, place.at), "image");
  const VkImageView attachment = view(image, kFormat);

  const VkAttachmentDescription cleared = {0,
                                           kFormat,
                                           VK_SAMPLE_COUNT_1_BIT,
                                           VK_ATTACHMENT_LOAD_OP_CLEAR,
                                           VK_ATTACHMENT_STORE_OP_STORE,
                                           VK_ATTACHMENT_LOAD_OP_DONT_CARE,
                                           VK_ATTACHMENT_STORE_OP_DONT_CARE,
                                           VK_IMAGE_LAYOUT_UNDEFINED,
                                           VK_IMAGE_LAYOUT_GENERAL};
  const VkAttachmentReference first = {0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
  const VkSubpassDescription subpass = {0, VK_PIPELINE_BIND_POINT_GRAPHICS, 0, nullptr, 1, &first, nullptr, nullptr, 0, nullptr};
  const VkRenderPassCreateInfo pi = {VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO, nullptr, 0, 1, &cleared, 1, &subpass, 0, nullptr};
  VkRenderPass pass = VK_NULL_HANDLE;
  check(::function<PFN_vkCreateRenderPass>(*this, "vkCreateRenderPass")(dev, &pi, nullptr, &pass), "render pass");
  const VkFramebufferCreateInfo fi = {VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO, nullptr, 0, pass, 1, &attachment, kSize, kSize, 1};
  VkFramebuffer frame = VK_NULL_HANDLE;
  const VkResult made = ::function<PFN_vkCreateFramebuffer>(*this, "vkCreateFramebuffer")(dev, &fi, nullptr, &frame);
  if (made == VK_SUCCESS) {
    run([&](VkCommandBuffer c) {
      const VkClearValue black = {};
      const VkRenderPassBeginInfo bi = {VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO, nullptr, pass, frame, {{0, 0}, {kSize, kSize}}, 1, &black};
      ::function<PFN_vkCmdBeginRenderPass>(*this, "vkCmdBeginRenderPass")(c, &bi, VK_SUBPASS_CONTENTS_INLINE);
      ::function<PFN_vkCmdEndRenderPass>(*this, "vkCmdEndRenderPass")(c);
    });
    ::function<PFN_vkDestroyFramebuffer>(*this, "vkDestroyFramebuffer")(dev, frame, nullptr);
  }
  ::function<PFN_vkDestroyRenderPass>(*this, "vkDestroyRenderPass")(dev, pass, nullptr);
  check(made, "framebuffer");
  if (percent) ask_all();
  ask_at_most(contexts_.begin()->file, megahertz);  // the GPU has just worked and is awake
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
  const Layout* layout = nullptr;  // of 4:2:0 to read
  uint64_t used = 0;
};

SystemBuffers::SystemBuffers(Vulkan& vk, const Frames& frames) : vk_(vk), frames_(frames) {
  if (!vk.system_buffers()) throw Failure(RIFE_FAILED, vk.d.name + " cannot use buffers of the system");
  const bool colours = frames.video.order == RIFE_RGBA && frames.video.bits <= 16,
             planes = !frames.video.rgb && frames.video.subsample_x && frames.video.subsample_y;
  if (!colours && !planes) throw Failure(RIFE_BAD_ARGUMENT, "buffers of the system are for 4:2:0 and for RGBA of up to 16 bits only");
}

SystemBuffers::~SystemBuffers() {
  vk_.idle();
  for (auto& job : held_)
    for (auto& buffer : job) buffer.reset();
  buffers_.clear();
  for (const auto& [format, l] : layouts_) {
    if (l.sampler) vk_.DestroySampler(vk_.dev, l.sampler, nullptr);
    if (l.conversion) function<PFN_vkDestroySamplerYcbcrConversion>(vk_, "vkDestroySamplerYcbcrConversion")(vk_.dev, l.conversion, nullptr);
  }
}

const SystemBuffers::Layout& SystemBuffers::layout(const VkAndroidHardwareBufferFormatPropertiesANDROID& format) {
  Layout& l = layouts_.try_emplace(format.externalFormat, Layout{static_cast<int>(layouts_.size()), VK_NULL_HANDLE, VK_NULL_HANDLE}).first->second;
  if (l.sampler) return l;
  const VkExternalFormatANDROID external = {VK_STRUCTURE_TYPE_EXTERNAL_FORMAT_ANDROID, nullptr, format.externalFormat};
  constexpr VkFormatFeatureFlags kLinear =
      VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT | VK_FORMAT_FEATURE_SAMPLED_IMAGE_YCBCR_CONVERSION_LINEAR_FILTER_BIT;
  const bool midpoint = format.formatFeatures & VK_FORMAT_FEATURE_MIDPOINT_CHROMA_SAMPLES_BIT;
  // The kernel reads at the centres of stored samples. Without one of these the nearest sample is the same one, wherever the driver puts colour
  const VkFilter filter = midpoint && (format.formatFeatures & kLinear) == kLinear ? VK_FILTER_LINEAR : VK_FILTER_NEAREST;
  const VkChromaLocation place = midpoint ? VK_CHROMA_LOCATION_MIDPOINT : VK_CHROMA_LOCATION_COSITED_EVEN;
  if (!l.conversion) {
    // Colour where it is stored, between the pixels of the luma: the engine knows itself where it belongs (Network::output)
    const VkSamplerYcbcrConversionCreateInfo ci = {VK_STRUCTURE_TYPE_SAMPLER_YCBCR_CONVERSION_CREATE_INFO,
                                                   &external,
                                                   VK_FORMAT_UNDEFINED,
                                                   VK_SAMPLER_YCBCR_MODEL_CONVERSION_RGB_IDENTITY,
                                                   VK_SAMPLER_YCBCR_RANGE_ITU_FULL,
                                                   {},
                                                   place,
                                                   place,
                                                   filter,
                                                   VK_FALSE};
    Vulkan::check(function<PFN_vkCreateSamplerYcbcrConversion>(vk_, "vkCreateSamplerYcbcrConversion")(vk_.dev, &ci, nullptr, &l.conversion), "sampler");
  }
  const VkSamplerYcbcrConversionInfo use = {VK_STRUCTURE_TYPE_SAMPLER_YCBCR_CONVERSION_INFO, nullptr, l.conversion};
  VkSamplerCreateInfo si = {VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO, &use, 0, filter, filter};
  si.addressModeU = si.addressModeV = si.addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
  Vulkan::check(vk_.CreateSampler(vk_.dev, &si, nullptr, &l.sampler), "sampler");
  return l;
}

// What the driver knows of a buffer: its format, and by its data space the matrix and the range
static VkAndroidHardwareBufferPropertiesANDROID properties_of(const Vulkan& vk, AHardwareBuffer* buffer,
                                                              VkAndroidHardwareBufferFormatPropertiesANDROID& format) {
  format = {VK_STRUCTURE_TYPE_ANDROID_HARDWARE_BUFFER_FORMAT_PROPERTIES_ANDROID};
  VkAndroidHardwareBufferPropertiesANDROID properties = {VK_STRUCTURE_TYPE_ANDROID_HARDWARE_BUFFER_PROPERTIES_ANDROID, &format};
  Vulkan::check(function<PFN_vkGetAndroidHardwareBufferPropertiesANDROID>(vk, "vkGetAndroidHardwareBufferPropertiesANDROID")(vk.dev, buffer, &properties),
                "a buffer of the system");
  return properties;
}

const SystemBuffers::Imported& SystemBuffers::import(AHardwareBuffer* buffer, int job, int which) {
  const bool output = which == 2;
  AHardwareBuffer_Desc size;
  AHardwareBuffer_describe(buffer, &size);
  const uint64_t usage = frames_.samples
                             ? AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE | AHARDWAREBUFFER_USAGE_GPU_FRAMEBUFFER | AHARDWAREBUFFER_USAGE_GPU_DATA_BUFFER
                         : output ? AHARDWAREBUFFER_USAGE_GPU_DATA_BUFFER
                                  : AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE;
  if (size.layers != 1 || !(size.usage & usage) || (size.usage & AHARDWAREBUFFER_USAGE_PROTECTED_CONTENT))
    throw Failure(RIFE_BAD_ARGUMENT, "the buffer needs one unprotected layer and GPU usage for this operation");
  const Size actual = {static_cast<int>(size.height), static_cast<int>(size.width)};

  // To read: whatever the format is, in the way that the sampler knows. To write: the kernels' format for the output. With RGBA both are bytes that are copied
  const bool copied = frames_.samples, known_format = output || copied;
  const int texels = copied ? frames_.packed_bytes : 1;
  const bool ten = frames_.video.bits > 8 && !copied;
  if (known_format && size.format != (ten ? AHARDWAREBUFFER_FORMAT_R10G10B10A2_UNORM : AHARDWAREBUFFER_FORMAT_R8G8B8A8_UNORM))
    throw Failure(RIFE_BAD_ARGUMENT, "the buffer is not R8G8B8A8, or R10G10B10A2 for more than 8 bits");
  const Size n = {frames_.plane[0].size.h, frames_.plane[0].size.w * texels};
  if (output && !(actual == n) && (copied || !(actual == Size{n.w, n.h})))
    throw Failure(RIFE_BAD_ARGUMENT, "the output buffer does not have the size of the video");
  const Size given = frames_.plane[0].given;
  if (!output && (actual.h < given.h || actual.w < given.w * texels)) throw Failure(RIFE_BAD_ARGUMENT, "the buffer is smaller than the frames that are given");

  if (const auto known = buffers_.find(buffer); known != buffers_.end()) {
    const auto& b = known->second;
    if (!copied && (b->layout != nullptr) == output) throw Failure(RIFE_BAD_ARGUMENT, "a buffer of the system cannot change between input and output");
    b->used = ++calls_;
    held_[job][which] = b;
    return *b;
  }
  VkAndroidHardwareBufferFormatPropertiesANDROID format;
  const VkAndroidHardwareBufferPropertiesANDROID properties = properties_of(vk_, buffer, format);
  constexpr VkFormatFeatureFlags kPlaces = VK_FORMAT_FEATURE_MIDPOINT_CHROMA_SAMPLES_BIT | VK_FORMAT_FEATURE_COSITED_CHROMA_SAMPLES_BIT;
  if (!known_format && !(format.formatFeatures & kPlaces)) throw Failure(RIFE_BAD_ARGUMENT, "the driver cannot sample this kind of buffer");
  auto b = std::make_shared<Imported>(vk_, buffer);
  b->size = actual;
  const VkExternalFormatANDROID external = {VK_STRUCTURE_TYPE_EXTERNAL_FORMAT_ANDROID, nullptr, known_format ? 0 : format.externalFormat};
  const VkExternalMemoryImageCreateInfo memory = {VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO, &external, kKind};
  const VkImageCreateInfo image = {VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
                                   &memory,
                                   0,
                                   VK_IMAGE_TYPE_2D,
                                   known_format ? format.format : VK_FORMAT_UNDEFINED,
                                   {size.width, size.height, 1},
                                   1,
                                   1,
                                   VK_SAMPLE_COUNT_1_BIT,
                                   VK_IMAGE_TILING_OPTIMAL,
                                   static_cast<VkImageUsageFlags>(copied   ? VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT
                                                                  : output ? VK_IMAGE_USAGE_STORAGE_BIT
                                                                           : VK_IMAGE_USAGE_SAMPLED_BIT)};
  Vulkan::check(vk_.CreateImage(vk_.dev, &image, nullptr, &b->image), "image of a buffer of the system");
  const VkMemoryDedicatedAllocateInfo alone = {VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO, nullptr, b->image};
  const VkImportAndroidHardwareBufferInfoANDROID from = {VK_STRUCTURE_TYPE_IMPORT_ANDROID_HARDWARE_BUFFER_INFO_ANDROID, &alone, buffer};
  const auto type = static_cast<uint32_t>(vk_.memory_type(properties.memoryTypeBits, 0));
  const VkMemoryAllocateInfo allocation = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &from, properties.allocationSize, type};
  Vulkan::check(vk_.AllocateMemory(vk_.dev, &allocation, nullptr, &b->memory), "memory of a buffer of the system");
  Vulkan::check(vk_.BindImageMemory(vk_.dev, b->image, b->memory, 0), "memory of a buffer of the system");

  if (!known_format) b->layout = &layout(format);
  const VkSamplerYcbcrConversionInfo use = {VK_STRUCTURE_TYPE_SAMPLER_YCBCR_CONVERSION_INFO, nullptr, b->layout ? b->layout->conversion : VK_NULL_HANDLE};
  const VkImageViewCreateInfo view = {
      VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, known_format ? nullptr : &use, 0, b->image, VK_IMAGE_VIEW_TYPE_2D, image.format, {},
      {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}};
  if (!copied) Vulkan::check(vk_.CreateImageView(vk_.dev, &view, nullptr, &b->view), "image of a buffer of the system");

  if (buffers_.size() == kKept) {
    const auto age = [](const auto& entry) { return entry.second.use_count() == 1 ? entry.second->used : UINT64_MAX; };
    const auto oldest = std::min_element(buffers_.begin(), buffers_.end(), [&](const auto& x, const auto& y) { return age(x) < age(y); });
    buffers_.erase(oldest);
  }
  b->used = ++calls_;
  held_[job][which] = b;
  buffers_[buffer] = b;
  return *b;
}

// Between the GPU and whoever else uses the buffer: the decoder, the display
void SystemBuffers::own(VkCommandBuffer c, const Imported& b, bool acquire, bool output) const {
  const VkAccessFlags access =
      frames_.samples ? VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT : VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT;
  const VkPipelineStageFlags stage = frames_.samples ? VK_PIPELINE_STAGE_TRANSFER_BIT : VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT;
  const uint32_t others = VK_QUEUE_FAMILY_FOREIGN_EXT, us = vk_.family();
  const VkImageMemoryBarrier barrier = {VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
                                        nullptr,
                                        acquire ? 0 : access,
                                        acquire ? access : 0,
                                        acquire && output ? VK_IMAGE_LAYOUT_UNDEFINED : VK_IMAGE_LAYOUT_GENERAL,
                                        VK_IMAGE_LAYOUT_GENERAL,
                                        acquire ? others : us,
                                        acquire ? us : others,
                                        b.image,
                                        {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}};
  vk_.CmdPipelineBarrier(c, acquire ? VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT : stage, acquire ? stage : VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0, 0, nullptr, 0,
                         nullptr, 1, &barrier);
}

void SystemBuffers::read(VkCommandBuffer c, int job, int which, AHardwareBuffer* from, int slot, bool full_range) {
  const Imported& b = import(from, job, which);
  VkAndroidHardwareBufferFormatPropertiesANDROID format;
  properties_of(vk_, from, format);
  colours_[slot] = {format.suggestedYcbcrModel, full_range || format.suggestedYcbcrRange == VK_SAMPLER_YCBCR_RANGE_ITU_FULL};
  const Img* planes = frames_.scaled() ? frames_.whole : frames_.slot[slot].plane;
  const Size n = frames_.plane[0].given;
  Img image;
  image.i = b.image, image.v = b.view;
  const std::vector<Bind> binds = {Bind::fixed(image, b.layout->sampler), planes[0], planes[1], planes[2]};
  Launch& l = read_[{job, which, b.layout->number}];
  kernel_arguments::SystemFrameArgs a = {};
  a.inv = {1.f / static_cast<float>(b.size.w), 1.f / static_cast<float>(b.size.h)}, a.h = n.h, a.w = n.w, a.gain = 1 / frames_.gain;
  if (l.pipe) {
    vk_.bind(l, binds);
    std::memcpy(l.args.data(), &a, sizeof(a));
  } else {
    // The sampler is a part of the compiled kernel, so every layout has a kernel of its own. The constant only tells them apart: the code has none
    l = vk_.launch(Kernel(frames_.plane[0].bytes > 1 ? "system_frame_16" : "system_frame", {b.layout->number}), "frame from the system", binds, a,
                   static_cast<uint32_t>(tiles(n.w, 32)), static_cast<uint32_t>(tiles(n.h, 16)));
  }
  own(c, b, true, false);
  vk_.record(c, l);
  own(c, b, false, false);
}

void SystemBuffers::write(VkCommandBuffer c, int job, AHardwareBuffer* to, int slot, int chroma_location) {
  const Imported& b = import(to, job, 2);
  const Size n = frames_.plane[0].size;
  Img image;
  image.i = b.image, image.v = b.view;
  const std::vector<Bind> binds = {frames_.output, image};
  const bool turned = b.size.h != n.h;
  const auto& [matrix, full_range] = colours_[slot];
  Launch& l = write_[{job, turned, matrix, full_range}];
  if (l.pipe) {
    vk_.bind(l, binds);
  } else {
    kernel_arguments::SystemOutputArgs a = {};
    for (int i = 0; i < 3; ++i) a.at[i] = frames_.plane[i].at, a.pitch[i] = frames_.plane[i].row_words;
    a.shift = frames_.chroma_shift(chroma_location), a.h = n.h, a.w = n.w;
    const bool wide = matrix == VK_SAMPLER_YCBCR_MODEL_CONVERSION_YCBCR_2020, old = matrix == VK_SAMPLER_YCBCR_MODEL_CONVERSION_YCBCR_601;
    const int red = wide ? 2627 : old ? 2990 : 2126, blue = wide ? 593 : old ? 1140 : 722;
    l = vk_.launch(Kernel(frames_.video.bits > 8 ? "system_output_16" : "system_output", {red, blue, full_range, frames_.video.bits, turned}),
                   "output for the system", binds, a, static_cast<uint32_t>(tiles(b.size.w, 16)), static_cast<uint32_t>(tiles(b.size.h, 16)));
  }
  own(c, b, true, true);
  vk_.record(c, l);
  own(c, b, false, true);
}

VkBufferImageCopy SystemBuffers::samples(Size n, int pitch) const {
  return {0,  static_cast<uint32_t>(pitch),
          0,  {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1},
          {}, {static_cast<uint32_t>(n.w * frames_.packed_bytes), static_cast<uint32_t>(n.h), 1}};
}

void SystemBuffers::read_samples(VkCommandBuffer c, int job, int which, AHardwareBuffer* from) {
  const Imported& b = import(from, job, which);
  const VkBufferImageCopy all = samples(frames_.plane[0].given, frames_.packed_pitch(frames_.packed_bytes));
  own(c, b, true, false);
  vk_.CmdCopyImageToBuffer(c, b.image, VK_IMAGE_LAYOUT_GENERAL, frames_.packed.b, 1, &all);
  own(c, b, false, false);
}

void SystemBuffers::write_samples(VkCommandBuffer c, int job, AHardwareBuffer* to) {
  const Imported& b = import(to, job, 2);
  const VkBufferImageCopy all = samples(frames_.plane[0].size, frames_.packed_output_pitch(frames_.packed_bytes));
  own(c, b, true, true);
  vk_.CmdCopyBufferToImage(c, frames_.packed_output.b, b.image, VK_IMAGE_LAYOUT_GENERAL, 1, &all);
  own(c, b, false, true);
}
