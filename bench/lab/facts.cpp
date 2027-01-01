// What a phone's driver says about its GPU, as lines of JSON: more than `rife device.describe`, for a GPU that is far away. And cases that end badly on
// purpose, to try the program that watches (Lab.java): facts crash | hang | fail
#include <sys/system_properties.h>
#include <unistd.h>
#include <vulkan/vulkan.h>

#include <csignal>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

namespace {

void property(const char* name) {
  char value[PROP_VALUE_MAX] = "";
  __system_property_get(name, value);
  std::printf("{\"property\": \"%s\", \"value\": \"%s\"}\n", name, value);
}

std::string version(uint32_t v) {
  return std::to_string(VK_API_VERSION_MAJOR(v)) + "." + std::to_string(VK_API_VERSION_MINOR(v)) + "." + std::to_string(VK_API_VERSION_PATCH(v));
}

template <class T>
void chain(VkPhysicalDeviceProperties2& all, T& part) {
  part.pNext = all.pNext, all.pNext = &part;
}

void describe(VkInstance instance, VkPhysicalDevice p) {
  uint32_t n = 0;
  vkEnumerateDeviceExtensionProperties(p, nullptr, &n, nullptr);
  std::vector<VkExtensionProperties> extensions(n);
  vkEnumerateDeviceExtensionProperties(p, nullptr, &n, extensions.data());
  const auto has = [&](const char* name) {
    for (const auto& e : extensions)
      if (!std::strcmp(e.extensionName, name)) return true;
    return false;
  };

  VkPhysicalDeviceProperties2 all = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2};
  VkPhysicalDeviceSubgroupProperties waves = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SUBGROUP_PROPERTIES};
  VkPhysicalDeviceSubgroupSizeControlProperties sizes = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SUBGROUP_SIZE_CONTROL_PROPERTIES};
  VkPhysicalDeviceDriverProperties driver = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DRIVER_PROPERTIES};
  VkPhysicalDeviceFloatControlsProperties floats = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FLOAT_CONTROLS_PROPERTIES};
  VkPhysicalDeviceShaderCorePropertiesARM arm = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_CORE_PROPERTIES_ARM};
  VkPhysicalDeviceShaderCoreBuiltinsPropertiesARM cores = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_CORE_BUILTINS_PROPERTIES_ARM};
  VkPhysicalDeviceShaderCorePropertiesAMD amd = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_CORE_PROPERTIES_AMD};
  vkGetPhysicalDeviceProperties2(p, &all);
  const uint32_t api = all.properties.apiVersion;
  chain(all, waves);
  if (api >= VK_API_VERSION_1_3 || has("VK_EXT_subgroup_size_control")) chain(all, sizes);
  if (api >= VK_API_VERSION_1_2 || has("VK_KHR_driver_properties")) chain(all, driver);
  if (api >= VK_API_VERSION_1_2 || has("VK_KHR_shader_float_controls")) chain(all, floats);
  if (has("VK_ARM_shader_core_properties")) chain(all, arm);
  if (has("VK_ARM_shader_core_builtins")) chain(all, cores);
  if (has("VK_AMD_shader_core_properties")) chain(all, amd);
  vkGetPhysicalDeviceProperties2(p, &all);
  const VkPhysicalDeviceProperties& d = all.properties;
  const VkPhysicalDeviceLimits& l = d.limits;
  std::printf("{\"gpu\": \"%s\", \"vendor\": \"0x%x\", \"device\": \"0x%x\", \"vulkan\": \"%s\", \"driver_version\": \"0x%x\", \"driver\": \"%s %s\"}\n",
              d.deviceName, d.vendorID, d.deviceID, version(api).c_str(), d.driverVersion, driver.driverName, driver.driverInfo);
  std::printf("{\"waves\": %u, \"least\": %u, \"most\": %u, \"operations\": \"0x%x\", \"stages\": \"0x%x\"}\n", waves.subgroupSize, sizes.minSubgroupSize,
              sizes.maxSubgroupSize, waves.supportedOperations, waves.supportedStages);
  std::printf("{\"arm_cores\": %u, \"warps_per_core\": %u, \"fma_per_clock\": %u, \"texels_per_clock\": %u, \"pixels_per_clock\": %u}\n", cores.shaderCoreCount,
              cores.shaderWarpsPerCore, arm.fmaRate, arm.texelRate, arm.pixelRate);
  std::printf("{\"amd_engines\": %u, \"arrays\": %u, \"units\": %u, \"simd\": %u}\n", amd.shaderEngineCount, amd.shaderArraysPerEngineCount,
              amd.computeUnitsPerShaderArray, amd.simdPerComputeUnit);
  std::printf(
      "{\"uniform_bytes\": %u, \"storage_bytes\": %u, \"push_bytes\": %u, \"group_memory\": %u, \"invocations\": %u, \"group\": [%u, %u, %u], \"tick_ns\": %g, "
      "\"stamps\": %u, \"uniform_align\": %llu, \"storage_align\": %llu, \"storage_images\": %u, \"storage_buffers\": %u, \"round16\": %u, \"denorm16\": %u}\n",
      l.maxUniformBufferRange, l.maxStorageBufferRange, l.maxPushConstantsSize, l.maxComputeSharedMemorySize, l.maxComputeWorkGroupInvocations,
      l.maxComputeWorkGroupSize[0], l.maxComputeWorkGroupSize[1], l.maxComputeWorkGroupSize[2], l.timestampPeriod, l.timestampComputeAndGraphics,
      static_cast<unsigned long long>(l.minUniformBufferOffsetAlignment), static_cast<unsigned long long>(l.minStorageBufferOffsetAlignment),
      l.maxPerStageDescriptorStorageImages, l.maxPerStageDescriptorStorageBuffers, floats.shaderRoundingModeRTEFloat16, floats.shaderDenormPreserveFloat16);

  std::printf("{\"image_2d\": %u, \"group_count\": [%u, %u, %u], \"buffer_image_granularity\": %llu, \"max_waves\": %u, \"required_wave_stages\": \"0x%x\"}\n",
              l.maxImageDimension2D, l.maxComputeWorkGroupCount[0], l.maxComputeWorkGroupCount[1], l.maxComputeWorkGroupCount[2],
              static_cast<unsigned long long>(l.bufferImageGranularity), sizes.maxComputeWorkgroupSubgroups, sizes.requiredSubgroupSizeStages);
  std::printf(
      "{\"stage_resources\": %u, \"samplers\": %u, \"sampled_images\": %u, \"uniform_buffers\": %u, "
      "\"set_samplers\": %u, \"set_sampled_images\": %u, \"set_uniform_buffers\": %u, \"set_storage_images\": %u, \"set_storage_buffers\": %u}\n",
      l.maxPerStageResources, l.maxPerStageDescriptorSamplers, l.maxPerStageDescriptorSampledImages, l.maxPerStageDescriptorUniformBuffers,
      l.maxDescriptorSetSamplers, l.maxDescriptorSetSampledImages, l.maxDescriptorSetUniformBuffers, l.maxDescriptorSetStorageImages,
      l.maxDescriptorSetStorageBuffers);

  VkPhysicalDeviceMemoryProperties memory;
  vkGetPhysicalDeviceMemoryProperties(p, &memory);
  for (uint32_t i = 0; i < memory.memoryTypeCount; ++i)
    std::printf("{\"memory_type\": %u, \"flags\": \"0x%x\", \"heap\": %u, \"heap_mb\": %.0f}\n", i, memory.memoryTypes[i].propertyFlags,
                memory.memoryTypes[i].heapIndex, static_cast<double>(memory.memoryHeaps[memory.memoryTypes[i].heapIndex].size) / 1e6);
  for (uint32_t i = 0; i < memory.memoryHeapCount; ++i)
    std::printf("{\"memory_heap\": %u, \"bytes\": %llu, \"flags\": \"0x%x\"}\n", i, static_cast<unsigned long long>(memory.memoryHeaps[i].size),
                memory.memoryHeaps[i].flags);
  const struct {
    const char* name;
    const char* extension;
    VkExternalMemoryHandleTypeFlagBits type;
  } handles[] = {{"dma_buf", "VK_EXT_external_memory_dma_buf", VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT},
                 {"opaque_fd", "VK_KHR_external_memory_fd", VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT},
                 {"AHardwareBuffer", "VK_ANDROID_external_memory_android_hardware_buffer", VK_EXTERNAL_MEMORY_HANDLE_TYPE_ANDROID_HARDWARE_BUFFER_BIT_ANDROID}};
  for (const auto& [name, extension, type] : handles) {
    if (!has(extension)) {
      std::printf("{\"external_buffer\": \"%s\", \"missing\": \"%s\"}\n", name, extension);
      continue;
    }
    constexpr VkBufferUsageFlags kUsage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT;
    const VkPhysicalDeviceExternalBufferInfo info = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_BUFFER_INFO, nullptr, 0, kUsage, type};
    VkExternalBufferProperties out = {VK_STRUCTURE_TYPE_EXTERNAL_BUFFER_PROPERTIES, nullptr, {}};
    vkGetPhysicalDeviceExternalBufferProperties(p, &info, &out);
    const auto& e = out.externalMemoryProperties;
    std::printf(
        "{\"external_buffer\": \"%s\", \"handle\": \"0x%x\", \"usage\": \"0x%x\", \"features\": \"0x%x\", \"export_from_imported\": \"0x%x\", \"compatible\": "
        "\"0x%x\"}\n",
        name, type, kUsage, e.externalMemoryFeatures, e.exportFromImportedHandleTypes, e.compatibleHandleTypes);
  }
  vkGetPhysicalDeviceQueueFamilyProperties(p, &n, nullptr);
  std::vector<VkQueueFamilyProperties> families(n);
  vkGetPhysicalDeviceQueueFamilyProperties(p, &n, families.data());
  for (const auto& f : families)
    std::printf("{\"queues\": %u, \"flags\": \"0x%x\", \"timestamp_bits\": %u}\n", f.queueCount, f.queueFlags, f.timestampValidBits);

  const auto steps = reinterpret_cast<PFN_vkGetPhysicalDeviceCooperativeMatrixPropertiesKHR>(
      vkGetInstanceProcAddr(instance, "vkGetPhysicalDeviceCooperativeMatrixPropertiesKHR"));
  if (steps && has("VK_KHR_cooperative_matrix")) {
    steps(p, &n, nullptr);
    std::vector<VkCooperativeMatrixPropertiesKHR> list(n, {VK_STRUCTURE_TYPE_COOPERATIVE_MATRIX_PROPERTIES_KHR});
    steps(p, &n, list.data());
    for (const auto& s : list)  // types: 0 fp16, 1 fp32, 3 int8, 5 int32
      std::printf("{\"matrix\": [%u, %u, %u], \"types\": [%d, %d, %d, %d], \"scope\": %d, \"saturating\": %u}\n", s.MSize, s.NSize, s.KSize, s.AType, s.BType,
                  s.CType, s.ResultType, s.scope, s.saturatingAccumulation);
  }
  // Images as the engine makes them (Vulkan::image, Vulkan::images)
  const struct {
    const char* name;
    VkFormat format;
  } formats[] = {{"r8", VK_FORMAT_R8_UNORM},
                 {"r16", VK_FORMAT_R16_UNORM},
                 {"rgba8", VK_FORMAT_R8G8B8A8_UNORM},
                 {"r16f", VK_FORMAT_R16_SFLOAT},
                 {"rg16f", VK_FORMAT_R16G16_SFLOAT},
                 {"rgba16f", VK_FORMAT_R16G16B16A16_SFLOAT},
                 {"rgba32ui", VK_FORMAT_R32G32B32A32_UINT}};
  for (const auto& [name, format] : formats)
    for (const VkImageTiling tiling : {VK_IMAGE_TILING_OPTIMAL, VK_IMAGE_TILING_LINEAR}) {
      constexpr VkImageUsageFlags kUsage =
          VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_STORAGE_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT;
      VkImageFormatProperties image = {};
      const VkResult r = vkGetPhysicalDeviceImageFormatProperties(p, format, VK_IMAGE_TYPE_2D, tiling, kUsage, 0, &image);
      VkFormatProperties features;
      vkGetPhysicalDeviceFormatProperties(p, format, &features);
      std::printf("{\"format\": \"%s\", \"linear\": %d, \"possible\": %d, \"most\": [%u, %u], \"features\": \"0x%x\"}\n", name,
                  tiling == VK_IMAGE_TILING_LINEAR, r == VK_SUCCESS, image.maxExtent.width, image.maxExtent.height,
                  tiling == VK_IMAGE_TILING_LINEAR ? features.linearTilingFeatures : features.optimalTilingFeatures);
    }
  std::string names;
  for (const auto& e : extensions) names += (names.empty() ? "\"" : ", \"") + std::string(e.extensionName) + "\"";
  std::printf("{\"extensions\": [%s]}\n", names.c_str());
}

