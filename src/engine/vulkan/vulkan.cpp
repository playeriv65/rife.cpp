#include "vulkan.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <memory>
#include <numeric>
#include <random>
#include <thread>

#include "../../core/cache.h"
#include "../../core/failure.h"
#ifdef _WIN32
#include "direct3d.h"
#endif
#include "../../core/files.h"
#include "rates.h"
#ifdef _WIN32
#include <windows.h>
#undef CreateSemaphore  // a function of Vulkan has this name too
#else
#include <dlfcn.h>
#include <unistd.h>
#endif
#ifdef __ANDROID__
#include <malloc.h>
#ifdef RIFE_HEXAGON
#include "shared_memory.h"
#endif

#include "android.h"
#endif

namespace fs = std::filesystem;

namespace {

#ifdef __APPLE__
constexpr char kNoVulkan[] =
    "Vulkan on a Mac needs a layer over Metal, and none is installed that runs here. With Homebrew: `brew install vulkan-loader mesa` brings KosmicKrisp, for "
    "macOS 26 on Apple processors; `brew install vulkan-loader molten-vk` brings MoltenVK. The backend metal needs neither";
#else
constexpr char kNoVulkan[] = "there is no Vulkan on this computer: install the driver of the graphics card";
#endif

bool serial(const Device& d) { return d.plain && d.kind != VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU; }

PFN_vkGetInstanceProcAddr loader() {
#ifdef _WIN32
  static const HMODULE library = LoadLibraryW(L"vulkan-1.dll");
  static const auto get =
      library ? reinterpret_cast<PFN_vkGetInstanceProcAddr>(reinterpret_cast<void*>(GetProcAddress(library, "vkGetInstanceProcAddr"))) : nullptr;
#else
  static void* const library = [] {
#ifdef __APPLE__  // the loader, or MoltenVK without it. The system does not look into the folder of Homebrew by itself
    void* l = nullptr;
    for (const char* const name : {"libvulkan.1.dylib", "/opt/homebrew/lib/libvulkan.1.dylib", "libMoltenVK.dylib", "/opt/homebrew/lib/libMoltenVK.dylib"})
      if (!l) l = dlopen(name, RTLD_NOW);
    return l;
#else
    void* l = dlopen("libvulkan.so.1", RTLD_NOW);
    return l ? l : dlopen("libvulkan.so", RTLD_NOW);  // Android
#endif
  }();
  static const auto get = library ? reinterpret_cast<PFN_vkGetInstanceProcAddr>(dlsym(library, "vkGetInstanceProcAddr")) : nullptr;
#endif
  if (!get) throw Failure(RIFE_NO_DEVICE, kNoVulkan);
  return get;
}

template <class F>
F instance_function(VkInstance i, const char* name) {
  return reinterpret_cast<F>(loader()(i, name));
}
#define INSTANCE(f) const auto f = instance_function<PFN_vk##f>(instance_, "vk" #f)

#ifdef RIFE_FAULTS
// For tests: RIFE_VULKAN is the highest version that the drivers seem to have, RIFE_LACKS names features and extensions that they seem not to have
uint32_t pretended() {
  const char* const version = std::getenv("RIFE_VULKAN");  // "1.1"
  return version ? VK_MAKE_API_VERSION(0, 1, std::atoi(version + 2), 0) : ~0u;
}
bool lacks(const char* name) {
  const char* const names = std::getenv("RIFE_LACKS");
  return names && std::strstr(names, name);
}
#else
uint32_t pretended() { return ~0u; }
bool lacks(const char*) { return false; }
#endif

// One for the whole process, and never destroyed: with the last instance the loader unloads the drivers, and NVIDIA's for Linux cannot be loaded more than
// about 16 times. A player that opens the network anew at every seek would lose its GPU
VkInstance the_instance() {
  static const VkInstance instance = [] {
    const VkApplicationInfo app = {
        VK_STRUCTURE_TYPE_APPLICATION_INFO, nullptr, "rife.cpp", 1, nullptr, 0, std::clamp(pretended(), VK_API_VERSION_1_1, VK_API_VERSION_1_3)};
    const VkInstanceCreateInfo ci = {VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, nullptr, 0, &app, 0, nullptr, 0, nullptr};
    const auto create = instance_function<PFN_vkCreateInstance>(nullptr, "vkCreateInstance");
    VkInstance i = VK_NULL_HANDLE;
#ifdef __APPLE__  // the loader hides MoltenVK unless it is asked for layers on Metal; MoltenVK by itself does not know the question
    const char* const layers = "VK_KHR_portability_enumeration";
    VkInstanceCreateInfo with_layers = ci;
    with_layers.flags = VK_INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR, with_layers.enabledExtensionCount = 1, with_layers.ppEnabledExtensionNames = &layers;
    if (create(&with_layers, nullptr, &i) == VK_SUCCESS) return i;
#endif
    const VkResult made = create(&ci, nullptr, &i);
    if (made == VK_ERROR_INCOMPATIBLE_DRIVER) throw Failure(RIFE_NO_DEVICE, kNoVulkan);  // a loader that finds no driver
    if (made != VK_SUCCESS) throw Failure(RIFE_NO_DEVICE, "Vulkan does not start: its driver is missing or damaged");
    return i;
  }();
  return instance;
}

// GPUs in the order of the interface: cards, then those in the processor, then the rest; none that runs on the processor itself, unless there is nothing else
std::vector<VkPhysicalDevice> sorted_devices(VkInstance instance_) {
  INSTANCE(EnumeratePhysicalDevices);
  INSTANCE(GetPhysicalDeviceProperties);
  uint32_t n = 0;
  EnumeratePhysicalDevices(instance_, &n, nullptr);
#ifdef __APPLE__
  if (!n) throw Failure(RIFE_NO_DEVICE, kNoVulkan);
#endif
  std::vector<VkPhysicalDevice> all(n);
  EnumeratePhysicalDevices(instance_, &n, all.data());
  const auto rank = [&](VkPhysicalDevice d) {
    VkPhysicalDeviceProperties p;
    GetPhysicalDeviceProperties(d, &p);
    switch (p.deviceType) {
      case VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU:
        return 0;
      case VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU:
        return 1;
      case VK_PHYSICAL_DEVICE_TYPE_CPU:
        return 3;
      default:
        return 2;
    }
  };
  std::stable_sort(all.begin(), all.end(), [&](VkPhysicalDevice a, VkPhysicalDevice b) { return rank(a) < rank(b); });
  while (all.size() > 1 && rank(all.front()) < 3 && rank(all.back()) == 3) all.pop_back();
  return all;
}

#ifdef RIFE_EMULATED
// Exercise the engine at the Vulkan 1.1 limits, including the largest required alignments.
void minimum_limits(VkPhysicalDeviceLimits& l) {
  l.maxImageDimension2D = 4096;
  l.maxPushConstantsSize = 128;
  l.maxUniformBufferRange = 16384;
  l.maxStorageBufferRange = 1u << 27;
  l.minUniformBufferOffsetAlignment = l.minStorageBufferOffsetAlignment = 256;
  // Limits, notes 2 and 8: sum the six minimum resource counts and assume only the compute stage.
  l.maxPerStageResources = 12 + 4 + 16 + 4 + 4 + 4;
  l.maxPerStageDescriptorSamplers = l.maxPerStageDescriptorSampledImages = 16;
  l.maxPerStageDescriptorStorageImages = l.maxPerStageDescriptorStorageBuffers = 4;
  l.maxPerStageDescriptorUniformBuffers = 12;
  l.maxDescriptorSetSamplers = l.maxDescriptorSetSampledImages = 16;
  l.maxDescriptorSetStorageImages = l.maxDescriptorSetStorageBuffers = 4;
  l.maxDescriptorSetUniformBuffers = 12;
  l.maxComputeSharedMemorySize = 16384;
  l.maxComputeWorkGroupInvocations = 128;
  for (auto& n : l.maxComputeWorkGroupCount) n = 65535;
  l.maxComputeWorkGroupSize[0] = l.maxComputeWorkGroupSize[1] = 128;
  l.maxComputeWorkGroupSize[2] = 64;
}

// For tests on Mesa's Vulkan for the CPU: the kernels are built with EMULATE and write a matrix step out. RIFE_STEP says which: 64, 16, 8x8, 8x16 or plain, and
// "16 fp32" or "plain fp32" with the kernels per pixel as on NVIDIA, "16 rows" and "16 columns" with its matrix steps too, "plain registers" as an Adreno
// without matrix steps, "plain texels" with maps and filters read as images
Device emulated(bool plain) {
  Device d;
  const char* const given = std::getenv("RIFE_STEP");
  std::string step = given ? given : "16";
  if (plain && step.rfind("plain", 0)) step = "plain";
  bool rows = false;
  if (const size_t n = step.find(" fp32"); n != std::string::npos) step.resize(n), d.fp32 = true;
  if (const size_t n = step.find(" rows"); n != std::string::npos) step.resize(n), d.fp32 = d.filter_rows = rows = true;
  if (const size_t n = step.find(" columns"); n != std::string::npos) step.resize(n), d.fp32 = rows = true;
  if (const size_t n = step.find(" registers"); n != std::string::npos) step.resize(n), d.constant_registers = true;
  if (const size_t n = step.find(" texels"); n != std::string::npos) step.resize(n), d.texels = true;
  d.M = step == "64" ? 64 : step.compare(0, 2, "8x") == 0 ? 8 : 16;
  d.N = step == "8x8" ? 8 : step == "8x16" ? 16 : d.M;
  d.lanes = d.M == 64 ? 64 : d.M == 16 ? 32 : d.N;
  d.fp32_sums = step != "64";
  d.plain = step == "plain", d.addresses = !d.constant_registers && !d.texels, d.constant_registers |= d.lane_is_row();
  d.pointers = d.addresses, d.map_images = true;
  d.integers = d.fused_encoder();
  if (rows) d.N = 8, d.K = {16, 8};
  for (int i = 0; i < 128; ++i) d.filter_places[i] = (i / 16 + (i % 4 / 2) * 8) * 8 + i / 4 % 4 * 2 + i % 2;  // as Turing
  d.second_pixel = 2;
  d.busy = 40;  // the small pictures of the tests then have layers of every cut
  return d;
}
#endif

// What a driver lists for matrices of fp16
[[maybe_unused]] std::vector<MatrixStep> on_fp16(const std::vector<VkCooperativeMatrixPropertiesKHR>& list) {
  std::vector<MatrixStep> all;
  for (const auto& p : list) {
    const bool fp32 = p.CType == VK_COMPONENT_TYPE_FLOAT32_KHR;
    if (p.AType != VK_COMPONENT_TYPE_FLOAT16_KHR || p.BType != p.AType || p.ResultType != p.CType || (!fp32 && p.CType != p.AType)) continue;
    if (p.scope != VK_SCOPE_SUBGROUP_KHR || p.saturatingAccumulation) continue;
    all.push_back({static_cast<int>(p.MSize), static_cast<int>(p.NSize), static_cast<int>(p.KSize), fp32});
  }
  return all;
}

constexpr VkImageSubresourceRange kWhole = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};

}  // namespace

void Vulkan::check(VkResult r, const std::string& what) {
  if (r == VK_SUCCESS) return;
  const char* why = r == VK_ERROR_OUT_OF_DEVICE_MEMORY ? "out of graphics memory"
                    : r == VK_ERROR_OUT_OF_HOST_MEMORY ? "out of memory"
                    : r == VK_TIMEOUT                  ? "the GPU did not finish before the timeout"
                    : r == VK_ERROR_DEVICE_LOST        ? "the driver has stopped"
                                                       : nullptr;
  throw Failure(RIFE_FAILED, what + ": " + (why ? why : "Vulkan error " + std::to_string(r)));
}

void Vulkan::refuse(const std::string& why) const { throw Failure(RIFE_NO_DEVICE, d.name + " (" + d.driver + ") cannot run the network: " + why); }

// ------------------------------------------------------------------------------------------------------------ device

namespace {

std::vector<VkExtensionProperties> extensions_of(VkInstance instance_, VkPhysicalDevice p) {
  INSTANCE(EnumerateDeviceExtensionProperties);
  uint32_t n = 0;
  EnumerateDeviceExtensionProperties(p, nullptr, &n, nullptr);
  std::vector<VkExtensionProperties> all(n);
  EnumerateDeviceExtensionProperties(p, nullptr, &n, all.data());
#ifdef RIFE_FAULTS
  all.erase(std::remove_if(all.begin(), all.end(), [](const VkExtensionProperties& e) { return lacks(e.extensionName); }), all.end());
#endif
  return all;
}

bool among(const std::vector<VkExtensionProperties>& all, const char* name) {
  return std::any_of(all.begin(), all.end(), [&](const VkExtensionProperties& e) { return !std::strcmp(e.extensionName, name); });
}

// What a driver offers. Before the version that a structure became a part of, it may only be used with the extension that it comes from
struct Driver {
  uint32_t version;
  std::vector<VkExtensionProperties> extensions;
  Driver(VkInstance instance_, VkPhysicalDevice p) : version(pretended()), extensions(extensions_of(instance_, p)) {
    INSTANCE(GetPhysicalDeviceProperties);
    VkPhysicalDeviceProperties of;
    GetPhysicalDeviceProperties(p, &of);
    version = std::min(version, of.apiVersion);
  }
  bool has(const char* name) const { return among(extensions, name); }
  bool offers(uint32_t core, const char* extension) const { return version >= core || has(extension); }
  // Puts a structure in front of what follows `head`, if the driver knows it
  template <class Head, class T>
  void chain(Head& head, T& part, uint32_t core, const char* extension) const {
    if (offers(core, extension)) part.pNext = head.pNext, head.pNext = &part;
  }
};

// Which GPU it is, and with which driver
struct Identity {
  std::string driver, cache_key;
  uint8_t uuid[VK_UUID_SIZE];
  std::string luid;  // of the system; empty where it has none
  uint32_t vendor, device;
  VkPhysicalDeviceLimits limits;
  Identity(VkInstance instance_, VkPhysicalDevice p, const Driver& d) {
    INSTANCE(GetPhysicalDeviceProperties2);
    VkPhysicalDeviceIDProperties id = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ID_PROPERTIES};
    VkPhysicalDeviceDriverProperties name = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DRIVER_PROPERTIES};
    VkPhysicalDeviceProperties2 all = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &id};
    d.chain(all, name, VK_API_VERSION_1_2, "VK_KHR_driver_properties");
    GetPhysicalDeviceProperties2(p, &all);
    driver = *name.driverName ? std::string(name.driverName) + ' ' + name.driverInfo : "driver " + std::to_string(all.properties.driverVersion);
    cache_key = uuid_text(id.deviceUUID) + uuid_text(all.properties.pipelineCacheUUID);
    cache_key.append(reinterpret_cast<const char*>(&all.properties.driverVersion), sizeof(all.properties.driverVersion));
    std::copy_n(id.deviceUUID, VK_UUID_SIZE, uuid);
    if (id.deviceLUIDValid) luid.assign(reinterpret_cast<const char*>(id.deviceLUID), VK_LUID_SIZE);
    vendor = all.properties.vendorID, device = all.properties.deviceID, limits = all.properties.limits;
  }
};

