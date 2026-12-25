#include "vulkan.h"

#include <algorithm>
#include <array>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <memory>
#include <random>

#include "../../core/cache.h"
#include "../../core/failure.h"
#ifdef _WIN32
#include <windows.h>
#else
#include <dlfcn.h>
#include <unistd.h>
#endif

namespace fs = std::filesystem;

namespace {

PFN_vkGetInstanceProcAddr loader() {
#ifdef _WIN32
  static const HMODULE library = LoadLibraryW(L"vulkan-1.dll");
  static const auto get =
      library ? reinterpret_cast<PFN_vkGetInstanceProcAddr>(reinterpret_cast<void*>(GetProcAddress(library, "vkGetInstanceProcAddr"))) : nullptr;
#else
  static void* const library = [] {
    void* l = dlopen("libvulkan.so.1", RTLD_NOW);
    return l ? l : dlopen("libvulkan.so", RTLD_NOW);  // Android
  }();
  static const auto get = library ? reinterpret_cast<PFN_vkGetInstanceProcAddr>(dlsym(library, "vkGetInstanceProcAddr")) : nullptr;
#endif
  if (!get) throw Failure(RIFE_NO_DEVICE, "there is no Vulkan on this computer: install the driver of the graphics card");
  return get;
}

template <class F>
F instance_function(VkInstance i, const char* name) {
  return reinterpret_cast<F>(loader()(i, name));
}
#define INSTANCE(f) const auto f = instance_function<PFN_vk##f>(instance_, "vk" #f)

// One for the whole process, and never destroyed: with the last instance the loader unloads the drivers, and NVIDIA's for Linux cannot be loaded more than
// about 16 times. A player that opens the network anew at every seek would lose its GPU
VkInstance the_instance() {
  static const VkInstance instance = [] {
    const VkApplicationInfo app = {VK_STRUCTURE_TYPE_APPLICATION_INFO, nullptr, "rife.cpp", 1, nullptr, 0, VK_API_VERSION_1_3};
    const VkInstanceCreateInfo ci = {VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, nullptr, 0, &app, 0, nullptr, 0, nullptr};
    VkInstance i = VK_NULL_HANDLE;
    if (instance_function<PFN_vkCreateInstance>(nullptr, "vkCreateInstance")(&ci, nullptr, &i) != VK_SUCCESS)
      throw Failure(RIFE_NO_DEVICE, "Vulkan does not start: its driver is missing or damaged");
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

std::string uuid(const uint8_t* u) {
  std::string s;
  char two[3];
  for (int i = 0; i < 16; ++i) {
    std::snprintf(two, sizeof(two), "%02x", u[i]);
    s += (i == 4 || i == 6 || i == 8 || i == 10 ? "-" : "") + std::string(two);
  }
  return s;
}

#ifdef RIFE_EMULATED
// For tests on Mesa's Vulkan for the CPU: the kernels are built with EMULATE and write a matrix step out. RIFE_STEP says which: 64, 16, 8x8, 8x16 or plain, and
// "16 fp32" or "plain fp32" with the kernels per pixel as on NVIDIA, "16 rows" and "16 columns" with its matrix steps too, "plain registers" as an Adreno
// without matrix steps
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
  d.M = step == "64" ? 64 : step.compare(0, 2, "8x") == 0 ? 8 : 16;
  d.N = step == "8x8" ? 8 : step == "8x16" ? 16 : d.M;
  d.lanes = d.M == 64 ? 64 : d.M == 16 ? 32 : d.N;
  d.fp32_sums = step != "64";
  d.plain = step == "plain", d.addresses = !d.constant_registers, d.constant_registers |= d.lane_is_row();
  d.integers = d.M == 16 && !d.plain && !rows;
  if (rows) d.N = 8, d.K = {16, 8};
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

std::string Kernel::key() const {
  std::string k = name;
  for (const int c : constants) k += " " + std::to_string(c);
  return lanes ? k + " w" + std::to_string(lanes) : k;
}

void Vulkan::check(VkResult r, const std::string& what) {
  if (r == VK_SUCCESS) return;
  const char* why = r == VK_ERROR_OUT_OF_DEVICE_MEMORY ? "out of graphics memory"
                    : r == VK_ERROR_OUT_OF_HOST_MEMORY ? "out of memory"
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
  return all;
}

// Features as a driver has them, or as they are asked for
struct Features {
  VkPhysicalDeviceVulkan13Features f13 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES};
  VkPhysicalDeviceVulkan12Features f12 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES, &f13};
  VkPhysicalDeviceVulkan11Features f11 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES, &f12};
  VkPhysicalDeviceFeatures2 f = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &f11};
  Features() = default;
  Features(const Features&) = delete;
  Features& operator=(const Features&) = delete;
};
// Every feature that the kernels need is asked for; a GPU without one of them is refused
#define NEEDED(X) \
  X(f11, storageBuffer16BitAccess) X(f12, shaderFloat16) X(f12, scalarBlockLayout) X(f13, maintenance4) X(f.features, shaderStorageImageExtendedFormats)
#define NEEDED_FOR_MATRICES(X) X(f12, vulkanMemoryModel) X(f12, vulkanMemoryModelDeviceScope) X(f13, subgroupSizeControl) X(f13, computeFullSubgroups)