int end_badly(const std::string& how) {
  std::printf("{\"on_purpose\": \"%s\"}\n", how.c_str());
  if (how == "crash") return std::raise(SIGSEGV);
  if (how == "hang" && std::signal(SIGTERM, SIG_IGN) != SIG_ERR)  // as deaf as one that waits for a driver
    for (;;) sleep(1);
  return 3;
}

}  // namespace

int main(int argc, char** argv) {
  std::printf("{\"page_bytes\": %ld}\n", sysconf(_SC_PAGESIZE));
  setvbuf(stdout, nullptr, _IOLBF, 0);
  const VkApplicationInfo app = {VK_STRUCTURE_TYPE_APPLICATION_INFO, nullptr, "facts", 1, nullptr, 0, VK_API_VERSION_1_1};
  const VkInstanceCreateInfo ci = {VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, nullptr, 0, &app, 0, nullptr, 0, nullptr};
  for (const char* name : {"ro.product.manufacturer", "ro.product.model", "ro.soc.manufacturer", "ro.soc.model", "ro.board.platform", "ro.hardware.vulkan",
                           "ro.hardware.egl", "ro.build.version.release", "ro.build.version.sdk", "ro.gfx.driver.0"})
    property(name);
  VkInstance instance;
  if (const VkResult r = vkCreateInstance(&ci, nullptr, &instance)) return std::printf("{\"error\": \"vkCreateInstance: %d\"}\n", r), 1;
  uint32_t n = 0;
  vkEnumeratePhysicalDevices(instance, &n, nullptr);
  std::vector<VkPhysicalDevice> all(n);
  vkEnumeratePhysicalDevices(instance, &n, all.data());
  if (all.empty()) return std::puts("{\"error\": \"no GPU with Vulkan\"}"), 1;
  if (argc > 1) return end_badly(argv[1]);
  for (const VkPhysicalDevice p : all) describe(instance, p);
  return 0;
}