// Features as a driver has them, or as they are asked for: a structure for each, as those of all features of a version do not exist before it
struct Features {
  VkPhysicalDeviceFeatures2 f = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2};
  VkPhysicalDevice16BitStorageFeatures storage16 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_16BIT_STORAGE_FEATURES};
  VkPhysicalDeviceSamplerYcbcrConversionFeatures ycbcr = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SAMPLER_YCBCR_CONVERSION_FEATURES};
  VkPhysicalDeviceShaderFloat16Int8Features small = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_FLOAT16_INT8_FEATURES};
  VkPhysicalDevice8BitStorageFeatures storage8 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_8BIT_STORAGE_FEATURES};
  VkPhysicalDeviceBufferDeviceAddressFeatures address = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_BUFFER_DEVICE_ADDRESS_FEATURES};
  VkPhysicalDeviceVulkanMemoryModelFeatures memory = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_MEMORY_MODEL_FEATURES};
  VkPhysicalDeviceSubgroupSizeControlFeatures waves = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SUBGROUP_SIZE_CONTROL_FEATURES};
  VkPhysicalDeviceTimelineSemaphoreFeatures timeline = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_TIMELINE_SEMAPHORE_FEATURES};
  std::vector<const char*> extensions;  // that a device with these structures needs
  explicit Features(const Driver& driver) {
    const auto add = [&](auto& part, uint32_t core, const char* extension) {
      driver.chain(f, part, core, extension);
      if (driver.version < core && driver.has(extension)) extensions.push_back(extension);
    };
    add(storage16, VK_API_VERSION_1_1, "VK_KHR_16bit_storage");
    add(ycbcr, VK_API_VERSION_1_1, "VK_KHR_sampler_ycbcr_conversion");
    add(small, VK_API_VERSION_1_2, "VK_KHR_shader_float16_int8");
    add(storage8, VK_API_VERSION_1_2, "VK_KHR_8bit_storage");
    add(address, VK_API_VERSION_1_2, "VK_KHR_buffer_device_address");
    add(memory, VK_API_VERSION_1_2, "VK_KHR_vulkan_memory_model");
    add(waves, VK_API_VERSION_1_3, "VK_EXT_subgroup_size_control");
    add(timeline, VK_API_VERSION_1_2, "VK_KHR_timeline_semaphore");
  }
  Features(const Features&) = delete;
  Features& operator=(const Features&) = delete;
};
// Every feature that the kernels need is asked for; a GPU without one of them is refused. Without shaderFloat16 it gets the plain kernels in fp32
#define NEEDED(X) X(storage16, storageBuffer16BitAccess) X(f.features, shaderStorageImageExtendedFormats)
#define NEEDED_FOR_MATRICES(X) X(memory, vulkanMemoryModel) X(memory, vulkanMemoryModelDeviceScope) X(waves, subgroupSizeControl) X(waves, computeFullSubgroups)

void ask_for_features(VkInstance instance_, VkPhysicalDevice p, Features& have) {
  INSTANCE(GetPhysicalDeviceFeatures2);
  GetPhysicalDeviceFeatures2(p, &have.f);
#ifdef RIFE_FAULTS
#define X(where, feature) \
  if (lacks(#feature)) have.where.feature = VK_FALSE;
  NEEDED(X)
  X(small, shaderFloat16)
#undef X
#endif
}

bool computes(const VkQueueFamilyProperties& q) { return (q.queueFlags & VK_QUEUE_COMPUTE_BIT) != 0; }
bool computes_timed(const VkQueueFamilyProperties& q) { return computes(q) && q.timestampValidBits; }
std::vector<VkQueueFamilyProperties> families_of(VkInstance instance_, VkPhysicalDevice p) {
  INSTANCE(GetPhysicalDeviceQueueFamilyProperties);
  uint32_t n = 0;
  GetPhysicalDeviceQueueFamilyProperties(p, &n, nullptr);
  std::vector<VkQueueFamilyProperties> all(n);
  GetPhysicalDeviceQueueFamilyProperties(p, &n, all.data());
  return all;
}

std::string page_of(uint32_t vendor) {  // where its drivers are
  switch (vendor) {
    case NVIDIA:
      return ": https://www.nvidia.com/drivers/";
    case AMD:
      return ": https://www.amd.com/en/support/download/drivers.html";
    case INTEL:
      return ": https://www.intel.com/content/www/us/en/download-center/home.html";
    default:
      return "";
  }
}

// Why the engine cannot run there; empty if it can
std::string missing(const Device& d, const Features& have, const std::vector<VkQueueFamilyProperties>& families) {
  std::string names;
#define X(where, feature) \
  if (!have.where.feature) names += names.empty() ? #feature : ", " #feature;
  NEEDED(X)
  if (d.matrix) {
    NEEDED_FOR_MATRICES(X)
  }
#undef X
  if (d.version < VK_API_VERSION_1_1) names = "Vulkan 1.1";  // the first one with SPIR-V 1.3 and with questions for features
  if (!names.empty()) return "the driver has no " + names + "; update the graphics driver" + page_of(d.vendor);
  if (std::none_of(families.begin(), families.end(), computes)) return "it has no queue for computing";
  if (std::none_of(families.begin(), families.end(), computes_timed)) return "its queue for computing has no timestamps";
  return "";
}

// With these kernels, of Engine::Gpu::kernels. None are named: the fastest that its driver has what is needed for. Matrix steps, if there is one that they are
// written for, else plain arithmetic, which takes up to 1.3 times as long
Device describe(VkInstance instance_, VkPhysicalDevice p, const std::string& kernels = {}) {
  INSTANCE(GetPhysicalDeviceProperties2);
  const Driver driver(instance_, p);
  VkPhysicalDeviceProperties2 prop = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2};
  VkPhysicalDeviceSubgroupProperties wave = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SUBGROUP_PROPERTIES};
  VkPhysicalDeviceSubgroupSizeControlProperties waves = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SUBGROUP_SIZE_CONTROL_PROPERTIES};
  VkPhysicalDeviceFloatControlsProperties floats = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FLOAT_CONTROLS_PROPERTIES};
  VkPhysicalDeviceShaderCorePropertiesAMD amd = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_CORE_PROPERTIES_AMD};
  VkPhysicalDeviceShaderSMBuiltinsPropertiesNV nv = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_SM_BUILTINS_PROPERTIES_NV};
  VkPhysicalDeviceShaderCoreBuiltinsPropertiesARM arm = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_CORE_BUILTINS_PROPERTIES_ARM};
  constexpr uint32_t kNever = ~0u;  // only an extension
  driver.chain(prop, wave, VK_API_VERSION_1_1, "");
  driver.chain(prop, waves, VK_API_VERSION_1_3, "VK_EXT_subgroup_size_control");
  driver.chain(prop, floats, VK_API_VERSION_1_2, "VK_KHR_shader_float_controls");
  driver.chain(prop, amd, kNever, "VK_AMD_shader_core_properties");
  driver.chain(prop, nv, kNever, "VK_NV_shader_sm_builtins");
  driver.chain(prop, arm, kNever, "VK_ARM_shader_core_builtins");
  const auto has = [&](const char* name) { return driver.has(name); };
  GetPhysicalDeviceProperties2(p, &prop);
  const bool sized = waves.requiredSubgroupSizeStages & VK_SHADER_STAGE_COMPUTE_BIT;
  std::vector<VkCooperativeMatrixPropertiesKHR> steps;
  Features have(driver);
  VkPhysicalDeviceCooperativeMatrixFeaturesKHR matrix = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_COOPERATIVE_MATRIX_FEATURES_KHR};
  driver.chain(have.f, matrix, ~0u, "VK_KHR_cooperative_matrix");
  ask_for_features(instance_, p, have);
  if (sized && matrix.cooperativeMatrix && driver.version >= VK_API_VERSION_1_3) {  // these kernels are SPIR-V 1.6
    INSTANCE(GetPhysicalDeviceCooperativeMatrixPropertiesKHR);
    uint32_t n = 0;
    Vulkan::check(GetPhysicalDeviceCooperativeMatrixPropertiesKHR(p, &n, nullptr), "matrix steps");
    steps.resize(n, {VK_STRUCTURE_TYPE_COOPERATIVE_MATRIX_PROPERTIES_KHR});
    Vulkan::check(GetPhysicalDeviceCooperativeMatrixPropertiesKHR(p, &n, steps.data()), "matrix steps");
    steps.resize(n);
  }
  const bool fp16 = have.small.shaderFloat16 && kernels != kPlainFp32, plain = !fp16 || kernels == kPlain;
  const int least = static_cast<int>(waves.minSubgroupSize ? waves.minSubgroupSize : wave.subgroupSize),
            most = static_cast<int>(waves.maxSubgroupSize ? waves.maxSubgroupSize : wave.subgroupSize);
  Device d;
#ifdef RIFE_EMULATED
  minimum_limits(prop.properties.limits);
  d = emulated(plain);
  d.addresses = d.addresses && have.address.bufferDeviceAddress;
#else
  const std::vector<VkCooperativeMatrixPropertiesKHR> usable = plain ? decltype(steps)() : steps;
  for (const auto& s : usable)
    d.integers |= s.MSize == 16 && s.NSize == 16 && s.KSize == 16 && s.AType == VK_COMPONENT_TYPE_SINT8_KHR && s.BType == VK_COMPONENT_TYPE_SINT8_KHR &&
                  s.CType == VK_COMPONENT_TYPE_SINT32_KHR && s.ResultType == VK_COMPONENT_TYPE_SINT32_KHR && s.scope == VK_SCOPE_SUBGROUP_KHR &&
                  !s.saturatingAccumulation;
  static_cast<MatrixSteps&>(d) = choose(on_fp16(usable));
  d.matrix = d.M > 0;
  d.lanes = d.M == 8 ? d.N : std::max(d.M, 32);  // a wave of 32 holds 16 x 16 on AMD and NVIDIA; Intel's has as many lanes as the step has columns
  // The fused encoder needs four 32-lane waves. Other matrix kernels can run in a single wave.
  if (!d.matrix || d.lanes < least || d.lanes > most || (d.M == 16 && waves.maxComputeWorkgroupSubgroups < 4))
    d.matrix = false, d.plain = true, d.M = d.N = 16, d.K = {16}, d.lanes = 32;
  INSTANCE(GetPhysicalDeviceFormatProperties);
  VkFormatProperties maps;
  GetPhysicalDeviceFormatProperties(p, VK_FORMAT_R32G32B32A32_UINT, &maps);
  constexpr VkFormatFeatureFlags needed =
      VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT | VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT | VK_FORMAT_FEATURE_TRANSFER_SRC_BIT | VK_FORMAT_FEATURE_TRANSFER_DST_BIT;
  d.map_images = (maps.linearTilingFeatures & needed) == needed;
  const uint32_t vendor = prop.properties.vendorID;
  // A 64-wide step pads 24 outputs to 64. PowerVR also wins with planes. On Adreno 740 only the encoder does.
  d.full_planes = d.lane_is_row() || (plain && choose(on_fp16(steps)).M == 64) || vendor == IMAGINATION;
  d.constant_registers = d.map_images && (d.full_planes || (d.plain && vendor == QUALCOMM));
  d.texels = d.map_images && d.plain && (arm.shaderCoreCount || vendor == ARM);
  if (d.texels) d.busy = 32;
  d.addresses = have.address.bufferDeviceAddress;
  d.pointers = d.rows() || vendor == NVIDIA;  // older drivers need not report an SM count
  // NVIDIA truncates conversions to half and loses accuracy in the per-pixel sums.
  d.fp32 = vendor == NVIDIA;
  d.asks_to_round = d.fp32 && floats.shaderRoundingModeRTEFloat16;
  d.sets_lanes = sized && have.waves.subgroupSizeControl;
  d.pixel_lanes = d.matrix && d.M != 8 && vendor != INTEL ? std::min(64, most) : 0;
  // Xclipse 940 defaults to 64 lanes, 2.4 times slower than 32 even without matrix steps.
  if (vendor == SAMSUNG && d.sets_lanes && least <= 32 && most >= 32) d.pixel_lanes = 32;
  if (d.pixel_lanes < least) d.pixel_lanes = 0;