void ask_for_features(VkInstance instance_, VkPhysicalDevice p, Features& have) {
  INSTANCE(GetPhysicalDeviceFeatures2);
  GetPhysicalDeviceFeatures2(p, &have.f);
#ifdef RIFE_EMULATED
  if (const char* const lacks = std::getenv("RIFE_LACKS")) {  // names of features, for tests
#define X(where, feature) \
  if (std::strstr(lacks, #feature)) have.where.feature = VK_FALSE;
    NEEDED(X)
#undef X
  }
#endif
}

std::vector<VkQueueFamilyProperties> families_of(VkInstance instance_, VkPhysicalDevice p) {
  INSTANCE(GetPhysicalDeviceQueueFamilyProperties);
  uint32_t n = 0;
  GetPhysicalDeviceQueueFamilyProperties(p, &n, nullptr);
  std::vector<VkQueueFamilyProperties> all(n);
  GetPhysicalDeviceQueueFamilyProperties(p, &n, all.data());
  return all;
}

// Why the engine cannot run there; empty if it can
std::string missing(const Device& d, const Features& have, const std::vector<VkQueueFamilyProperties>& families) {
  if (d.version < VK_API_VERSION_1_3) return "it needs Vulkan 1.3; a newer driver may have it";
  std::string names;
#define X(where, feature) \
  if (!have.where.feature) names += names.empty() ? #feature : ", " #feature;
  NEEDED(X)
  if (d.matrix) {
    NEEDED_FOR_MATRICES(X)
  }
#undef X
  if (!names.empty()) return "the driver has no " + names;
  const auto computes = [](const VkQueueFamilyProperties& q) { return (q.queueFlags & VK_QUEUE_COMPUTE_BIT) != 0; };
  if (std::none_of(families.begin(), families.end(), computes)) return "it has no queue for computing";
  if (std::none_of(families.begin(), families.end(), [&](const auto& q) { return computes(q) && q.timestampValidBits; }))
    return "its queue for computing has no timestamps";
  return "";
}

// GPUs on whose architecture somebody has seen right pictures from the kernels with matrix steps (README.md). The others start with the plain ones, unless
// RIFE_MATRIX is set in the environment: a driver may hang or crash with matrices, and there are reports of that for Intel's
[[maybe_unused]] bool tested(uint32_t vendor, uint32_t device) {
  static constexpr struct {
    uint32_t vendor, first, last;  // numbers of its devices
  } kTested[] = {
      {0x10de, 0, ~0u},                 // NVIDIA: Turing, Ampere, Ada, Hopper and Blackwell, all that have them
      {0x1002, 0x7446, 0x749f},         // AMD, RDNA 3: cards
      {0x1002, 0x15bf, 0x15c8},         // and in processors: Radeon 740M to 780M
      {0x1002, 0x1900, 0x1901},         //
      {0x5143, 0x44000000, 0x44ffffff}  // Adreno 8xx
  };
  return std::any_of(std::begin(kTested), std::end(kTested), [&](const auto& t) { return t.vendor == vendor && t.first <= device && device <= t.last; });
}

// Which kernels it runs: those with matrix steps, if its driver has a step that they are written for, else, or if `plain` is asked for, those in plain
// arithmetic, which take up to 1.3 times as long
Device describe(VkInstance instance_, VkPhysicalDevice p, bool plain = false) {
  INSTANCE(GetPhysicalDeviceProperties2);
  VkPhysicalDeviceVulkan13Properties p13 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_PROPERTIES};
  VkPhysicalDeviceProperties2 prop = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &p13};
  VkPhysicalDeviceShaderCorePropertiesAMD amd = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_CORE_PROPERTIES_AMD};
  VkPhysicalDeviceShaderSMBuiltinsPropertiesNV nv = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_SM_BUILTINS_PROPERTIES_NV};
  VkPhysicalDeviceVulkan12Properties p12 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_PROPERTIES};
  p12.pNext = &p13, prop.pNext = &p12;
  const std::vector<VkExtensionProperties> extensions = extensions_of(instance_, p);
  const auto has = [&](const char* name) {
    return std::any_of(extensions.begin(), extensions.end(), [&](const VkExtensionProperties& e) { return !std::strcmp(e.extensionName, name); });
  };
  if (has("VK_AMD_shader_core_properties")) p13.pNext = &amd;
  if (has("VK_NV_shader_sm_builtins")) p13.pNext = &nv;
  GetPhysicalDeviceProperties2(p, &prop);
  std::vector<VkCooperativeMatrixPropertiesKHR> steps;
  if (has("VK_KHR_cooperative_matrix")) {
    INSTANCE(GetPhysicalDeviceCooperativeMatrixPropertiesKHR);
    uint32_t n = 0;
    GetPhysicalDeviceCooperativeMatrixPropertiesKHR(p, &n, nullptr);
    steps.resize(n, {VK_STRUCTURE_TYPE_COOPERATIVE_MATRIX_PROPERTIES_KHR});
    GetPhysicalDeviceCooperativeMatrixPropertiesKHR(p, &n, steps.data());
  }
  const int least = static_cast<int>(p13.minSubgroupSize), most = static_cast<int>(p13.maxSubgroupSize);
  Device d;
#ifdef RIFE_EMULATED
  d = emulated(plain);
#else
  const std::vector<VkCooperativeMatrixPropertiesKHR> usable =
      !plain && (std::getenv("RIFE_MATRIX") || tested(prop.properties.vendorID, prop.properties.deviceID)) ? steps : decltype(steps)();
  for (const auto& s : usable)
    d.integers |= s.MSize == 16 && s.NSize == 16 && s.KSize == 16 && s.AType == VK_COMPONENT_TYPE_SINT8_KHR && s.BType == VK_COMPONENT_TYPE_SINT8_KHR &&
                  s.CType == VK_COMPONENT_TYPE_SINT32_KHR && s.ResultType == VK_COMPONENT_TYPE_SINT32_KHR && s.scope == VK_SCOPE_SUBGROUP_KHR &&
                  !s.saturatingAccumulation;
  static_cast<MatrixSteps&>(d) = choose(on_fp16(usable));
  d.matrix = d.M > 0;
  d.lanes = d.M == 8 ? d.N : std::max(d.M, 32);  // a wave of 32 holds 16 x 16 on AMD and NVIDIA; Intel's has as many lanes as the step has columns
  if (!d.matrix || d.lanes < least || d.lanes > most) d.matrix = false, d.plain = true, d.M = d.N = 16, d.K = {16}, d.lanes = 32;
  if (prop.properties.vendorID != 0x8086) d.pixel_lanes = std::min(64, most);
  d.constant_registers = prop.properties.vendorID == 0x5143;
  d.addresses = d.fp32 = prop.properties.vendorID == 0x10de;
  d.asks_to_round = prop.properties.vendorID == 0x10de && p12.shaderRoundingModeRTEFloat16;
#endif
  if (const uint32_t n = amd.shaderEngineCount * amd.shaderArraysPerEngineCount * amd.computeUnitsPerShaderArray * amd.simdPerComputeUnit)
    d.busy = static_cast<int>(6 * n);
  if (nv.shaderSMCount) d.busy = static_cast<int>(5 * nv.shaderSMCount);
  d.name = prop.properties.deviceName;
  d.tick_ns = prop.properties.limits.timestampPeriod, d.group_memory = prop.properties.limits.maxComputeSharedMemorySize;
  d.cubic = d.matrix && has("VK_EXT_filter_cubic");
  INSTANCE(GetPhysicalDeviceMemoryProperties);
  VkPhysicalDeviceMemoryProperties memory;
  GetPhysicalDeviceMemoryProperties(p, &memory);
  for (uint32_t i = 0; i < memory.memoryHeapCount; ++i) {
    const VkMemoryHeap& h = memory.memoryHeaps[i];
    if (h.flags & VK_MEMORY_HEAP_TILE_MEMORY_BIT_QCOM) {
      d.chip_memory = has("VK_QCOM_tile_memory_heap") ? static_cast<size_t>(h.size) : 0;
    } else if (h.flags & VK_MEMORY_HEAP_DEVICE_LOCAL_BIT) {
      d.memory = std::max(d.memory, static_cast<size_t>(h.size));
    }
  }
  d.steps = std::move(steps), d.least_lanes = least, d.most_lanes = most;
  d.kind = prop.properties.deviceType, d.version = prop.properties.apiVersion;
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
  const bool stamps =
      std::any_of(families.begin(), families.end(), [](const auto& q) { return (q.queueFlags & VK_QUEUE_COMPUTE_BIT) && q.timestampValidBits; });
  const auto number = [](double v) {
    std::array<char, 32> s{};
    std::snprintf(s.data(), s.size(), "%.3g", v);
    return std::string(s.data());
  };
  const std::string lanes = std::to_string(d.least_lanes) + (d.most_lanes > d.least_lanes ? " to " + std::to_string(d.most_lanes) : "");
  return {
      {"fp16", "16-bit arithmetic", "shaderFloat16, storageBuffer16BitAccess", "", have.f12.shaderFloat16 && have.f11.storageBuffer16BitAccess, RIFE_NEEDED},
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
  INSTANCE(GetPhysicalDeviceProperties2);
  for (const VkPhysicalDevice p : sorted_devices(instance_)) {
    VkPhysicalDeviceDriverProperties driver = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DRIVER_PROPERTIES};
    VkPhysicalDeviceIDProperties id = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ID_PROPERTIES, &driver};
    VkPhysicalDeviceProperties2 prop = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &id};
    GetPhysicalDeviceProperties2(p, &prop);
    const Device d = describe(instance_, p);
    Features have;
    ask_for_features(instance_, p, have);
    const std::vector<VkQueueFamilyProperties> families = families_of(instance_, p);
    const std::vector<VkExtensionProperties> extensions = extensions_of(instance_, p);
    const bool cubic = std::any_of(extensions.begin(), extensions.end(), [](const auto& e) { return !std::strcmp(e.extensionName, "VK_EXT_filter_cubic"); });
    const std::string version = std::to_string(VK_API_VERSION_MAJOR(d.version)) + '.' + std::to_string(VK_API_VERSION_MINOR(d.version)) + '.' +
                                std::to_string(VK_API_VERSION_PATCH(d.version));
    all.push_back({d.name, uuid(id.deviceUUID), std::string(driver.driverName) + ' ' + driver.driverInfo, d.kernels(), name_of(d.kind), version, d.memory,
                   missing(d, have, families), features_of(d, have, families, cubic)});
  }
  return all;
}