#endif
  if (!fp16) d.only_fp32();
  if (const uint32_t n = amd.shaderEngineCount * amd.shaderArraysPerEngineCount * amd.computeUnitsPerShaderArray * amd.simdPerComputeUnit)
    d.busy = static_cast<int>(6 * n);
  if (nv.shaderSMCount) d.busy = static_cast<int>(5 * nv.shaderSMCount);
  if (arm.shaderCoreCount) d.busy = std::max(1, static_cast<int>(arm.shaderCoreCount * arm.shaderWarpsPerCore) * most / 64);  // all lanes that its cores hold
  d.name = prop.properties.deviceName;
  d.tick_ns = prop.properties.limits.timestampPeriod, d.group_memory = prop.properties.limits.maxComputeSharedMemorySize;
  d.group_lanes = static_cast<int>(std::min(prop.properties.limits.maxComputeWorkGroupInvocations, prop.properties.limits.maxComputeWorkGroupSize[0]));
  if (d.matrix) d.group_lanes = static_cast<int>(std::min<uint64_t>(d.group_lanes, static_cast<uint64_t>(d.lanes) * waves.maxComputeWorkgroupSubgroups));
  d.image_size = static_cast<int>(prop.properties.limits.maxImageDimension2D);
#ifdef RIFE_EMULATED
  d.image_size = 644;  // fits the test picture with both pairs of border columns
#endif
  d.cubic = d.matrix && has("VK_EXT_filter_cubic");
  INSTANCE(GetPhysicalDeviceMemoryProperties);
  VkPhysicalDeviceMemoryProperties memory;
  GetPhysicalDeviceMemoryProperties(p, &memory);
  for (uint32_t i = 0; i < memory.memoryHeapCount; ++i) {
    const VkMemoryHeap& h = memory.memoryHeaps[i];
    if (h.flags & VK_MEMORY_HEAP_TILE_MEMORY_BIT_QCOM) {
      d.chip_memory = has("VK_QCOM_tile_memory_heap") ? static_cast<size_t>(h.size) : 0;
    } else if (h.flags & VK_MEMORY_HEAP_DEVICE_LOCAL_BIT) {
      d.memory = std::max<uint64_t>(d.memory, h.size);
    }
  }
  d.steps = std::move(steps), d.least_lanes = least, d.most_lanes = most, d.most_waves = sized ? waves.maxComputeWorkgroupSubgroups : 0;
  d.kind = prop.properties.deviceType, d.version = driver.version, d.vendor = prop.properties.vendorID;
  return d;
}

const char* name_of(VkPhysicalDeviceType kind) {
  switch (kind) {
    case VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU:
      return "discrete";
    case VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU:
      return "integrated";
    case VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU:
      return "virtual";
    case VK_PHYSICAL_DEVICE_TYPE_CPU:
      return "cpu";
    default:
      return "other";
  }
}

// Shapes M x N x K of the matrix steps on inputs of this type
std::string shapes(const Device& d, VkComponentTypeKHR input) {
  std::string all;
  for (const auto& s : d.steps) {
    if (s.AType != input || s.BType != input) continue;
    const std::string shape = std::to_string(s.MSize) + 'x' + std::to_string(s.NSize) + 'x' + std::to_string(s.KSize);
    if ((", " + all + ',').find(", " + shape + ',') == std::string::npos) all += (all.empty() ? "" : ", ") + shape;
  }
  return all;
}

std::vector<Engine::Feature> features_of(const Device& d, const Features& have, const std::vector<VkQueueFamilyProperties>& families, bool filters_cubic) {
  const std::string fp16 = shapes(d, VK_COMPONENT_TYPE_FLOAT16_KHR), int8 = shapes(d, VK_COMPONENT_TYPE_SINT8_KHR);
  const bool stamps = std::any_of(families.begin(), families.end(), computes_timed);
  const auto number = [](double v) {
    std::array<char, 32> s{};
    std::snprintf(s.data(), s.size(), "%.3g", v);
    return std::string(s.data());
  };
  const std::string lanes = std::to_string(d.least_lanes) + (d.most_lanes > d.least_lanes ? " to " + std::to_string(d.most_lanes) : "");
  return {
      {"fp16", "16-bit arithmetic", "shaderFloat16", "", d.fp16, d.fp16 ? RIFE_USED : RIFE_NOT_USED},
      {"fp16_storage", "16-bit storage", "storageBuffer16BitAccess", "", have.storage16.storageBuffer16BitAccess != 0, RIFE_NEEDED},
      {"matrix", "matrix units", "VK_KHR_cooperative_matrix, fp16", fp16, !fp16.empty(), d.plain ? RIFE_NOT_USED : RIFE_USED},
      {"matrix_int8", "8-bit matrix units", "VK_KHR_cooperative_matrix, int8", int8, !int8.empty(), d.integers ? RIFE_ON_REQUEST : RIFE_NOT_USED},
      {"cubic", "cubic sampler", "VK_EXT_filter_cubic", "", filters_cubic, d.cubic ? RIFE_ON_REQUEST : RIFE_NOT_USED},
      {"on_chip", "on-chip memory", "VK_QCOM_tile_memory_heap", d.chip_memory ? number(static_cast<double>(d.chip_memory) / 1e6) + " MB" : "",
       d.chip_memory > 0, d.chip_memory ? RIFE_USED : RIFE_NOT_USED},
      {"subgroups", "SIMD width", "subgroup size", lanes, d.most_lanes > 0, RIFE_USED},
      {"timestamps", "timer of the GPU", "timestampPeriod", stamps ? number(d.tick_ns) + " ns" : "", stamps, RIFE_NEEDED},
  };
}

}  // namespace

std::vector<Engine::Gpu> Vulkan::gpus() {
  const VkInstance instance_ = the_instance();
  std::vector<Engine::Gpu> all;
  for (const VkPhysicalDevice p : sorted_devices(instance_)) {
    const Driver driver(instance_, p);
    const Identity id(instance_, p, driver);
    Features have(driver);
    ask_for_features(instance_, p, have);
    const std::vector<VkQueueFamilyProperties> families = families_of(instance_, p);
    Device d = describe(instance_, p);
    if (!missing(d, have, families).empty()) d = describe(instance_, p, kPlain);  // which need less
    std::vector<std::string> kernels = {d.kernels()};
    if (!d.plain) kernels.emplace_back(kPlain);
    if (d.fp16) kernels.emplace_back(kPlainFp32);
    const bool cubic = driver.has("VK_EXT_filter_cubic");
    const std::string version = std::to_string(VK_API_VERSION_MAJOR(d.version)) + '.' + std::to_string(VK_API_VERSION_MINOR(d.version)) + '.' +
                                std::to_string(VK_API_VERSION_PATCH(d.version));
    all.push_back({d.name, uuid_text(id.uuid), id.driver, std::move(kernels), name_of(d.kind), version, d.memory, missing(d, have, families),
                   features_of(d, have, families, cubic)});
    all.back().luid = id.luid;
#ifdef _WIN32
    all.back().same_adapter = direct3d::same_gpu;
#endif
  }
  return all;
}

Vulkan::Vulkan(int gpu, const std::string& cache, bool with_instruments, const std::string& kernels) {
  instruments.wanted = with_instruments;
  try {
    unpacking_ = std::async(std::launch::async, kernels_.begin()->second.all);
    instance_ = the_instance();
    const std::vector<VkPhysicalDevice> all = sorted_devices(instance_);
    if (gpu < 0 || gpu >= static_cast<int>(all.size())) throw Failure(RIFE_NO_DEVICE, "GPU " + std::to_string(gpu) + " does not exist");
    phys_ = all[gpu];
    INSTANCE(GetPhysicalDeviceMemoryProperties);
    GetPhysicalDeviceMemoryProperties(phys_, &mem_);
#ifdef RIFE_FAULTS
    for (VkMemoryType& t : mem_.memoryTypes)
      if (lacks("HOST_CACHED")) t.propertyFlags &= ~static_cast<VkMemoryPropertyFlags>(VK_MEMORY_PROPERTY_HOST_CACHED_BIT);
#endif
    d = describe(instance_, phys_, kernels);

    const Driver driver(instance_, phys_);
    const Identity id(instance_, phys_, driver);
    d.driver = id.driver, d.uuid = uuid_text(id.uuid), d.luid = id.luid, d.planes_alike = id.vendor == AMD && !lacks("planes"), limits_ = id.limits;
#ifdef RIFE_EMULATED
    minimum_limits(limits_);
#endif
    create_device();
#ifdef __APPLE__
    try_images();
#endif
    layout_key_ = id.cache_key;
    open_cache(cache_folder(cache), id.uuid);
#ifdef __ANDROID__
    // Android's allocator gives freed memory back to the system at once, unless the program is an app. That was three quarters of the time of Adreno's
    // compiler (docs/vulkan.md, "The first start"): as in an app
    mallopt(M_DECAY_TIME, 1);
#endif
    compiler_ = std::make_shared<Compiler>(Compiler::threads_here(), [this] { save_cache(); });
  } catch (...) {
    destroy();
    throw;
  }
}

Vulkan::~Vulkan() { destroy(); }

void Vulkan::create_device() {
  INSTANCE(CreateDevice);
  INSTANCE(GetDeviceProcAddr);
  const Driver driver(instance_, phys_);
  Features have(driver), wanted(driver);
  std::vector<const char*> use = wanted.extensions;
  const auto want = [&](const char* e) {
    if (driver.has(e)) use.push_back(e);
    return driver.has(e);
  };
  if (d.asks_to_round && driver.version < VK_API_VERSION_1_2) want("VK_KHR_shader_float_controls");
  if (d.matrix) use.push_back("VK_KHR_cooperative_matrix");
  if (d.cubic) use.push_back("VK_EXT_filter_cubic");
  VkPhysicalDeviceTileMemoryHeapFeaturesQCOM ft = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_TILE_MEMORY_HEAP_FEATURES_QCOM};
  driver.chain(have.f, ft, ~0u, "VK_QCOM_tile_memory_heap");
  // share, shared.h
  for (const char* const e : {"VK_KHR_external_memory_fd", "VK_EXT_external_memory_dma_buf", "VK_KHR_external_semaphore_fd", "VK_KHR_external_memory_win32",
                              "VK_KHR_external_semaphore_win32", "VK_KHR_portability_subset"})
    want(e);

#ifdef RIFE_HEXAGON
  memory_fd_ = driver.has("VK_KHR_external_memory_fd");
  dma_buf_ = driver.has("VK_EXT_external_memory_dma_buf");
#endif
  auto& f = wanted.f;
  VkPhysicalDevicePipelineExecutablePropertiesFeaturesKHR fe = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PIPELINE_EXECUTABLE_PROPERTIES_FEATURES_KHR};
  VkPhysicalDeviceShaderClockFeaturesKHR clocks = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_CLOCK_FEATURES_KHR};
  if (instruments.wanted) {
    driver.chain(have.f, fe, ~0u, "VK_KHR_pipeline_executable_properties");
    driver.chain(have.f, clocks, ~0u, "VK_KHR_shader_clock");
  }
  ask_for_features(instance_, phys_, have);
  const std::vector<VkQueueFamilyProperties> families = families_of(instance_, phys_);
  if (const std::string why = missing(d, have, families); !why.empty()) refuse(why);
  const bool tile = ft.tileMemoryHeap && want("VK_QCOM_tile_memory_heap");
  instruments.statistics = fe.pipelineExecutableInfo && want("VK_KHR_pipeline_executable_properties");
  instruments.cycles = clocks.shaderSubgroupClock && clocks.shaderDeviceClock && want("VK_KHR_shader_clock");
#define X(where, feature) wanted.where.feature = VK_TRUE;
  NEEDED(X)
  if (d.matrix) {
    NEEDED_FOR_MATRICES(X)
  }
#undef X
  if (d.sets_lanes) wanted.waves.subgroupSizeControl = VK_TRUE;
  if (instruments.wanted && d.most_waves && have.waves.subgroupSizeControl) wanted.waves.subgroupSizeControl = VK_TRUE, instruments.sized = true;
  wanted.small.shaderFloat16 = d.fp16;
  wanted.timeline.timelineSemaphore = have.timeline.timelineSemaphore, d.timelines = have.timeline.timelineSemaphore;
  flags2_ = driver.version >= VK_API_VERSION_1_3 || want("VK_KHR_format_feature_flags2");
  write_without_format_ = have.f.features.shaderStorageImageWriteWithoutFormat;
  wanted.f.features.shaderStorageImageWriteWithoutFormat = write_without_format_;
  wanted.address.bufferDeviceAddress = d.addresses;
  if (have.small.shaderInt8 && have.storage8.storageBuffer8BitAccess)  // for models in 8 bit
    wanted.small.shaderInt8 = wanted.storage8.storageBuffer8BitAccess = VK_TRUE, d.bytes = true;
  VkPhysicalDeviceCooperativeMatrixFeaturesKHR fm = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_COOPERATIVE_MATRIX_FEATURES_KHR, nullptr, VK_TRUE, VK_FALSE};
  VkPhysicalDeviceShaderClockFeaturesKHR fc = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_CLOCK_FEATURES_KHR, nullptr, VK_TRUE, VK_TRUE};
  const auto add = [&](bool have, auto& features) {
    if (have) features.pNext = f.pNext, f.pNext = &features;
  };
  // android.h
  const bool foreign = want("VK_EXT_queue_family_foreign");
  wanted.ycbcr.samplerYcbcrConversion = have.ycbcr.samplerYcbcrConversion;
  system_buffers_ = foreign && have.ycbcr.samplerYcbcrConversion && want("VK_ANDROID_external_memory_android_hardware_buffer");
  add(d.matrix, fm);
  add(tile, ft);
  add(instruments.statistics, fe);
  add(instruments.cycles, fc);

  // A family that only computes runs beside the one that draws the desktop and the player's window
  int computes = -1, computes_only = -1;
  for (int i = static_cast<int>(families.size()) - 1; i >= 0; --i) {
    if (!computes_timed(families[i])) continue;
    computes = i;
    if (!(families[i].queueFlags & VK_QUEUE_GRAPHICS_BIT)) computes_only = i;
  }
#ifdef __ANDROID__
  if (d.vendor == QUALCOMM)  // ask_for_clock needs a queue that can also draw
    for (int i = 0; i < static_cast<int>(families.size()); ++i)
      if (computes_timed(families[i]) && (families[i].queueFlags & VK_QUEUE_GRAPHICS_BIT)) {
        computes_only = -1, computes = i;
        break;
      }
#endif
  family_ = static_cast<uint32_t>(computes_only >= 0 ? computes_only : computes);
  timestamp_bits_ = families[family_].timestampValidBits;

  constexpr VkQueueFlags kWork = VK_QUEUE_COMPUTE_BIT | VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_TRANSFER_BIT;
  for (uint32_t i = 0; i < families.size() && !d.copies_beside; ++i)
    if ((families[i].queueFlags & kWork) == VK_QUEUE_TRANSFER_BIT && families[i].queueCount > 1) d.copies_beside = true, copies_ = i;

  const float priority = 1, both[] = {1, 1};
  std::vector<VkDeviceQueueCreateInfo> queues = {{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, nullptr, 0, family_, 1, &priority}};
  if (instruments.wanted && family_ != static_cast<uint32_t>(computes)) {
    instruments.family = static_cast<uint32_t>(computes);
    queues.push_back({VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, nullptr, 0, instruments.family, 1, &priority});
  }
  if (d.copies_beside) queues.push_back({VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, nullptr, 0, copies_, 2, both});
  const VkDeviceCreateInfo ci = {VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, &f,         0,      static_cast<uint32_t>(queues.size()), queues.data(), 0, nullptr,
                                 static_cast<uint32_t>(use.size()),    use.data(), nullptr};
#ifdef __ANDROID__
  const bool draws = families[family_].queueFlags & VK_QUEUE_GRAPHICS_BIT;
  const std::set<DriverContext> others = draws ? driver_contexts() : std::set<DriverContext>{};
#endif
  check(CreateDevice(phys_, &ci, nullptr, &dev), "opening " + d.name);
#ifdef __ANDROID__
  if (draws)
    for (const DriverContext& c : driver_contexts())
      if (!others.count(c)) contexts_.insert(c);
#endif
#define X(name)                                                              \
  name = reinterpret_cast<PFN_vk##name>(GetDeviceProcAddr(dev, "vk" #name)); \
  if (!name) refuse("the driver has no vk" #name);
  VK_FUNCTIONS(X)
#undef X
  if (d.addresses)  // the same function under both names
    GetBufferDeviceAddress = reinterpret_cast<PFN_vkGetBufferDeviceAddress>(
        GetDeviceProcAddr(dev, driver.version < VK_API_VERSION_1_2 ? "vkGetBufferDeviceAddressKHR" : "vkGetBufferDeviceAddress"));
#ifdef RIFE_HEXAGON
  if (d.timelines)
    SignalSemaphore = reinterpret_cast<PFN_vkSignalSemaphore>(function(driver.version < VK_API_VERSION_1_2 ? "vkSignalSemaphoreKHR" : "vkSignalSemaphore"));
#endif
  CmdBindTileMemoryQCOM = reinterpret_cast<PFN_vkCmdBindTileMemoryQCOM>(GetDeviceProcAddr(dev, "vkCmdBindTileMemoryQCOM"));
  GetDeviceQueue(dev, family_, 0, &queue_);
  for (uint32_t i = 0; d.copies_beside && i < 2; ++i) GetDeviceQueue(dev, copies_, i, &beside_[i]);
  if (instruments.wanted && family_ != static_cast<uint32_t>(computes)) GetDeviceQueue(dev, instruments.family, 0, &instruments.queue);
  const VkCommandPoolCreateInfo pi = {VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, nullptr, VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, family_};
  check(CreateCommandPool(dev, &pi, nullptr, &pool_), "command pool");
  for (uint32_t i = 0; tile && i < mem_.memoryTypeCount; ++i)
    if (mem_.memoryHeaps[mem_.memoryTypes[i].heapIndex].flags & VK_MEMORY_HEAP_TILE_MEMORY_BIT_QCOM) tile_type_ = static_cast<int>(i);
}

PFN_vkVoidFunction Vulkan::function(const char* name) const {
  INSTANCE(GetDeviceProcAddr);
  return GetDeviceProcAddr(dev, name);
}

void Vulkan::destroy() {
  compiler_.reset();
  if (layout_changed_) save_cache();
  if (dev && hung_) dev = VK_NULL_HANDLE;  // what it may still use cannot be freed: the device and its memory stay until the process ends
  if (dev) {
    if (DeviceWaitIdle) idle();
    // every function below was found, or nothing of its kind was made
    for (const VkQueryPool q : queries_) DestroyQueryPool(dev, q, nullptr);
    for (const VkFence x : fences_) DestroyFence(dev, x, nullptr);
    for (const VkSemaphore s : semaphores_) DestroySemaphore(dev, s, nullptr);
    for (const auto& [name, p] : pipes_)
      DestroyPipeline(dev, p.p, nullptr), DestroyPipelineLayout(dev, p.layout, nullptr), DestroyDescriptorSetLayout(dev, p.set, nullptr);
    if (cache_) DestroyPipelineCache(dev, cache_, nullptr);
    for (const VkDescriptorPool p : sets_) DestroyDescriptorPool(dev, p, nullptr);
    if (pool_) DestroyCommandPool(dev, pool_, nullptr);
    if (copies_pool_) DestroyCommandPool(dev, copies_pool_, nullptr);
    for (const auto& [kind, s] : samplers_) DestroySampler(dev, s, nullptr);
    for (const VkImageView v : views_) DestroyImageView(dev, v, nullptr);
    for (const VkImage i : images_) DestroyImage(dev, i, nullptr);
    for (const VkBuffer b : buffers_) DestroyBuffer(dev, b, nullptr);
    for (const VkDeviceMemory m : memory_) FreeMemory(dev, m, nullptr);
    reinterpret_cast<PFN_vkDestroyDevice>(function("vkDestroyDevice"))(dev, nullptr);
    dev = VK_NULL_HANDLE;
  }
}

VkPipelineCache Vulkan::make_cache(const std::vector<char>& data) const {
  const VkPipelineCacheCreateInfo ci = {VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO, nullptr, 0, data.size(), data.data()};
  if (!data.empty() && lacks("pipeline cache")) std::abort();
  VkPipelineCache c = VK_NULL_HANDLE;
  check(CreatePipelineCache(dev, &ci, nullptr, &c), "pipeline cache");  // the driver ignores what another version wrote
  return c;
}

namespace {

const std::string kLayoutTag = "RIFECOEF1";

fs::file_time_type written(const fs::path& file) {
  std::error_code none;
  const auto t = fs::last_write_time(file, none);
  return none ? fs::file_time_type() : t;
}

}  // namespace

// A driver may crash at what it has written itself (PowerVR DXT-48-1536, 25.1@6794074). The file beside the cache is there while the driver reads it: if it
// stays, a program has died at that, and the next one compiles anew
VkPipelineCache Vulkan::read_cache(const fs::path& file) {
  const fs::path mark = fs::path(file) += ".reading";
  std::error_code ignored;
  for (int i = 0; i < 20 && fs::exists(mark, ignored); ++i) std::this_thread::sleep_for(std::chrono::milliseconds(20));  // by another program, right now?
  if (fs::exists(mark, ignored)) fs::remove(file, ignored);
  std::vector<char> data = read_file(file).value_or(std::vector<char>());
  // Strip our footer even after a driver update. Vulkan only receives its own bytes.
  const size_t footer = layout_key_.size() + layout_.size() + kLayoutTag.size();
  if (data.size() >= footer && std::equal(kLayoutTag.rbegin(), kLayoutTag.rend(), data.rbegin())) {
    const auto key = data.end() - static_cast<ptrdiff_t>(footer);
    if (std::equal(layout_key_.begin(), layout_key_.end(), key))
      for (size_t i = 0; i < layout_.size(); ++i) {
        const char layout = key[layout_key_.size() + i];
        if (layout_[i] == '-' && (layout == 'r' || layout == 't')) layout_[i] = layout;
      }
    data.resize(data.size() - footer);
  }
  if (!data.empty()) write_file(mark, {});
  const VkPipelineCache c = make_cache(data);
  fs::remove(mark, ignored);
  return c;
}

void Vulkan::open_cache(const std::string& folder, const uint8_t* device) {
  if (!folder.empty()) {
    cache_file_ = folder + "/pipelines-" + uuid_text(device) + ".bin";
    cache_seen_ = written(fs::u8path(cache_file_));
  }
  cache_ = folder.empty() ? make_cache({}) : read_cache(fs::u8path(cache_file_));
  GetPipelineCacheData(dev, cache_, &cached_, nullptr);  // what the driver took of it
}

bool Vulkan::tiled_coefficients(bool together) {
  {
    const std::lock_guard<std::mutex> lock(cache_mutex_);
    if (layout_[together] != '-') return layout_[together] == 't';
  }
  // Compiling a trial can itself cause the compiler to save the cache.
  const bool tiled = Rates::tiled_coefficients(*this, together);
  const std::lock_guard<std::mutex> lock(cache_mutex_);
  layout_[together] = tiled ? 't' : 'r';
  layout_changed_ = true;
  return tiled;
}

// Intel's Windows driver can crash if a pipeline is created while its cache is read. Keep the file operations outside the pipeline lock.
void Vulkan::save_cache() {
  const std::lock_guard<std::mutex> lock(cache_mutex_);
  if (cache_file_.empty()) return;
  const fs::path file = fs::u8path(cache_file_);
  const auto now = written(file);
  size_t n = 0;
  std::unique_lock<std::shared_mutex> snapshot(pipelines_);
  if (GetPipelineCacheData(dev, cache_, &n, nullptr) != VK_SUCCESS || (n <= cached_ && !layout_changed_)) return;
  VkPipelineCache all = cache_;
  if (now != cache_seen_ && now != fs::file_time_type()) {  // another program has saved its kernels since: keep them
    snapshot.unlock();
    all = read_cache(file);
    snapshot.lock();
    MergePipelineCaches(dev, all, 1, &cache_);
    GetPipelineCacheData(dev, all, &n, nullptr);
  }
  std::vector<char> data(n);
  const VkResult read = GetPipelineCacheData(dev, all, &n, data.data());
  snapshot.unlock();
  if (all != cache_) DestroyPipelineCache(dev, all, nullptr);
  if (read != VK_SUCCESS) return;
  data.resize(n);
  if (layout_[0] != '-' || layout_[1] != '-') {
    data.insert(data.end(), layout_key_.begin(), layout_key_.end());
    data.insert(data.end(), layout_.begin(), layout_.end());
    data.insert(data.end(), kLayoutTag.begin(), kLayoutTag.end());
  }
  // Renamed when complete, as another program may read it; under a name of its own, as another one may write too
  std::error_code ignored;
  const fs::path part = fs::u8path(cache_file_ + '.' + std::to_string(std::random_device()()) + ".part");
  fs::create_directories(file.parent_path(), ignored);
  const bool complete = write_file(part, data);
  if (complete) fs::rename(part, file, ignored);
  if (!complete || ignored) return void(fs::remove(part, ignored));
  layout_changed_ = false;
  cached_ = n, cache_seen_ = written(file);
}

// ------------------------------------------------------------------------------------------------------------ memory

int Vulkan::memory_type(uint32_t bits, VkMemoryPropertyFlags want, VkMemoryPropertyFlags like, VkMemoryPropertyFlags avoid) const {
  for (const auto& [also, no] : {std::pair(like, avoid), std::pair(VkMemoryPropertyFlags{0}, VkMemoryPropertyFlags{0})})
    for (uint32_t i = 0; i < mem_.memoryTypeCount; ++i) {
      const VkMemoryPropertyFlags p = mem_.memoryTypes[i].propertyFlags;
      if ((bits >> i & 1) && (p & (want | also)) == (want | also) && !(p & (no | VK_MEMORY_PROPERTY_PROTECTED_BIT | VK_MEMORY_PROPERTY_LAZILY_ALLOCATED_BIT)))
        return static_cast<int>(i);
    }
  throw Failure(RIFE_FAILED, d.name + " has no memory of the needed kind");
}

VkDeviceMemory Vulkan::allocate(size_t size, uint32_t type) {
  const VkMemoryAllocateFlagsInfo flags = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO, nullptr, VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT, 0};
  const VkMemoryAllocateInfo ai = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, d.addresses ? &flags : nullptr, size, type};
  VkDeviceMemory m = VK_NULL_HANDLE;
  check(AllocateMemory(dev, &ai, nullptr, &m), std::to_string(size >> 20) + " MB of memory");
  memory_.push_back(m);
  return m;
}

Vulkan::Place Vulkan::on_gpu(const VkMemoryRequirements& r) {
  constexpr size_t kPiece = size_t{32} << 20;
#ifdef __APPLE__  // there MoltenVK puts an image over the memory of a buffer: try_images
  const bool seen = !lacks("visible memory");
#else
  constexpr bool seen = false;
#endif
  constexpr VkMemoryPropertyFlags kSeen = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT;
  const auto type = static_cast<uint32_t>(memory_type(r.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, seen ? kSeen : 0, seen ? 0 : kSeen));
  if (r.size > kPiece / 4) return {allocate(r.size, type), 0};
  auto& [free, left] = pieces_[type];
  const size_t alignment = std::max(static_cast<size_t>(r.alignment), static_cast<size_t>(limits_.bufferImageGranularity)),
               skip = (alignment - free.at % alignment) % alignment;
  if (left < skip + r.size) {
    free = {allocate(kPiece, type), 0}, left = kPiece;
  } else {
    free.at += skip, left -= skip;
  }
  const Place p = free;
  free.at += r.size, left -= r.size;
  return p;
}

VkBuffer Vulkan::make_buffer(size_t size, VkBufferUsageFlags usage, bool shared) {
  const VkExternalMemoryBufferCreateInfo external = {VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_BUFFER_CREATE_INFO, nullptr,
                                                     VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT};
  const uint32_t families[] = {family_, copies_};
  const VkSharingMode mode = d.copies_beside ? VK_SHARING_MODE_CONCURRENT : VK_SHARING_MODE_EXCLUSIVE;
  const VkBufferCreateInfo ci = {VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, shared ? &external : nullptr, 0, size, usage, mode, d.copies_beside ? 2u : 0u, families};
  VkBuffer b = VK_NULL_HANDLE;
  check(CreateBuffer(dev, &ci, nullptr, &b), "buffer");
  buffers_.push_back(b);
  return b;
}