Vulkan::Vulkan(int gpu, const std::string& cache, bool with_instruments, bool plain) {
  instruments.wanted = with_instruments;
  try {
    instance_ = the_instance();
    const std::vector<VkPhysicalDevice> all = sorted_devices(instance_);
    if (gpu < 0 || gpu >= static_cast<int>(all.size())) throw Failure(RIFE_NO_DEVICE, "GPU " + std::to_string(gpu) + " does not exist");
    phys_ = all[gpu];
    INSTANCE(GetPhysicalDeviceProperties2);
    INSTANCE(GetPhysicalDeviceMemoryProperties);
    GetPhysicalDeviceMemoryProperties(phys_, &mem_);
    extensions_ = extensions_of(instance_, phys_);
    d = describe(instance_, phys_, plain);

    VkPhysicalDeviceVulkan12Properties p12 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_PROPERTIES};
    VkPhysicalDeviceVulkan11Properties p11 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_PROPERTIES, &p12};
    VkPhysicalDeviceProperties2 prop = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &p11};
    GetPhysicalDeviceProperties2(phys_, &prop);
    d.driver = std::string(p12.driverName) + " " + p12.driverInfo;
    granularity_ = static_cast<size_t>(prop.properties.limits.bufferImageGranularity);
    create_device();
    open_cache(cache_folder(cache), p11.deviceUUID);
    compiler_ = std::make_shared<Compiler>(Compiler::threads_here(), [this] { save_cache(); });
  } catch (...) {
    destroy();
    throw;
  }
}

Vulkan::~Vulkan() { destroy(); }

bool Vulkan::has(const char* extension) const {
  return std::any_of(extensions_.begin(), extensions_.end(), [&](const VkExtensionProperties& e) { return !std::strcmp(e.extensionName, extension); });
}

void Vulkan::create_device() {
  INSTANCE(CreateDevice);
  INSTANCE(GetDeviceProcAddr);
  std::vector<const char*> use;
  const auto want = [&](const char* e) {
    if (has(e)) use.push_back(e);
    return has(e);
  };
  if (d.matrix) use.push_back("VK_KHR_cooperative_matrix");
  if (d.cubic) use.push_back("VK_EXT_filter_cubic");
  const bool tile = want("VK_QCOM_tile_memory_heap");
  want("VK_KHR_external_memory_fd"), want("VK_EXT_external_memory_dma_buf");  // share

  Features have, wanted;
  auto& f13 = wanted.f13;
  auto& f12 = wanted.f12;
  auto& f11 = wanted.f11;
  auto& f = wanted.f;
  VkPhysicalDeviceShaderClockFeaturesKHR clocks = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_CLOCK_FEATURES_KHR};
  if (instruments.wanted) {
    instruments.statistics = want("VK_KHR_pipeline_executable_properties");
    if (has("VK_KHR_shader_clock")) have.f13.pNext = &clocks;
  }
  ask_for_features(instance_, phys_, have);
  const std::vector<VkQueueFamilyProperties> families = families_of(instance_, phys_);
  if (const std::string why = missing(d, have, families); !why.empty()) refuse(why);
  instruments.cycles = clocks.shaderSubgroupClock && clocks.shaderDeviceClock && want("VK_KHR_shader_clock");
#define X(where, feature) where.feature = VK_TRUE;
  NEEDED(X)
  if (d.matrix) {
    NEEDED_FOR_MATRICES(X)
  }
#undef X
  f12.bufferDeviceAddress = d.addresses;
  if (have.f12.shaderInt8 && have.f12.storageBuffer8BitAccess) f12.shaderInt8 = f12.storageBuffer8BitAccess = VK_TRUE, d.bytes = true;  // for models in 8 bit
  f12.uniformAndStorageBuffer8BitAccess = d.bytes && have.f12.uniformAndStorageBuffer8BitAccess;  // the capability that slangc declares for them
  VkPhysicalDeviceCooperativeMatrixFeaturesKHR fm = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_COOPERATIVE_MATRIX_FEATURES_KHR, nullptr, VK_TRUE, VK_FALSE};
  VkPhysicalDeviceTileMemoryHeapFeaturesQCOM ft = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_TILE_MEMORY_HEAP_FEATURES_QCOM, nullptr, VK_TRUE};
  VkPhysicalDevicePipelineExecutablePropertiesFeaturesKHR fe = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PIPELINE_EXECUTABLE_PROPERTIES_FEATURES_KHR, nullptr,
                                                                VK_TRUE};
  VkPhysicalDeviceShaderClockFeaturesKHR fc = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_CLOCK_FEATURES_KHR, nullptr, VK_TRUE, VK_TRUE};
  const auto add = [&](bool have, auto& features) {
    if (have) features.pNext = f13.pNext, f13.pNext = &features;
  };
  // android.h
  const bool foreign = want("VK_EXT_queue_family_foreign");
  f11.samplerYcbcrConversion = have.f11.samplerYcbcrConversion;
  system_buffers_ = foreign && have.f11.samplerYcbcrConversion && want("VK_ANDROID_external_memory_android_hardware_buffer");
  add(d.matrix, fm);
  add(tile, ft);
  add(instruments.statistics, fe);
  add(instruments.cycles, fc);

  // A family that only computes runs beside the one that draws the desktop and the player's window
  int computes = -1, computes_only = -1;
  for (int i = static_cast<int>(families.size()) - 1; i >= 0; --i) {
    if (!(families[i].queueFlags & VK_QUEUE_COMPUTE_BIT) || !families[i].timestampValidBits) continue;
    computes = i;
    if (!(families[i].queueFlags & VK_QUEUE_GRAPHICS_BIT)) computes_only = i;
  }
  family_ = static_cast<uint32_t>(computes_only >= 0 ? computes_only : computes);

  const float priority = 1;
  std::vector<VkDeviceQueueCreateInfo> queues = {{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, nullptr, 0, family_, 1, &priority}};
  if (instruments.wanted && family_ != static_cast<uint32_t>(computes)) {
    instruments.family = static_cast<uint32_t>(computes);
    queues.push_back({VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, nullptr, 0, instruments.family, 1, &priority});
  }
  const VkDeviceCreateInfo ci = {VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, &f,         0,      static_cast<uint32_t>(queues.size()), queues.data(), 0, nullptr,
                                 static_cast<uint32_t>(use.size()),    use.data(), nullptr};
  check(CreateDevice(phys_, &ci, nullptr, &dev), "opening " + d.name);
#define X(name)                                                              \
  name = reinterpret_cast<PFN_vk##name>(GetDeviceProcAddr(dev, "vk" #name)); \
  if (!name) refuse("the driver has no vk" #name);
  VK_FUNCTIONS(X)
#undef X
  CmdBindTileMemoryQCOM = reinterpret_cast<PFN_vkCmdBindTileMemoryQCOM>(GetDeviceProcAddr(dev, "vkCmdBindTileMemoryQCOM"));
  GetDeviceQueue(dev, family_, 0, &queue_);
  if (queues.size() > 1) GetDeviceQueue(dev, instruments.family, 0, &instruments.queue);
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
  if (dev) {
    if (DeviceWaitIdle) DeviceWaitIdle(dev);
    // every function below was found, or nothing of its kind was made
    for (const VkQueryPool q : queries_) DestroyQueryPool(dev, q, nullptr);
    for (const VkFence x : fences_) DestroyFence(dev, x, nullptr);
    for (const auto& [name, p] : pipes_)
      DestroyPipeline(dev, p.p, nullptr), DestroyPipelineLayout(dev, p.layout, nullptr), DestroyDescriptorSetLayout(dev, p.set, nullptr);
    if (cache_) DestroyPipelineCache(dev, cache_, nullptr);
    for (const VkDescriptorPool p : sets_) DestroyDescriptorPool(dev, p, nullptr);
    if (pool_) DestroyCommandPool(dev, pool_, nullptr);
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
  VkPipelineCache c = VK_NULL_HANDLE;
  check(CreatePipelineCache(dev, &ci, nullptr, &c), "pipeline cache");  // the driver ignores what another version wrote
  return c;
}

namespace {

std::vector<char> content(const fs::path& file) {
  std::ifstream f(file, std::ios::binary);
  return {std::istreambuf_iterator<char>(f), {}};
}
fs::file_time_type written(const fs::path& file) {
  std::error_code none;
  const auto t = fs::last_write_time(file, none);
  return none ? fs::file_time_type() : t;
}

}  // namespace

void Vulkan::open_cache(const std::string& folder, const uint8_t* device) {
  std::vector<char> old;
  if (!folder.empty()) {
    cache_file_ = folder + "/pipelines-" + uuid(device) + ".bin";
    cache_seen_ = written(fs::u8path(cache_file_)), old = content(fs::u8path(cache_file_));
  }
  cache_ = make_cache(old);
  GetPipelineCacheData(dev, cache_, &cached_, nullptr);  // what the driver took of it
}

// By a thread of the compiler, while the others may go on. Only a cache: what cannot be written costs the time to compile at the next start
void Vulkan::save_cache() {
  const std::lock_guard<std::mutex> lock(cache_mutex_);
  size_t n = 0;
  if (cache_file_.empty() || GetPipelineCacheData(dev, cache_, &n, nullptr) != VK_SUCCESS || n <= cached_) return;
  const fs::path file = fs::u8path(cache_file_);
  VkPipelineCache all = cache_;
  if (const auto now = written(file); now != cache_seen_ && now != fs::file_time_type()) {  // another program has saved its kernels since: keep them
    all = make_cache(content(file));
    MergePipelineCaches(dev, all, 1, &cache_);
    GetPipelineCacheData(dev, all, &n, nullptr);
  }
  n += n / 4 + (size_t{1} << 20);  // for kernels that are compiled meanwhile
  std::vector<char> data(n);
  const VkResult read = GetPipelineCacheData(dev, all, &n, data.data());
  if (all != cache_) DestroyPipelineCache(dev, all, nullptr);
  if (read < 0) return;
  // Renamed when complete, as another program may read it; under a name of its own, as another one may write too
  std::error_code ignored;
  const fs::path part = fs::u8path(cache_file_ + '.' + std::to_string(std::random_device()()) + ".part");
  fs::create_directories(file.parent_path(), ignored);
  std::ofstream f(part, std::ios::binary);
  const bool complete = static_cast<bool>(f.write(data.data(), static_cast<std::streamsize>(n)));
  f.close();
  if (complete) fs::rename(part, file, ignored);
  if (!complete || ignored) return void(fs::remove(part, ignored));
  cached_ = n, cache_seen_ = written(file);
}

// ------------------------------------------------------------------------------------------------------------ memory

int Vulkan::memory_type(uint32_t bits, VkMemoryPropertyFlags want, VkMemoryPropertyFlags avoid) const {
  for (const VkMemoryPropertyFlags no : {avoid, VkMemoryPropertyFlags{0}})
    for (uint32_t i = 0; i < mem_.memoryTypeCount; ++i) {
      const VkMemoryPropertyFlags p = mem_.memoryTypes[i].propertyFlags;
      if ((bits >> i & 1) && (p & want) == want && !(p & (no | VK_MEMORY_PROPERTY_PROTECTED_BIT | VK_MEMORY_PROPERTY_LAZILY_ALLOCATED_BIT)))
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
  const uint32_t type = static_cast<uint32_t>(memory_type(r.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT));
  if (r.size > kPiece / 4) return {allocate(r.size, type), 0};
  auto& [free, left] = pieces_[type];
  const size_t alignment = std::max(static_cast<size_t>(r.alignment), granularity_), skip = (alignment - free.at % alignment) % alignment;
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
  const VkExternalMemoryBufferCreateInfo dma_buf = {VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_BUFFER_CREATE_INFO, nullptr,
                                                    VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT};
  const VkBufferCreateInfo ci = {VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, shared ? &dma_buf : nullptr, 0, size, usage, VK_SHARING_MODE_EXCLUSIVE, 0, nullptr};
  VkBuffer b = VK_NULL_HANDLE;
  check(CreateBuffer(dev, &ci, nullptr, &b), "buffer");
  buffers_.push_back(b);
  return b;
}

Buf Vulkan::buffer(size_t size, bool host) {
  constexpr VkBufferUsageFlags kCopies = VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT;
  Buf b;
  b.size = (size + 255) & ~size_t{255};
  const VkBufferUsageFlags pointers = d.addresses ? VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT : 0;
  b.b = make_buffer(b.size, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | pointers | kCopies);
  VkMemoryRequirements r;
  GetBufferMemoryRequirements(dev, b.b, &r);
  if (!host) {
    const Place p = on_gpu(r);
    check(BindBufferMemory(dev, b.b, p.memory, p.at), "buffer");
    const VkBufferDeviceAddressInfo ai = {VK_STRUCTURE_TYPE_BUFFER_DEVICE_ADDRESS_INFO, nullptr, b.b};
    if (d.addresses) b.address = GetBufferDeviceAddress(dev, &ai);
    const VkCommandBuffer c = setup();
    CmdFillBuffer(c, b.b, 0, VK_WHOLE_SIZE, 0);
    barrier(c);
    return b;
  }
  constexpr VkMemoryPropertyFlags kMapped = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT | VK_MEMORY_PROPERTY_HOST_CACHED_BIT;
  const VkDeviceMemory m = allocate(r.size, static_cast<uint32_t>(memory_type(r.memoryTypeBits, kMapped)));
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
  const size_t from = (at + t.alignment - 1) / t.alignment * t.alignment;
  if (from + t.size > tile_heap()) throw Failure(RIFE_FAILED, "the on-chip memory is full");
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
    im.i = make_image(w, h, t.format, true, VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT, sharing);
    const VkImageSubresource sub = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0};
    VkSubresourceLayout l;
    GetImageSubresourceLayout(dev, im.i, &sub, &l);
    VkMemoryRequirements r;
    GetImageMemoryRequirements(dev, im.i, &r);
    alignment = std::max(alignment, r.alignment);
    start.push_back((end + r.alignment - 1) / r.alignment * r.alignment);
    im.at = start.back() + l.offset, im.pitch = l.rowPitch, end = start.back() + r.size, types &= r.memoryTypeBits;
    if (im.pitch % t.bytes) refuse("its images do not have whole texels per row");
    v.push_back(im);
  }
  whole->size = (end + 255) & ~size_t{255};
  Place place{};
  if (sharing) {
    *whole = shared_buffer(whole->size), place = {shared_.m, whole->at};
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

void Vulkan::share(int dma_buf, size_t size) {
#ifdef _WIN32
  (void)dma_buf, (void)size;
  refuse("there is no shared memory on this system");
#else
  const auto properties = reinterpret_cast<PFN_vkGetMemoryFdPropertiesKHR>(function("vkGetMemoryFdPropertiesKHR"));
  if (!properties) refuse("its driver cannot use the memory of another unit");
  VkMemoryFdPropertiesKHR p = {VK_STRUCTURE_TYPE_MEMORY_FD_PROPERTIES_KHR};
  check(properties(dev, VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT, dma_buf, &p), "shared memory");
  // the driver closes the descriptor that it gets; an allocation for one buffer or image alone is refused
  const VkImportMemoryFdInfoKHR from = {VK_STRUCTURE_TYPE_IMPORT_MEMORY_FD_INFO_KHR, nullptr, VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT, dup(dma_buf)};
  const VkMemoryAllocateInfo ai = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &from, size, static_cast<uint32_t>(memory_type(p.memoryTypeBits, 0))};
  check(AllocateMemory(dev, &ai, nullptr, &shared_.m), "shared memory");
  memory_.push_back(shared_.m);
  shared_.size = size, shared_.used = 0;
#endif
}

size_t Vulkan::take_shared(size_t size, size_t alignment) {
  const size_t at = (shared_.used + alignment - 1) / alignment * alignment;
  if (at + size > shared_.size) throw Failure(RIFE_FAILED, "the shared memory is too small");
  shared_.used = at + size;
  return at;
}

Buf Vulkan::shared_view(size_t at, size_t size) {
  Buf b;
  b.size = size, b.at = at;
  b.b = make_buffer(size, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT, true);
  check(BindBufferMemory(dev, b.b, shared_.m, at), "shared buffer");
  return b;
}
Buf Vulkan::shared_buffer(size_t size) {
  constexpr size_t kPage = 4096;  // more than any alignment that images in rows of texels ask for
  size = (size + 255) & ~size_t{255};
  return shared_view(take_shared(size, kPage), size);
}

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
  CmdPipelineBarrier(c, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 0, nullptr, 0, nullptr, 1, &b);
  const VkClearColorValue zero = {};
  if (clear) CmdClearColorImage(c, i, VK_IMAGE_LAYOUT_GENERAL, &zero, 1, &kWhole);
  barrier(c);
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
}