Buf Vulkan::buffer(size_t size, bool host, bool clear) {
  constexpr VkBufferUsageFlags kCopies = VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT;
  Buf b;
  b.size = aligned(size, 256);
  const VkBufferUsageFlags pointers = d.addresses ? VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT : 0;
  b.b = make_buffer(b.size, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | pointers | kCopies);
  VkMemoryRequirements r;
  GetBufferMemoryRequirements(dev, b.b, &r);
  if (!host) {
    const Place p = on_gpu(r);
    check(BindBufferMemory(dev, b.b, p.memory, p.at), "buffer");
    const VkBufferDeviceAddressInfo ai = {VK_STRUCTURE_TYPE_BUFFER_DEVICE_ADDRESS_INFO, nullptr, b.b};
    if (d.addresses) b.address = GetBufferDeviceAddress(dev, &ai);
    if (!clear) return b;
    const VkCommandBuffer c = setup();
    CmdFillBuffer(c, b.b, 0, VK_WHOLE_SIZE, 0);
    barrier(c);
    return b;
  }
  // Every driver has coherent memory; reading it is slow where it is not cached too, as on Mali-G720
  constexpr VkMemoryPropertyFlags kMapped = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
  const VkDeviceMemory m = allocate(r.size, static_cast<uint32_t>(memory_type(r.memoryTypeBits, kMapped, VK_MEMORY_PROPERTY_HOST_CACHED_BIT)));
  check(BindBufferMemory(dev, b.b, m, 0), "buffer");
  void* p = nullptr;
  check(MapMemory(dev, m, 0, VK_WHOLE_SIZE, 0, &p), "buffer");
  b.host = static_cast<char*>(p);
  return b;
}

size_t Vulkan::tile_heap() const { return tile_type_ < 0 ? 0 : static_cast<size_t>(mem_.memoryHeaps[mem_.memoryTypes[tile_type_].heapIndex].size); }

VkDeviceMemory Vulkan::tile_block() {  // the whole on-chip memory, allocated once
  if (!tile_memory_) tile_memory_ = allocate(tile_heap(), static_cast<uint32_t>(tile_type_));
  return tile_memory_;
}

size_t Vulkan::place(const VkTileMemoryRequirementsQCOM& t, size_t& at) const {
  if (at > tile_heap() || !t.alignment) throw Failure(RIFE_FAILED, "invalid on-chip memory offset or alignment");
  const size_t from = aligned(at, t.alignment);
  if (from > tile_heap() || t.size > tile_heap() - from) throw Failure(RIFE_FAILED, "the on-chip memory is full");
  at = from + t.size;
  return from;
}

Buf Vulkan::tile_buffer(size_t size, size_t& at) {
  Buf b;
  b.size = size;
  b.b = make_buffer(size, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_TILE_MEMORY_BIT_QCOM);
  VkTileMemoryRequirementsQCOM t = {VK_STRUCTURE_TYPE_TILE_MEMORY_REQUIREMENTS_QCOM};
  VkMemoryRequirements2 r = {VK_STRUCTURE_TYPE_MEMORY_REQUIREMENTS_2, &t};
  const VkBufferMemoryRequirementsInfo2 of = {VK_STRUCTURE_TYPE_BUFFER_MEMORY_REQUIREMENTS_INFO_2, nullptr, b.b};
  GetBufferMemoryRequirements2(dev, &of, &r);
  check(BindBufferMemory(dev, b.b, tile_block(), place(t, at)), "on-chip buffer");
  return b;
}

VkImage Vulkan::make_image(int w, int h, VkFormat format, bool linear, VkImageUsageFlags usage, bool shared) {
  if (w > static_cast<int>(limits_.maxImageDimension2D) || h > static_cast<int>(limits_.maxImageDimension2D)) refuse("an image exceeds maxImageDimension2D");
  const VkExternalMemoryImageCreateInfo dma_buf = {VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO, nullptr,
                                                   VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT};
  const VkImageCreateInfo ci = {VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
                                shared ? &dma_buf : nullptr,
                                0,
                                VK_IMAGE_TYPE_2D,
                                format,
                                {static_cast<uint32_t>(w), static_cast<uint32_t>(h), 1},
                                1,
                                1,
                                VK_SAMPLE_COUNT_1_BIT,
                                linear ? VK_IMAGE_TILING_LINEAR : VK_IMAGE_TILING_OPTIMAL,
                                VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_STORAGE_BIT | usage,
                                VK_SHARING_MODE_EXCLUSIVE,
                                0,
                                nullptr,
                                VK_IMAGE_LAYOUT_UNDEFINED};
  if (!shared && !supports(ci)) refuse("the image format, tiling, usage or dimensions are not supported");
  if (linear && format != VK_FORMAT_R32G32B32A32_UINT) {
    INSTANCE(GetPhysicalDeviceFormatProperties);
    VkFormatProperties p;
    GetPhysicalDeviceFormatProperties(phys_, format, &p);
    if (!(p.linearTilingFeatures & VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT))
      refuse("it cannot filter linear images of format " + std::to_string(format));
  }
  VkImage i = VK_NULL_HANDLE;
  check(CreateImage(dev, &ci, nullptr, &i), "image of " + std::to_string(w) + " x " + std::to_string(h));
  images_.push_back(i);
  return i;
}

Img Vulkan::image(int w, int h, VkFormat format, int texel, bool linear, size_t* chip) {
  Img im;
  im.w = w, im.h = h, im.texel = texel;
  im.i = make_image(w, h, format, linear, chip ? VK_IMAGE_USAGE_TILE_MEMORY_BIT_QCOM : VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT);
  if (chip) {
    VkTileMemoryRequirementsQCOM t = {VK_STRUCTURE_TYPE_TILE_MEMORY_REQUIREMENTS_QCOM};
    VkMemoryRequirements2 r = {VK_STRUCTURE_TYPE_MEMORY_REQUIREMENTS_2, &t};
    const VkImageMemoryRequirementsInfo2 of = {VK_STRUCTURE_TYPE_IMAGE_MEMORY_REQUIREMENTS_INFO_2, nullptr, im.i};
    GetImageMemoryRequirements2(dev, &of, &r);
    check(BindImageMemory(dev, im.i, tile_block(), place(t, *chip)), "on-chip image");
  } else {
    VkMemoryRequirements r;
    GetImageMemoryRequirements(dev, im.i, &r);
    const Place p = on_gpu(r);
    check(BindImageMemory(dev, im.i, p.memory, p.at), "image");
  }
  im.v = view(im.i, format);
  ready(im.i, !chip);
  return im;
}

std::vector<Img> Vulkan::images(int w, int h, const std::vector<Texel>& texels, Buf* whole) {
  std::vector<Img> v;
  std::vector<size_t> start;  // of an image in the memory; its first texel may come later
  uint32_t types = ~0u;
  VkDeviceSize alignment = 1;
  size_t end = 0;
  for (const Texel& t : texels) {
    Img im;
    im.w = w, im.h = h, im.texel = t.bytes;
    im.i = make_image(w, h, t.format, true, VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT, sharing && shared_.m);
    const VkImageSubresource sub = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0};
    VkSubresourceLayout l;
    GetImageSubresourceLayout(dev, im.i, &sub, &l);
    VkMemoryRequirements r;
    GetImageMemoryRequirements(dev, im.i, &r);
    alignment = std::max(alignment, r.alignment);
    if (alignment > INT32_MAX) refuse("the image alignment exceeds the range of kernel indices");
    start.push_back(aligned(end, r.alignment));
    if (r.size > INT32_MAX || start.back() > INT32_MAX - r.size || l.offset > r.size || l.rowPitch > r.size)
      refuse("the linear images exceed the range of kernel indices");
    im.at = start.back() + l.offset, im.pitch = l.rowPitch, end = start.back() + r.size, types &= r.memoryTypeBits;
    if ((texels.size() == 1 && l.offset) || im.at % t.bytes || im.pitch % t.bytes || im.pitch < static_cast<size_t>(w) * t.bytes ||
        im.pitch > (end - im.at) / h)
      refuse("the offset, pitch or size of a linear image does not fit its buffer");
    if (!v.empty() && texels[v.size() - 1].format == t.format && v.back().pitch != im.pitch) refuse("images that share a row pitch have different layouts");
    v.push_back(im);
  }
  whole->size = aligned(end, 256);
  Place place{};
  if (sharing && shared_.m) {
    *whole = shared_space(whole->size, alignment, types), place = {shared_.m, whole->at};
  } else {
    whole->b = make_buffer(whole->size, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT);
    VkMemoryRequirements r;
    GetBufferMemoryRequirements(dev, whole->b, &r);
    r.size = std::max(static_cast<VkDeviceSize>(end), r.size), r.memoryTypeBits &= types;
    r.alignment = std::max(r.alignment, alignment);
    place = on_gpu(r);
    check(BindBufferMemory(dev, whole->b, place.memory, place.at), "buffer of images");
  }
  for (size_t i = 0; i < v.size(); ++i) {
    check(BindImageMemory(dev, v[i].i, place.memory, place.at + start[i]), "image");
    v[i].v = view(v[i].i, texels[i].format);
    ready(v[i].i, false);
  }
  // Zeroed through the buffer, as the kernels write them. After CmdClearColorImage an L40S (Ada, driver 580.196.11) shows the images as cleared, whatever is
  // written through the buffer
  const VkCommandBuffer c = setup();
  CmdFillBuffer(c, whole->b, 0, VK_WHOLE_SIZE, 0);
  barrier(c);
  return v;
}

#ifdef __APPLE__
// The network writes its maps through buffers and reads them through images over the same memory. A layer may give such an image memory of its own and report
// nothing, as MoltenVK does without heaps where the processor does not see the memory: every picture would be wrong. So each device shows first what an image
// has of what was written through its buffer
void Vulkan::try_images() {
  constexpr int kSide = 16;
  Buf whole;
  const Img image = images(kSide, kSide, {{VK_FORMAT_R16_SFLOAT, 2}}, &whole)[0];
  const Buf seen = buffer(kSide * kSide * 2, true);
  std::vector<uint16_t> written(whole.size / 2);
  std::iota(written.begin(), written.end(), uint16_t{1});
  upload(whole, written.data(), whole.size);
  run([&](VkCommandBuffer c) {
    copy(c, image, seen, 0, kSide);
    barrier(c);
  });
  for (int y = 0; y < kSide; ++y)
    if (std::memcmp(seen.host + static_cast<ptrdiff_t>(y) * kSide * 2, &written[(image.at + y * image.pitch) / 2], kSide * 2))
      refuse("an image over the memory of a buffer does not show what is in the buffer");
}
#endif

static constexpr VkBufferUsageFlags kSharedUsage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT;

#ifdef RIFE_HEXAGON
void Vulkan::make_dsp_timeline() {
  if (!SignalSemaphore) throw Failure(RIFE_BAD_ARGUMENT, "npu_wait=semaphore requires Vulkan timeline semaphores");
  const VkSemaphoreTypeCreateInfo type = {VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO, nullptr, VK_SEMAPHORE_TYPE_TIMELINE, 0};
  const VkSemaphoreCreateInfo ci = {VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO, &type};
  check(CreateSemaphore(dev, &ci, nullptr, &dsp_timeline_), "DSP timeline semaphore");
  semaphores_.push_back(dsp_timeline_);
}

void Vulkan::require_import() const {
  if (!memory_fd_) refuse("no VK_KHR_external_memory_fd");
  // Experimental: an undeclared handle type cannot be qualified by the extension query.
  if (!dma_buf_) return;
  INSTANCE(GetPhysicalDeviceExternalBufferProperties);
  const VkPhysicalDeviceExternalBufferInfo info = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_BUFFER_INFO, nullptr, 0, kSharedUsage,
                                                   VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT};
  VkExternalBufferProperties p = {VK_STRUCTURE_TYPE_EXTERNAL_BUFFER_PROPERTIES};
  GetPhysicalDeviceExternalBufferProperties(phys_, &info, &p);
  const VkExternalMemoryProperties& m = p.externalMemoryProperties;
  if (!(m.externalMemoryFeatures & VK_EXTERNAL_MEMORY_FEATURE_IMPORTABLE_BIT) || !(m.compatibleHandleTypes & info.handleType))
    refuse("no import for storage and transfer buffers");
  if (m.externalMemoryFeatures & VK_EXTERNAL_MEMORY_FEATURE_DEDICATED_ONLY_BIT) refuse("only dedicated buffer imports");
}