bool Vulkan::on_gpu(const void*, ptrdiff_t) const { return false; }
void Vulkan::copy_in(VkCommandBuffer, const void*, ptrdiff_t, const Img&) const {}
void Vulkan::copy_in(VkCommandBuffer, const void*, ptrdiff_t, const Buf&, size_t, size_t, int) const {}
void Vulkan::copy_out(VkCommandBuffer, const Buf&, size_t, size_t, void*, ptrdiff_t, size_t, int) const {}

void Vulkan::copy(VkCommandBuffer c, const Buf& from, size_t at, const Img& to) const {
  const VkBufferImageCopy all = {at, 0, 0, {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1}, {0, 0, 0}, {static_cast<uint32_t>(to.w), static_cast<uint32_t>(to.h), 1}};
  CmdCopyBufferToImage(c, from.b, to.i, VK_IMAGE_LAYOUT_GENERAL, 1, &all);
}

void Vulkan::copy(VkCommandBuffer c, const Img& from, const Buf& to, size_t at, int row) const {
  const VkBufferImageCopy r = {
      at, static_cast<uint32_t>(row), 0, {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1}, {}, {static_cast<uint32_t>(from.w), static_cast<uint32_t>(from.h), 1}};
  CmdCopyImageToBuffer(c, from.i, VK_IMAGE_LAYOUT_GENERAL, to.b, 1, &r);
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
  staged_ += (bytes + 255) & ~size_t{255};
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

Launch Vulkan::launch(const Kernel& kernel, const std::string& role, const std::vector<Bind>& binds, const std::vector<char>& args, uint32_t gx, uint32_t gy,
                      uint32_t gz) {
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
                                          (instruments.statistics && instruments.code ? VK_PIPELINE_CREATE_CAPTURE_INTERNAL_REPRESENTATIONS_BIT_KHR : 0);
    p.compiled = compiler_->add([this, &p, kernel, watched] { compile(p, kernel, watched); }, !behind);
  } else if (!behind) {
    hurry(it->second);
  }
  Launch l{kernel, role, &it->second, VK_NULL_HANDLE, args, {gx, gy, gz}};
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
  for (const Bind& b : binds)
    w.push_back({VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, nullptr, l.set, static_cast<uint32_t>(w.size()), 0, 1, b.type, &b.image, &b.buffer, nullptr});
  UpdateDescriptorSets(dev, static_cast<uint32_t>(w.size()), w.data(), 0, nullptr);
}

namespace {

// The same kernel, which now says that values become fp16 by rounding to the nearest one. Slang has no word for it
std::vector<uint32_t> rounding(const Spirv& kernel) {
  constexpr uint32_t kHeader = 5, kEntryPoint = 15, kExecutionMode = 16, kCapability = 17, kRoundingModeRTE = 4467, kMode = 4462;
  const uint32_t* const code = kernel.code;
  const size_t words = kernel.bytes / 4;
  size_t entry = kHeader;
  while (entry < words && (code[entry] & 0xffff) != kEntryPoint) entry += code[entry] >> 16;
  const size_t behind = entry + (code[entry] >> 16);
  std::vector<uint32_t> out(code, code + kHeader);
  out.insert(out.end(), {2 << 16 | kCapability, kRoundingModeRTE});
  out.insert(out.end(), code + kHeader, code + behind);
  out.insert(out.end(), {4 << 16 | kExecutionMode, code[entry + 2], kMode, 16});
  out.insert(out.end(), code + behind, code + words);
  return out;
}

}  // namespace

void Vulkan::lay_out(Pipe& p, const Kernel& kernel, const std::vector<Bind>& binds, size_t args) {
  if (!kernels.count(kernel.name)) throw Failure(RIFE_FAILED, "there is no kernel " + kernel.name);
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
  const Spirv& code = kernels.at(kernel.name);
  const std::vector<uint32_t> rounds = d.asks_to_round ? rounding(code) : std::vector<uint32_t>();
  const VkShaderModuleCreateInfo mi = {VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, nullptr, 0, rounds.empty() ? code.bytes : rounds.size() * 4,
                                       rounds.empty() ? code.code : rounds.data()};
  const std::string what = "compiling the kernel " + kernel.key();
  VkShaderModule m = VK_NULL_HANDLE;
  check(CreateShaderModule(dev, &mi, nullptr, &m), what);
  std::vector<VkSpecializationMapEntry> entries;
  for (uint32_t i = 0; i < kernel.constants.size(); ++i) entries.push_back({i, i * 4, 4});
  const VkSpecializationInfo constants = {static_cast<uint32_t>(entries.size()), entries.data(), entries.size() * 4, kernel.constants.data()};
  const int lanes = kernel.lanes ? kernel.lanes : d.pixel_lanes;
  const VkPipelineShaderStageRequiredSubgroupSizeCreateInfo wave = {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_REQUIRED_SUBGROUP_SIZE_CREATE_INFO, nullptr,
                                                                    static_cast<uint32_t>(lanes)};
  const VkPipelineShaderStageCreateFlags full = d.matrix && kernel.lanes ? VK_PIPELINE_SHADER_STAGE_CREATE_REQUIRE_FULL_SUBGROUPS_BIT : 0;
  const VkPipelineShaderStageCreateInfo stage = {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,
                                                 d.matrix && lanes ? &wave : nullptr,
                                                 full,
                                                 VK_SHADER_STAGE_COMPUTE_BIT,
                                                 m,
                                                 "main",
                                                 entries.empty() ? nullptr : &constants};
  const VkComputePipelineCreateInfo ci = {VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO, nullptr, watched, stage, p.layout, VK_NULL_HANDLE, 0};
  const VkResult done = CreateComputePipelines(dev, cache_, 1, &ci, nullptr, &p.p);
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
  constexpr VkAccessFlags kAll = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_UNIFORM_READ_BIT | VK_ACCESS_TRANSFER_READ_BIT |
                                 VK_ACCESS_TRANSFER_WRITE_BIT | VK_ACCESS_HOST_READ_BIT | VK_ACCESS_HOST_WRITE_BIT;
  constexpr VkPipelineStageFlags kStages = VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT | VK_PIPELINE_STAGE_HOST_BIT;
  const VkMemoryBarrier b = {VK_STRUCTURE_TYPE_MEMORY_BARRIER, nullptr, kAll, kAll};
  CmdPipelineBarrier(c, kStages, kStages, 0, 1, &b, 0, nullptr, 0, nullptr);
}