std::string Vulkan::share(int dma_buf, size_t size) {
  const auto properties = reinterpret_cast<PFN_vkGetMemoryFdPropertiesKHR>(function("vkGetMemoryFdPropertiesKHR"));
  if (!properties) refuse("no vkGetMemoryFdPropertiesKHR");
  VkMemoryFdPropertiesKHR p = {VK_STRUCTURE_TYPE_MEMORY_FD_PROPERTIES_KHR};
  check(properties(dev, VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT, dma_buf, &p), "dma-buf properties");
  const uint32_t external = p.memoryTypeBits;
  if (!external) refuse("dma-buf memoryTypeBits=0");
  VkImportMemoryFdInfoKHR fd = {VK_STRUCTURE_TYPE_IMPORT_MEMORY_FD_INFO_KHR, nullptr, VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT, -1};
  VkMemoryAllocateInfo ai = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &fd, size};
  const VkBuffer probe = make_buffer(256, kSharedUsage, true);
  VkMemoryRequirements r;
  GetBufferMemoryRequirements(dev, probe, &r);
  DestroyBuffer(dev, probe, nullptr);
  buffers_.pop_back();
  const uint32_t types = shared_memory_types(mem_, external, r.memoryTypeBits);
  char detail[128];
  std::snprintf(detail, sizeof(detail), "handle=0x%x external=0x%x buffer=0x%x usable=0x%x",
                static_cast<unsigned>(VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT), external, r.memoryTypeBits, types);
  if (!types) refuse(std::string("no shared memory type: ") + detail);
  // The original shared network binds linear images over the buffer. Adreno accepts that layout even on drivers
  // reporting VK_ERROR_FORMAT_NOT_SUPPORTED for external linear images. Keep the discrepancy visible in the diagnostic.
  bool images = true;
  {
    INSTANCE(GetPhysicalDeviceImageFormatProperties2);
    for (const VkFormat format : {VK_FORMAT_R16_SFLOAT, VK_FORMAT_R16G16B16A16_SFLOAT}) {
      const VkPhysicalDeviceExternalImageFormatInfo from = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_IMAGE_FORMAT_INFO, nullptr,
                                                            VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT};
      const VkPhysicalDeviceImageFormatInfo2 of = {
          VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_FORMAT_INFO_2,
          &from,
          format,
          VK_IMAGE_TYPE_2D,
          VK_IMAGE_TILING_LINEAR,
          VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_STORAGE_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT,
          0};
      VkExternalImageFormatProperties how = {VK_STRUCTURE_TYPE_EXTERNAL_IMAGE_FORMAT_PROPERTIES};
      VkImageFormatProperties2 all = {VK_STRUCTURE_TYPE_IMAGE_FORMAT_PROPERTIES_2, &how};
      const auto& features = how.externalMemoryProperties.externalMemoryFeatures;
      if (GetPhysicalDeviceImageFormatProperties2(phys_, &of, &all) != VK_SUCCESS || !(features & VK_EXTERNAL_MEMORY_FEATURE_IMPORTABLE_BIT) ||
          (features & VK_EXTERNAL_MEMORY_FEATURE_DEDICATED_ONLY_BIT))
        images = false;
    }
  }
  VkResult result = VK_ERROR_INVALID_EXTERNAL_HANDLE;
  for (uint32_t i = 0; i < mem_.memoryTypeCount; ++i) {
    if (!(types & (1u << i))) continue;
    ai.memoryTypeIndex = i;
    if ((fd.fd = dup(dma_buf)) < 0) refuse("cannot duplicate the dma-buf descriptor");
    result = AllocateMemory(dev, &ai, nullptr, &shared_.m);
    if (result == VK_SUCCESS) {
      memory_.push_back(shared_.m);
      shared_.size = size, shared_.used = 0, shared_.type = i;
      return std::string(detail) + " type=" + std::to_string(i) + (dma_buf_ ? "" : " undeclared") + (images ? "" : " (external linear images not advertised)");
    }
    close(fd.fd);  // only success transfers ownership
  }
  refuse(std::string("shared memory: ") + detail + " Vulkan error " + std::to_string(result));
}

void Vulkan::discard_import() {
  FreeMemory(dev, shared_.m, nullptr);
  memory_.pop_back();
  shared_ = {};
}
#endif

Buf Vulkan::shared_space(size_t size, size_t alignment, uint32_t types, const size_t* offset) {
  Buf b;
  b.size = size;
#ifdef RIFE_HEXAGON
  if (staged()) {
    const size_t at = aligned(shared_.used, alignment);
    if (at > shared_.size || size > shared_.size - at) refuse("not enough rpcmem");
    b = buffer(size, true);
    b.at = at;
    shared_.used = at + size;
    return b;
  }
#endif
  b.b = make_buffer(size, kSharedUsage, true);
  VkMemoryRequirements r;
  GetBufferMemoryRequirements(dev, b.b, &r);
  if (!((r.memoryTypeBits & types) >> shared_.type & 1)) refuse("the shared memory has the wrong type for a buffer or image");
  b.at = offset ? *offset : aligned(shared_.used, std::max(alignment, static_cast<size_t>(r.alignment)));
  if (b.at % r.alignment) refuse("the offset of a shared word does not meet the driver's buffer alignment");
  if (b.at > shared_.size || r.size > shared_.size - b.at) throw Failure(RIFE_FAILED, "the shared memory is too small");
  if (!offset) shared_.used = b.at + r.size;
  check(BindBufferMemory(dev, b.b, shared_.m, b.at), "shared buffer");
  return b;
}

Buf Vulkan::shared_view(size_t at, size_t size) { return shared_space(size, 1, ~0u, &at); }
Buf Vulkan::shared_buffer(size_t size) { return shared_space(aligned(size, 256), 256, ~0u); }

VkImageView Vulkan::view(VkImage i, VkFormat format) {
  const VkImageViewCreateInfo vi = {VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, nullptr, 0, i, VK_IMAGE_VIEW_TYPE_2D, format, {}, kWhole};
  VkImageView v = VK_NULL_HANDLE;
  check(CreateImageView(dev, &vi, nullptr, &v), "image");
  views_.push_back(v);
  return v;
}

void Vulkan::ready(VkImage i, bool clear) {  // brings it to the layout of the kernels
  const VkCommandBuffer c = setup();
  const VkImageMemoryBarrier b = {VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
                                  nullptr,
                                  0,
                                  VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT,
                                  VK_IMAGE_LAYOUT_UNDEFINED,
                                  VK_IMAGE_LAYOUT_GENERAL,
                                  VK_QUEUE_FAMILY_IGNORED,
                                  VK_QUEUE_FAMILY_IGNORED,
                                  i,
                                  kWhole};
  const auto from = serial(d) ? VK_PIPELINE_STAGE_ALL_COMMANDS_BIT : VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT;
  CmdPipelineBarrier(c, from, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 0, nullptr, 0, nullptr, 1, &b);
  const VkClearColorValue zero = {};
  if (clear) CmdClearColorImage(c, i, VK_IMAGE_LAYOUT_GENERAL, &zero, 1, &kWhole);
  barrier(c);
}

void Vulkan::require_buffer(VkBufferUsageFlags usage, VkExternalMemoryHandleTypeFlagBits kind, VkExternalMemoryFeatureFlagBits direction) const {
  INSTANCE(GetPhysicalDeviceExternalBufferProperties);
  const VkPhysicalDeviceExternalBufferInfo info = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_BUFFER_INFO, nullptr, 0, usage, kind};
  VkExternalBufferProperties p = {VK_STRUCTURE_TYPE_EXTERNAL_BUFFER_PROPERTIES};
  GetPhysicalDeviceExternalBufferProperties(phys_, &info, &p);
  const auto& m = p.externalMemoryProperties;
  if (!(m.compatibleHandleTypes & kind) || !(m.externalMemoryFeatures & direction)) refuse("it cannot share buffers of this usage and handle type");
  if (m.externalMemoryFeatures & VK_EXTERNAL_MEMORY_FEATURE_DEDICATED_ONLY_BIT) refuse("shared buffers require dedicated allocations on this driver");
}

bool Vulkan::supports(const VkImageCreateInfo& image, VkExternalMemoryHandleTypeFlagBits from) const {
  INSTANCE(GetPhysicalDeviceImageFormatProperties2);
  const VkPhysicalDeviceExternalImageFormatInfo external = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_IMAGE_FORMAT_INFO, nullptr, from};
  const VkPhysicalDeviceImageFormatInfo2 of = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_FORMAT_INFO_2,
                                               from != 0 ? &external : nullptr,
                                               image.format,
                                               image.imageType,
                                               image.tiling,
                                               image.usage,
                                               image.flags};
  VkExternalImageFormatProperties how = {VK_STRUCTURE_TYPE_EXTERNAL_IMAGE_FORMAT_PROPERTIES};
  VkImageFormatProperties2 all = {VK_STRUCTURE_TYPE_IMAGE_FORMAT_PROPERTIES_2, from != 0 ? &how : nullptr};
  const VkImageFormatProperties& p = all.imageFormatProperties;
  return GetPhysicalDeviceImageFormatProperties2(phys_, &of, &all) == VK_SUCCESS && image.extent.width <= p.maxExtent.width &&
         image.extent.height <= p.maxExtent.height && (p.sampleCounts & image.samples) &&
         (from == 0 || (how.externalMemoryProperties.externalMemoryFeatures & VK_EXTERNAL_MEMORY_FEATURE_IMPORTABLE_BIT));
}

bool Vulkan::writes(VkFormat format) const {
  INSTANCE(GetPhysicalDeviceFormatProperties2);
  VkFormatProperties3 extended = {VK_STRUCTURE_TYPE_FORMAT_PROPERTIES_3};
  VkFormatProperties2 p = {VK_STRUCTURE_TYPE_FORMAT_PROPERTIES_2, flags2_ ? &extended : nullptr};
  GetPhysicalDeviceFormatProperties2(phys_, format, &p);
  if (!(p.formatProperties.optimalTilingFeatures & VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT)) return false;
  if (flags2_) return extended.optimalTilingFeatures & VK_FORMAT_FEATURE_2_STORAGE_WRITE_WITHOUT_FORMAT_BIT;
  // Of the plane formats in shared.cpp only BGRA is outside the list for the device-wide feature.
  return write_without_format_ && format != VK_FORMAT_B8G8R8A8_UNORM;
}

bool Vulkan::filters(VkFormat format, SamplerKind kind) const {
  INSTANCE(GetPhysicalDeviceFormatProperties);
  VkFormatProperties p;
  GetPhysicalDeviceFormatProperties(phys_, format, &p);
  const VkFormatFeatureFlags needed = kind == CUBIC ? VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_CUBIC_BIT_EXT : VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT;
  return (kind != CUBIC || d.cubic) && (p.optimalTilingFeatures & needed) == needed;
}

VkSampler Vulkan::sampler(SamplerKind kind) {
  VkSampler& s = samplers_[kind];
  if (s) return s;
  VkSamplerCreateInfo ci = {VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO};
  ci.magFilter = ci.minFilter = kind == CUBIC ? VK_FILTER_CUBIC_EXT : kind == LINEAR ? VK_FILTER_LINEAR : VK_FILTER_NEAREST;
  ci.addressModeU = ci.addressModeV = ci.addressModeW =
      kind == NEAREST_BORDER ? VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER : VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
  ci.maxAnisotropy = 1;
  ci.borderColor = VK_BORDER_COLOR_FLOAT_TRANSPARENT_BLACK;
  ci.unnormalizedCoordinates = kind != CUBIC;
  check(CreateSampler(dev, &ci, nullptr, &s), "sampler");
  return s;
}

void Vulkan::copy(VkCommandBuffer c, const Buf& from, const Buf& to, size_t bytes) const {
  const VkBufferCopy all = {0, 0, bytes};
  CmdCopyBuffer(c, from.b, to.b, 1, &all);
  if (serial(d)) barrier(c);
}

bool Vulkan::on_gpu(const void*, ptrdiff_t) const { return false; }
void Vulkan::copy_in(VkCommandBuffer, const void*, ptrdiff_t, const Img&) const {}
void Vulkan::copy_in(VkCommandBuffer, const void*, ptrdiff_t, const Buf&, size_t, size_t, int) const {}
void Vulkan::copy_out(VkCommandBuffer, const Buf&, size_t, size_t, void*, ptrdiff_t, size_t, int) const {}

void Vulkan::copy(VkCommandBuffer c, const Buf& from, size_t at, const Img& to) const {
  const VkBufferImageCopy all = {at, 0, 0, {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1}, {0, 0, 0}, {static_cast<uint32_t>(to.w), static_cast<uint32_t>(to.h), 1}};
  CmdCopyBufferToImage(c, from.b, to.i, VK_IMAGE_LAYOUT_GENERAL, 1, &all);
  if (serial(d)) barrier(c);
}

void Vulkan::copy(VkCommandBuffer c, const Img& from, const Buf& to, size_t at, int row) const {
  const VkBufferImageCopy r = {
      at, static_cast<uint32_t>(row), 0, {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1}, {}, {static_cast<uint32_t>(from.w), static_cast<uint32_t>(from.h), 1}};
  CmdCopyImageToBuffer(c, from.i, VK_IMAGE_LAYOUT_GENERAL, to.b, 1, &r);
  if (serial(d)) barrier(c);
}

void Vulkan::upload(const Buf& b, const void* data, size_t bytes) {
  setup();
  if (staged_ + bytes > stage_.size) {
    send_setup();
    setup();  // waits until the memory has been read
    if (bytes > stage_.size) stage_ = buffer(std::max(bytes, size_t{16} << 20), true);
  }
  const VkCommandBuffer c = setup();
  std::memcpy(stage_.host + staged_, data, bytes);
  const VkBufferCopy r = {staged_, 0, bytes};
  CmdCopyBuffer(c, stage_.b, b.b, 1, &r);
  barrier(c);
  staged_ += aligned(bytes, 256);
}

void Vulkan::download(const Buf& b, void* data, size_t bytes) {
  const Buf to = buffer(bytes, true);
  run([&](VkCommandBuffer c) {
    const VkBufferCopy r = {0, 0, bytes};
    CmdCopyBuffer(c, b.b, to.b, 1, &r);
  });
  std::memcpy(data, to.host, bytes);
}

// ------------------------------------------------------------------------------------------------------------ kernels

void Vulkan::add_descriptor_pool() {
  constexpr uint32_t kSets = 1024;
  const VkDescriptorPoolSize sizes[] = {{VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 4 * kSets},
                                        {VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 6 * kSets},
                                        {VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, 2 * kSets},
                                        {VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, kSets}};
  const VkDescriptorPoolCreateInfo ci = {VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, nullptr, 0, kSets, 4, sizes};
  VkDescriptorPool p = VK_NULL_HANDLE;
  check(CreateDescriptorPool(dev, &ci, nullptr, &p), "descriptor pool");
  sets_.push_back(p);
}

Launch Vulkan::launch(const Kernel& given, const std::string& role, const std::vector<Bind>& binds, const std::vector<char>& args, uint32_t gx, uint32_t gy,
                      uint32_t gz) {
  Kernel kernel = given;
  std::array<uint32_t, 3> groups = {gx, gy, gz};
  if (instruments.change) instruments.change(kernel, groups, binds, args);
  const std::string key = kernel.key();
  auto it = pipes_.find(key);
  if (it == pipes_.end()) {
    it = pipes_.emplace(key, Pipe{}).first;
    Pipe& p = it->second;
    try {
      lay_out(p, kernel, binds, args.size());
    } catch (...) {
      pipes_.erase(it);
      throw;
    }
    const VkPipelineCreateFlags watched = (instruments.statistics ? VK_PIPELINE_CREATE_CAPTURE_STATISTICS_BIT_KHR : 0) |
                                          (instruments.statistics && instruments.code ? VK_PIPELINE_CREATE_CAPTURE_INTERNAL_REPRESENTATIONS_BIT_KHR : 0) |
                                          (instruments.unoptimized ? VK_PIPELINE_CREATE_DISABLE_OPTIMIZATION_BIT : 0);
    p.compiled = compiler_->add([this, &p, kernel, watched] { compile(p, kernel, watched); }, !behind);
  } else if (!behind) {
    hurry(it->second);
  }
  Launch l{kernel, role, &it->second, VK_NULL_HANDLE, args, {groups[0], groups[1], groups[2]}};
  VkResult done = VK_ERROR_OUT_OF_POOL_MEMORY;
  for (int attempt = 0; attempt < 2 && (done == VK_ERROR_OUT_OF_POOL_MEMORY || done == VK_ERROR_FRAGMENTED_POOL); ++attempt) {
    if (attempt || sets_.empty()) add_descriptor_pool();
    const VkDescriptorSetAllocateInfo ai = {VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, nullptr, sets_.back(), 1, &it->second.set};
    done = AllocateDescriptorSets(dev, &ai, &l.set);
  }
  check(done, "descriptor set");
  bind(l, binds);
  return l;
}

void Vulkan::bind(const Launch& l, const std::vector<Bind>& binds) const {
  std::vector<VkWriteDescriptorSet> w;
  for (const Bind& b : binds) {
    if (b.buffer.buffer) {
      const bool uniform = b.type == VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER;
      if (b.buffer.offset % (uniform ? limits_.minUniformBufferOffsetAlignment : limits_.minStorageBufferOffsetAlignment))
        refuse(l.kernel.name + " has a misaligned buffer offset");
      if (!b.buffer.range || b.buffer.range > (uniform ? limits_.maxUniformBufferRange : limits_.maxStorageBufferRange))
        refuse(l.kernel.name + " has a buffer outside the driver's range");
    }
    w.push_back({VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, nullptr, l.set, static_cast<uint32_t>(w.size()), 0, 1, b.type, &b.image, &b.buffer, nullptr});
  }
  UpdateDescriptorSets(dev, static_cast<uint32_t>(w.size()), w.data(), 0, nullptr);
}

namespace {

// The kernel as the driver gets it. Slang names the constants that hold the size of a group (LocalSizeId), for which a driver needs maintenance4: here their
// values take that place. Slang declares uniform access even for 8- and 16-bit values used only in storage buffers. Ask only for storage access,
// all that some drivers have (Adreno). And Float16 for the type alone, also where nothing is computed with it
// (without `fp16`). It has no word for values that become fp16 by rounding to the nearest one (`round`)
std::vector<uint32_t> adapted(const Spirv& kernel, const std::vector<int>& constants, bool fp16, bool round, uint32_t* group, uint64_t& shared) {
  constexpr uint32_t kHeader = 5, kExtension = 10, kEntryPoint = 15, kExecutionMode = 16, kCapability = 17, kConstant = 43, kSpecConstant = 50, kDecorate = 71,
                     kExecutionModeId = 331, kSpecId = 1, kLocalSize = 17, kLocalSizeId = 38, kRoundingModeRTE = 4467, kMode = 4462, kSpirv14 = 0x10400,
                     kShader = 1, kFloat16 = 9, kStorage16 = 4433, kUniformAndStorage16 = 4434, kStorage8 = 4448, kUniformAndStorage8 = 4449;
  constexpr uint32_t kInt = 21, kFloat = 22, kVector = 23, kArray = 28, kPointer = 32, kVariable = 59, kWorkgroup = 4;
  const uint32_t* const from = kernel.all().data() + kernel.at;
  std::vector<uint32_t> code(from, from + kernel.words);
  size_t capabilities = kHeader, entry = 0, size = 0;  // behind the capabilities; the entry point; the size of a group
  std::map<uint32_t, uint32_t> number;                 // of a specialization constant
  std::vector<uint64_t> value(code[3]);                // indexed by SPIR-V id: value of a constant or bytes of a type
  for (size_t i = kHeader; i < code.size() && code[i] >> 16; i += code[i] >> 16) {
    const uint32_t* const at = &code[i];
    const uint32_t kind = *at & 0xffff;
    if (kind == kCapability) {
      capabilities = i + 2;
      if (at[1] == kUniformAndStorage8) code[i + 1] = kStorage8;
      if (at[1] == kUniformAndStorage16) code[i + 1] = kStorage16;
      if (at[1] == kFloat16 && !fp16) code[i + 1] = kShader;  // which it has already
    }
    if (kind == kEntryPoint) entry = i;
    if ((kind == kExecutionModeId && at[2] == kLocalSizeId) || (kind == kExecutionMode && at[2] == kLocalSize)) size = i;
    if (kind == kDecorate && at[2] == kSpecId) number[at[1]] = at[3];
    if (kind == kConstant || kind == kSpecConstant) {
      const auto n = number.find(at[2]);
      value[at[2]] = n != number.end() && n->second < constants.size() ? static_cast<uint32_t>(constants[n->second]) : at[3];
    }
    // Group memory in these kernels consists of scalars, vectors and arrays of them, sometimes sized by a specialization constant.
    if (kind == kInt || kind == kFloat) value[at[1]] = at[2] / 8;
    if (kind == kVector) value[at[1]] = value[at[2]] * at[3];
    if (kind == kArray && value[at[3]] && value[at[2]] <= UINT32_MAX / value[at[3]]) value[at[1]] = value[at[2]] * value[at[3]];
    if (kind == kPointer && at[2] == kWorkgroup) value[at[1]] = value[at[3]];
    if (kind == kVariable && at[3] == kWorkgroup) {
      if (!value[at[1]]) throw Failure(RIFE_FAILED, "unknown type in group memory");
      shared += value[at[1]];
    }
  }
  if (!size) throw Failure(RIFE_FAILED, "no work-group size in the kernel");
  if (code[size + 2] == kLocalSizeId) {
    code[size] = 6 << 16 | kExecutionMode, code[size + 2] = kLocalSize;
    for (size_t i = size + 3; i < size + 6; ++i) code[i] = static_cast<uint32_t>(value[code[i]]);
  }
  std::copy_n(&code[size + 3], 3, group);
  if (!round) return code;
  const auto put = [&](size_t before, std::initializer_list<uint32_t> words) { code.insert(code.begin() + static_cast<ptrdiff_t>(before), words); };
  put(entry + (code[entry] >> 16), {4 << 16 | kExecutionMode, code[entry + 2], kMode, 16});
  if (code[1] < kSpirv14)
    put(capabilities, {7 << 16 | kExtension, 0x5f565053, 0x5f52484b, 0x616f6c66, 0x6f635f74, 0x6f72746e, 0x736c});  // "SPV_KHR_float_controls"
  put(capabilities, {2 << 16 | kCapability, kRoundingModeRTE});
  return code;
}

}  // namespace

const Spirv& Vulkan::code_of(const std::string& kernel) const {
  const std::lock_guard<std::mutex> held(kernels_lock_);
  auto it = d.fp16 ? kernels_.end() : kernels_.find(kernel + "_fp32_only");  // those without another one do not compute with 16 bits
  if (it == kernels_.end()) it = kernels_.find(kernel);
  if (it == kernels_.end()) throw Failure(RIFE_FAILED, "there is no kernel " + kernel);
  return it->second;
}

void Vulkan::lay_out(Pipe& p, const Kernel& kernel, const std::vector<Bind>& binds, size_t args) {
  code_of(kernel.name);  // or an error
  if (args > limits_.maxPushConstantsSize) refuse(kernel.name + " exceeds maxPushConstantsSize");
  const auto count = [&](VkDescriptorType t) { return std::count_if(binds.begin(), binds.end(), [t](const Bind& x) { return x.type == t; }); };
  const auto sampled = count(VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER);
  if (binds.size() > limits_.maxPerStageResources ||
      sampled > std::min({limits_.maxPerStageDescriptorSamplers, limits_.maxDescriptorSetSamplers, limits_.maxPerStageDescriptorSampledImages,
                          limits_.maxDescriptorSetSampledImages}) ||
      count(VK_DESCRIPTOR_TYPE_STORAGE_IMAGE) > std::min(limits_.maxPerStageDescriptorStorageImages, limits_.maxDescriptorSetStorageImages) ||
      count(VK_DESCRIPTOR_TYPE_STORAGE_BUFFER) > std::min(limits_.maxPerStageDescriptorStorageBuffers, limits_.maxDescriptorSetStorageBuffers) ||
      count(VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER) > std::min(limits_.maxPerStageDescriptorUniformBuffers, limits_.maxDescriptorSetUniformBuffers))
    refuse(kernel.name + " needs more descriptors than the driver allows");
  std::vector<VkDescriptorSetLayoutBinding> b;
  for (const Bind& x : binds) b.push_back({static_cast<uint32_t>(b.size()), x.type, 1, VK_SHADER_STAGE_COMPUTE_BIT, x.is_fixed ? &x.image.sampler : nullptr});
  const VkDescriptorSetLayoutCreateInfo si = {VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, nullptr, 0, static_cast<uint32_t>(b.size()), b.data()};
  check(CreateDescriptorSetLayout(dev, &si, nullptr, &p.set), kernel.name);
  const VkPushConstantRange r = {VK_SHADER_STAGE_COMPUTE_BIT, 0, static_cast<uint32_t>(args)};
  const VkPipelineLayoutCreateInfo li = {VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, nullptr, 0, 1, &p.set, args ? 1u : 0u, &r};
  const VkResult done = CreatePipelineLayout(dev, &li, nullptr, &p.layout);
  if (done == VK_SUCCESS) return;
  DestroyDescriptorSetLayout(dev, p.set, nullptr);
  check(done, kernel.name);
}

// On a thread of the compiler, several at once: Vulkan lets them share the cache
void Vulkan::compile(Pipe& p, const Kernel& kernel, VkPipelineCreateFlags watched) const {
  uint32_t group[3];
  uint64_t shared = 0;
  const std::vector<uint32_t> code = adapted(code_of(kernel.name), kernel.constants, d.fp16, d.asks_to_round, group, shared);
  if (shared > limits_.maxComputeSharedMemorySize) refuse(kernel.name + " exceeds maxComputeSharedMemorySize");
  uint64_t count = 1;
  for (int i = 0; i < 3; ++i) {
    if (!group[i] || group[i] > limits_.maxComputeWorkGroupSize[i]) refuse(kernel.name + " exceeds maxComputeWorkGroupSize");
    count *= group[i];
  }
  if (count > limits_.maxComputeWorkGroupInvocations) refuse(kernel.name + " exceeds maxComputeWorkGroupInvocations");
  const bool fits = count <= static_cast<uint64_t>(d.pixel_lanes) * d.most_waves;
  const int lanes = kernel.lanes ? kernel.lanes : instruments.lanes ? instruments.lanes : fits ? d.pixel_lanes : 0;
  const bool sized = lanes && (d.matrix || d.sets_lanes || instruments.lanes || (instruments.sized && kernel.lanes));
  if (sized && (lanes < d.least_lanes || lanes > d.most_lanes || (lanes & (lanes - 1)) || count > static_cast<uint64_t>(lanes) * d.most_waves))
    refuse(kernel.name + " needs an unsupported subgroup size or count");
  if (d.matrix && kernel.lanes && group[0] % kernel.lanes) refuse(kernel.name + " needs full subgroups along x");
  const VkShaderModuleCreateInfo mi = {VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, nullptr, 0, code.size() * 4, code.data()};
  const std::string what = "compiling the kernel " + kernel.key();
  VkShaderModule m = VK_NULL_HANDLE;
  check(CreateShaderModule(dev, &mi, nullptr, &m), what);
  std::vector<VkSpecializationMapEntry> entries;
  for (uint32_t i = 0; i < kernel.constants.size(); ++i) entries.push_back({i, i * 4, 4});
  const VkSpecializationInfo constants = {static_cast<uint32_t>(entries.size()), entries.data(), entries.size() * 4, kernel.constants.data()};
  const VkPipelineShaderStageRequiredSubgroupSizeCreateInfo wave = {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_REQUIRED_SUBGROUP_SIZE_CREATE_INFO, nullptr,
                                                                    static_cast<uint32_t>(lanes)};
  const VkPipelineShaderStageCreateFlags full = d.matrix && kernel.lanes ? VK_PIPELINE_SHADER_STAGE_CREATE_REQUIRE_FULL_SUBGROUPS_BIT : 0;
  const VkPipelineShaderStageCreateInfo stage = {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,
                                                 sized ? &wave : nullptr,
                                                 full,
                                                 VK_SHADER_STAGE_COMPUTE_BIT,
                                                 m,
                                                 "main",
                                                 entries.empty() ? nullptr : &constants};
  const VkComputePipelineCreateInfo ci = {VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO, nullptr, watched, stage, p.layout, VK_NULL_HANDLE, 0};
  if (instruments.watch) instruments.watch(kernel.key(), -1);
  const auto start = std::chrono::steady_clock::now();
  std::shared_lock<std::shared_mutex> creating(pipelines_);
  const VkResult done = CreateComputePipelines(dev, cache_, 1, &ci, nullptr, &p.p);
  creating.unlock();
  if (instruments.watch) instruments.watch(kernel.key(), std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count());
  DestroyShaderModule(dev, m, nullptr);
  check(done, what);
}

void Vulkan::hurry(const Pipe& p) const { compiler_->hurry(p.compiled); }
int Vulkan::stop() const { return compiler_->stop(); }