void Vulkan::record(VkCommandBuffer c, const Launch& l) const {
  if (!l.after.empty()) {
    const VkMemoryBarrier b = {VK_STRUCTURE_TYPE_MEMORY_BARRIER, nullptr, VK_ACCESS_HOST_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT};
    CmdWaitEvents(c, static_cast<uint32_t>(l.after.size()), l.after.data(), VK_PIPELINE_STAGE_HOST_BIT, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, 1, &b, 0, nullptr,
                  0, nullptr);
  }
  if (l.pipe) dispatch(c, l);
  if (l.word.b) {
    barrier(c);
    CmdFillBuffer(c, l.word.b, 0, 4, l.value);
    barrier(c);
  }
}

void Vulkan::dispatch(VkCommandBuffer c, const Launch& l) const {
  compiler_->wait(l.pipe->compiled);
  CmdBindPipeline(c, VK_PIPELINE_BIND_POINT_COMPUTE, l.pipe->p);
  CmdBindDescriptorSets(c, VK_PIPELINE_BIND_POINT_COMPUTE, l.pipe->layout, 0, 1, &l.set, 0, nullptr);
  if (!l.args.empty()) CmdPushConstants(c, l.pipe->layout, VK_SHADER_STAGE_COMPUTE_BIT, 0, static_cast<uint32_t>(l.args.size()), l.args.data());
  CmdDispatch(c, l.groups[0], l.groups[1], l.groups[2]);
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
  check(GetQueryPoolResults(dev, pool, 0, n, t.size() * 8, t.data(), 8, VK_QUERY_RESULT_64_BIT | VK_QUERY_RESULT_WAIT_BIT), "timestamps");
  return t;
}

void Vulkan::end(VkCommandBuffer c) const { check(EndCommandBuffer(c), "command buffer"); }

void Vulkan::enqueue(VkCommandBuffer c, VkFence done) {
  const VkSubmitInfo si = {VK_STRUCTURE_TYPE_SUBMIT_INFO, nullptr, 0, nullptr, nullptr, 1, &c, 0, nullptr};
  const std::lock_guard<std::mutex> lock(queue_mutex_);
  check(QueueSubmit(queue_, 1, &si, done), "starting work on the GPU");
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
  check(WaitForFences(dev, 1, &done, VK_TRUE, 10 * kMinute), "work on the GPU");
  check(ResetFences(dev, 1, &done), "fence");
}

void Vulkan::run(const std::function<void(VkCommandBuffer)>& f, const std::function<void()>& meanwhile) {
  if (!own_) own_ = commands(), own_done_ = fence();
  begin(own_);
  barrier(own_);
  f(own_);
  barrier(own_);
  end(own_);
  submit(own_, own_done_);
  if (meanwhile) meanwhile();
  wait(own_done_);
}

void Vulkan::run(const Program& p, const std::function<void()>& meanwhile) {
  run(
      [&](VkCommandBuffer c) {
        for (const Launch& l : p) record(c, l);
      },
      meanwhile);
}