const std::map<std::string, Pipe>& Vulkan::pipelines() const {
  for (const auto& [key, p] : pipes_) compiler_->wait(p.compiled);
  return pipes_;
}

// ------------------------------------------------------------------------------------------------------------ running

void Vulkan::barrier(VkCommandBuffer c) const {
  if (serial(d)) {
    // Cover transfers and the alias between sampled images and buffers, including the first use after setup.
    constexpr VkPipelineStageFlags kStages = VK_PIPELINE_STAGE_ALL_COMMANDS_BIT | VK_PIPELINE_STAGE_HOST_BIT;
    constexpr VkAccessFlags kAccess = VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT;
    const VkMemoryBarrier b = {VK_STRUCTURE_TYPE_MEMORY_BARRIER, nullptr, kAccess, kAccess};
    CmdPipelineBarrier(c, kStages, kStages, 0, 1, &b, 0, nullptr, 0, nullptr);
    return;
  }
  constexpr VkAccessFlags kAll = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_UNIFORM_READ_BIT | VK_ACCESS_TRANSFER_READ_BIT |
                                 VK_ACCESS_TRANSFER_WRITE_BIT | VK_ACCESS_HOST_READ_BIT | VK_ACCESS_HOST_WRITE_BIT;
  constexpr VkPipelineStageFlags kStages = VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT | VK_PIPELINE_STAGE_HOST_BIT;
  const VkMemoryBarrier b = {VK_STRUCTURE_TYPE_MEMORY_BARRIER, nullptr, kAll, kAll};
  CmdPipelineBarrier(c, kStages, kStages, 0, 1, &b, 0, nullptr, 0, nullptr);
}

void Vulkan::record(VkCommandBuffer c, const Launch& l) const {
#ifdef RIFE_HEXAGON
  if (l.event) {
    const VkMemoryBarrier b = {VK_STRUCTURE_TYPE_MEMORY_BARRIER, nullptr, VK_ACCESS_HOST_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT};
    CmdWaitEvents(c, 1, &l.event, VK_PIPELINE_STAGE_HOST_BIT, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, 1, &b, 0, nullptr, 0, nullptr);
  }
  if (l.word.b) {
    barrier(c);
    CmdFillBuffer(c, l.word.b, 0, 4, l.value);
    barrier(c);
  }
  if (l.bytes) {
    barrier(c);
    const VkBufferCopy all = {0, 0, l.bytes};
    CmdCopyBuffer(c, l.from, l.to, 1, &all);
    barrier(c);
  }
#endif
  if (l.pipe) dispatch(c, l);
}

void Vulkan::dispatch(VkCommandBuffer c, const Launch& l) const {
  // The rows of an output launch are set after the pipeline and descriptors have been made.
  for (int i = 0; i < 3; ++i)
    if (l.groups[i] > limits_.maxComputeWorkGroupCount[i]) refuse(l.kernel.name + " exceeds maxComputeWorkGroupCount");
  compiler_->wait(l.pipe->compiled);
  CmdBindPipeline(c, VK_PIPELINE_BIND_POINT_COMPUTE, l.pipe->p);
  CmdBindDescriptorSets(c, VK_PIPELINE_BIND_POINT_COMPUTE, l.pipe->layout, 0, 1, &l.set, 0, nullptr);
  if (!l.args.empty()) CmdPushConstants(c, l.pipe->layout, VK_SHADER_STAGE_COMPUTE_BIT, 0, static_cast<uint32_t>(l.args.size()), l.args.data());
  CmdDispatch(c, l.groups[0], l.groups[1], l.groups[2]);
  if (serial(d)) return barrier(c);
  if (l.parallel) return;
  const VkMemoryBarrier b = {VK_STRUCTURE_TYPE_MEMORY_BARRIER, nullptr, VK_ACCESS_SHADER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT};
  CmdPipelineBarrier(c, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, 0, 1, &b, 0, nullptr, 0, nullptr);
}

VkCommandBuffer Vulkan::commands() {
  const VkCommandBufferAllocateInfo ai = {VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, nullptr, pool_, VK_COMMAND_BUFFER_LEVEL_PRIMARY, 1};
  VkCommandBuffer c = VK_NULL_HANDLE;
  check(AllocateCommandBuffers(dev, &ai, &c), "command buffer");
  return c;
}

void Vulkan::begin(VkCommandBuffer c, bool once) const {
  if (failed_) refuse("an earlier submission failed");
  const VkCommandBufferUsageFlags use = once ? VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT : 0;
  const VkCommandBufferBeginInfo bi = {VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, nullptr, use, nullptr};
  check(BeginCommandBuffer(c, &bi), "command buffer");
  if (!tile_memory_) return;
  const VkTileMemoryBindInfoQCOM t = {VK_STRUCTURE_TYPE_TILE_MEMORY_BIND_INFO_QCOM, nullptr, tile_memory_};
  CmdBindTileMemoryQCOM(c, &t);
}

VkFence Vulkan::fence() {
  const VkFenceCreateInfo ci = {VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
  VkFence x = VK_NULL_HANDLE;
  check(CreateFence(dev, &ci, nullptr, &x), "fence");
  fences_.push_back(x);
  return x;
}

VkQueryPool Vulkan::timestamps(uint32_t n) {
  const VkQueryPoolCreateInfo ci = {VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO, nullptr, 0, VK_QUERY_TYPE_TIMESTAMP, n, 0};
  VkQueryPool q = VK_NULL_HANDLE;
  check(CreateQueryPool(dev, &ci, nullptr, &q), "timestamps");
  queries_.push_back(q);
  return q;
}

void Vulkan::forget(VkCommandBuffer c, VkQueryPool pool, uint32_t n) const { CmdResetQueryPool(c, pool, 0, n); }
void Vulkan::stamp(VkCommandBuffer c, VkQueryPool pool, uint32_t i) const { CmdWriteTimestamp(c, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, pool, i); }
std::vector<uint64_t> Vulkan::ticks(VkQueryPool pool, uint32_t n) const {
  std::vector<uint64_t> t(n);
  check(GetQueryPoolResults(dev, pool, 0, n, t.size() * 8, t.data(), 8, VK_QUERY_RESULT_64_BIT), "timestamps after the GPU fence");
  // The stamps are in submission order. Extend a wrapping counter before anyone subtracts two of them.
  if (timestamp_bits_ < 64) {
    const uint64_t mask = (uint64_t{1} << timestamp_bits_) - 1;
    for (size_t i = 1; i < t.size(); ++i) t[i] = t[i - 1] + ((t[i] - t[i - 1]) & mask);
  }
  return t;
}

void Vulkan::end(VkCommandBuffer c) const { check(EndCommandBuffer(c), "command buffer"); }

void Vulkan::enqueue(VkCommandBuffer c, VkFence done) { send(kCompute, c, {}, VK_NULL_HANDLE, done); }

void Vulkan::send(Lane lane, VkCommandBuffer c, const std::vector<VkSemaphore>& after, VkSemaphore then, VkFence done) {
  // At most two uploads. Nothing may allocate between the compute and download submissions.
  constexpr VkPipelineStageFlags stages[] = {VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT};
  if (after.size() > 2) refuse("more than two uploads in a submission");
  const VkSubmitInfo si = {
      VK_STRUCTURE_TYPE_SUBMIT_INFO, nullptr, static_cast<uint32_t>(after.size()), after.data(), stages, c ? 1u : 0u, &c, then ? 1u : 0u, &then};
  const std::lock_guard<std::mutex> lock(queue_mutex_);
  if (failed_) refuse("an earlier submission failed");
  const VkResult result = QueueSubmit(lane == kCompute ? queue_ : beside_[lane - kIn], 1, &si, done);
  if (result != VK_SUCCESS) failed(result, "starting work on the GPU");
}

VkResult Vulkan::wait_for_device() const {
  while (lacks("signal")) std::this_thread::sleep_for(std::chrono::seconds(1));  // tests: a GPU that hangs
  return DeviceWaitIdle(dev);
}

VkResult Vulkan::idle() const {
  const std::lock_guard<std::mutex> lock(queue_mutex_);
  return hung_ ? VK_TIMEOUT : wait_for_device();
}

// With queue_mutex_. Earlier submissions may still use the job even when the one with its fence failed.
// No further work can rely on the state of the binary semaphores or the contents of the slots.
void Vulkan::failed(VkResult result, const char* what) const {
  failed_ = true;
  if (result == VK_TIMEOUT) hung_ = true;
  if (!hung_) wait_for_device();
  check(result, what);
}

VkSemaphore Vulkan::semaphore() {
  const VkSemaphoreCreateInfo ci = {VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO};
  VkSemaphore s = VK_NULL_HANDLE;
  check(CreateSemaphore(dev, &ci, nullptr, &s), "semaphore");
  semaphores_.push_back(s);
  return s;
}

VkCommandBuffer Vulkan::copying(const Buf& from, const Buf& to, size_t bytes) {
  if (!copies_pool_) {
    const VkCommandPoolCreateInfo pi = {VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, nullptr, VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, copies_};
    check(CreateCommandPool(dev, &pi, nullptr, &copies_pool_), "command pool");
  }
  const VkCommandBufferAllocateInfo ai = {VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, nullptr, copies_pool_, VK_COMMAND_BUFFER_LEVEL_PRIMARY, 1};
  VkCommandBuffer c = VK_NULL_HANDLE;
  check(AllocateCommandBuffers(dev, &ai, &c), "command buffer");
  begin(c, false);
  copy(c, from, to, bytes);
  const VkMemoryBarrier b = {VK_STRUCTURE_TYPE_MEMORY_BARRIER, nullptr, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_HOST_READ_BIT};
  CmdPipelineBarrier(c, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0, 1, &b, 0, nullptr, 0, nullptr);
  end(c);
  return c;
}

void Vulkan::submit(VkCommandBuffer c, VkFence done) {
  send_setup();
  enqueue(c, done);
}

VkCommandBuffer Vulkan::setup() {
  if (setup_state_ == kRecording) return setup_;
  if (!setup_) setup_ = commands(), setup_done_ = fence();
  if (setup_state_ == kSent) wait(setup_done_);
  setup_state_ = kIdle;
  begin(setup_);
  if (serial(d)) barrier(setup_);
  setup_state_ = kRecording, staged_ = 0;
  return setup_;
}

void Vulkan::send_setup() {
  if (setup_state_ != kRecording) return;
  setup_state_ = kIdle;
  end(setup_);
  enqueue(setup_, setup_done_);
  setup_state_ = kSent;
}

void Vulkan::wait(VkFence done) const {
  constexpr uint64_t kMinute = 60'000'000'000;
  const VkResult waited = hung_ || lacks("signal") ? VK_TIMEOUT : WaitForFences(dev, 1, &done, VK_TRUE, 10 * kMinute);
  const VkResult result = waited == VK_SUCCESS ? ResetFences(dev, 1, &done) : waited;
  if (result != VK_SUCCESS) {
    const std::lock_guard<std::mutex> lock(queue_mutex_);
    failed(result, waited == VK_SUCCESS ? "fence" : "work on the GPU");
  }
}

void Vulkan::run(const std::function<void(VkCommandBuffer)>& f, const std::function<void()>& meanwhile) {
  if (!own_) own_ = commands(), own_done_ = fence();
  VkCommandBuffer c = own_;
#ifdef RIFE_HEXAGON
  dsp_waits_.clear();
  if (dsp_pieces_.empty()) dsp_pieces_.push_back(c);
#endif
  begin(c);
  barrier(c);
  f(c);
#ifdef RIFE_HEXAGON
  c = dsp_pieces_[dsp_waits_.size()];
#endif
  barrier(c);
  end(c);
#ifdef RIFE_HEXAGON
  if (!dsp_waits_.empty())
    send_dsp(dsp_pieces_, dsp_waits_, own_done_);
  else
#endif
    submit(c, own_done_);
  try {
    if (meanwhile) meanwhile();
  } catch (...) {
#ifdef RIFE_HEXAGON
    drain_dsp();
#endif
    wait(own_done_);
    throw;
  }
  wait(own_done_);
}

#ifdef RIFE_HEXAGON
// One host producer. Batches wait for the encodes in order, then the blocks, at most seven increments per frame.
void Vulkan::send_dsp(const std::vector<VkCommandBuffer>& pieces, const std::vector<uint32_t>& waits, VkFence done) {
  constexpr VkPipelineStageFlags stage = VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
  std::vector<VkSubmitInfo> batches(waits.size() + 1, {VK_STRUCTURE_TYPE_SUBMIT_INFO});
  std::vector<VkTimelineSemaphoreSubmitInfo> timelines(waits.size());
  std::vector<uint64_t> values(waits.size());
  batches[0].commandBufferCount = 1;
  batches[0].pCommandBuffers = pieces.data();
  for (size_t i = 0; i < waits.size(); ++i) {
    values[i] = dsp_value_ + waits[i];
    timelines[i] = {VK_STRUCTURE_TYPE_TIMELINE_SEMAPHORE_SUBMIT_INFO, nullptr, 1, &values[i]};
    batches[i + 1] = {VK_STRUCTURE_TYPE_SUBMIT_INFO, &timelines[i], 1, &dsp_timeline_, &stage, 1, &pieces[i + 1]};
  }
  send_setup();
  const std::lock_guard<std::mutex> lock(queue_mutex_);
  if (failed_) refuse("an earlier submission failed");
  const VkResult result = QueueSubmit(queue_, static_cast<uint32_t>(batches.size()), batches.data(), done);
  if (result != VK_SUCCESS) failed(result, "starting GPU work beside the DSP");
  dsp_end_ = values.back();
}

void Vulkan::signal_dsp(uint64_t value) {
  const VkSemaphoreSignalInfo info = {VK_STRUCTURE_TYPE_SEMAPHORE_SIGNAL_INFO, nullptr, dsp_timeline_, value};
  check(SignalSemaphore(dev, &info), "signalling the DSP timeline");
  dsp_value_ = value;
}

void Vulkan::drain_dsp() {
  if (dsp_value_ < dsp_end_) signal_dsp(dsp_end_);
}

#endif
