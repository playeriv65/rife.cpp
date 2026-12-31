#include "cuda_memory.h"

#ifdef _WIN32
#include <windows.h>
#undef CreateSemaphore  // a function of Vulkan has this name too
#include <vulkan/vulkan_win32.h>
#else
#include <dlfcn.h>
#include <unistd.h>
#endif

#include <string>

#include "../../core/failure.h"
#include "../cuda/driver.h"
#include "shared.h"

namespace {

using cuda::Address, cuda::Context, cuda::Copy, cuda::Result, cuda::Stream;
typedef struct ExternalMemory_* ExternalMemory;

struct ExternalMemoryDescription {
  int type;
  union {
    int file;
    struct {
      void* handle;
      const void* name;
    } windows;
  } handle;
  unsigned long long size;
  unsigned flags, reserved[16];
};
struct ExternalBufferDescription {
  unsigned long long offset, size;
  unsigned flags, reserved[16];
};

// clang-format off
#define FUNCTIONS(X) \
  X(PointerGetAttribute, "cuPointerGetAttribute", (void* value, int attribute, Address address)) \
  X(DeviceGetUuid, "cuDeviceGetUuid", (uint8_t* uuid, cuda::Card card)) \
  X(CtxGetDevice, "cuCtxGetDevice", (cuda::Card* card)) \
  X(CtxPushCurrent, "cuCtxPushCurrent_v2", (Context context)) \
  X(CtxPopCurrent, "cuCtxPopCurrent_v2", (Context* context)) \
  X(StreamCreate, "cuStreamCreate", (Stream* stream, unsigned flags)) \
  X(StreamDestroy, "cuStreamDestroy_v2", (Stream stream)) \
  X(StreamSynchronize, "cuStreamSynchronize", (Stream stream)) \
  X(Memcpy2DAsync, "cuMemcpy2DAsync_v2", (const Copy* copy, Stream stream)) \
  X(ImportExternalMemory, "cuImportExternalMemory", (ExternalMemory* memory, const ExternalMemoryDescription* what)) \
  X(MemFree, "cuMemFree_v2", (Address address)) \
  X(ExternalMemoryGetMappedBuffer, "cuExternalMemoryGetMappedBuffer", (Address* address, ExternalMemory memory, const ExternalBufferDescription* what)) \
  X(DestroyExternalMemory, "cuDestroyExternalMemory", (ExternalMemory memory))
// clang-format on

struct Driver {
#define X(name, symbol, parameters) Result(*name) parameters = nullptr;
  FUNCTIONS(X)
#undef X
  bool there = true;
  Driver() {
#ifdef _WIN32
    const HMODULE library = GetModuleHandleW(L"nvcuda.dll");
    const auto find = [&](const char* name) { return library ? reinterpret_cast<void*>(GetProcAddress(library, name)) : nullptr; };
#else
    void* const library = dlopen("libcuda.so.1", RTLD_NOW | RTLD_NOLOAD);
    const auto find = [&](const char* name) { return library ? dlsym(library, name) : nullptr; };
#endif
#define X(name, symbol, parameters)                      \
  name = reinterpret_cast<decltype(name)>(find(symbol)); \
  there = there && name;
    FUNCTIONS(X)
#undef X
  }
};

void succeed(Result r) {
  if (r) throw Failure(RIFE_FAILED, "CUDA could not copy a frame to or from the memory of Vulkan (error " + std::to_string(r) + ")");
}

}  // namespace

struct CudaMemory::State {
  const Vulkan& vk;
  const Driver& driver;
  Context context;  // of the caller's memory
  Stream stream = nullptr;
  struct Near {
    Buf buffer;
    VkDeviceMemory memory = VK_NULL_HANDLE;
    ExternalMemory there = nullptr;
  } near_[kJobs][3];

  struct Here {  // the context of the thread is this one meanwhile
    const Driver& driver;
    explicit Here(const State& s) : driver(s.driver) { succeed(driver.CtxPushCurrent(s.context)); }
    ~Here() { driver.CtxPopCurrent(nullptr); }
    Here(const Here&) = delete;
    Here& operator=(const Here&) = delete;
  };

  State(const Vulkan& v, const Driver& d, Context c) : vk(v), driver(d), context(c) {
    const Here here(*this);
    cuda::Card card = 0;
    uint8_t uuid[16] = {};
    succeed(driver.CtxGetDevice(&card)), succeed(driver.DeviceGetUuid(uuid, card));
    if (uuid_text(uuid) != vk.d.uuid) throw Failure(RIFE_BAD_ARGUMENT, "a frame is in the memory of another GPU than the network, which is on " + vk.d.name);
    succeed(driver.StreamCreate(&stream, 0));
  }
  ~State() {
    const bool alive = !driver.CtxPushCurrent(context);  // the caller may have closed it
    if (alive) driver.StreamSynchronize(stream), driver.StreamDestroy(stream);
    for (const auto& job : near_)
      for (const Near& n : job) {
        if (alive && n.buffer.address) driver.MemFree(n.buffer.address);
        if (alive && n.there) driver.DestroyExternalMemory(n.there);
        if (n.buffer.b) vk.DestroyBuffer(vk.dev, n.buffer.b, nullptr);
        if (n.memory) vk.FreeMemory(vk.dev, n.memory, nullptr);
      }
    if (alive) driver.CtxPopCurrent(nullptr);
  }
  State(const State&) = delete;
  State& operator=(const State&) = delete;

  void make(Near& n, size_t bytes) const {
#ifdef _WIN32
    constexpr VkExternalMemoryHandleTypeFlagBits kKind = VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_WIN32_BIT;
#else
    constexpr VkExternalMemoryHandleTypeFlagBits kKind = VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT;
#endif
    const VkExternalMemoryBufferCreateInfo shared = {VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_BUFFER_CREATE_INFO, nullptr, kKind};
    constexpr VkBufferUsageFlags kUsage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT;
    const VkBufferCreateInfo ci = {VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, &shared, 0, aligned(bytes, 256), kUsage};
    vk.require_buffer(kUsage, kKind, VK_EXTERNAL_MEMORY_FEATURE_EXPORTABLE_BIT);
    Vulkan::check(vk.CreateBuffer(vk.dev, &ci, nullptr, &n.buffer.b), "buffer for CUDA");
    VkMemoryRequirements needed;
    vk.GetBufferMemoryRequirements(vk.dev, n.buffer.b, &needed);
    const VkExportMemoryAllocateInfo given = {VK_STRUCTURE_TYPE_EXPORT_MEMORY_ALLOCATE_INFO, nullptr, kKind};
    const auto type = static_cast<uint32_t>(vk.memory_type(needed.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT));
    const VkMemoryAllocateInfo ai = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, &given, needed.size, type};
    Vulkan::check(vk.AllocateMemory(vk.dev, &ai, nullptr, &n.memory), "memory for CUDA");
    Vulkan::check(vk.BindBufferMemory(vk.dev, n.buffer.b, n.memory, 0), "memory for CUDA");

    ExternalMemoryDescription what = {};
    what.size = needed.size;
#ifdef _WIN32
    const VkMemoryGetWin32HandleInfoKHR of = {VK_STRUCTURE_TYPE_MEMORY_GET_WIN32_HANDLE_INFO_KHR, nullptr, n.memory, kKind};
    HANDLE handle = nullptr;
    Vulkan::check(function<PFN_vkGetMemoryWin32HandleKHR>(vk, "vkGetMemoryWin32HandleKHR")(vk.dev, &of, &handle), "memory for CUDA");
    what.type = 2, what.handle.windows.handle = handle;
    const Result r = driver.ImportExternalMemory(&n.there, &what);
    CloseHandle(handle);
#else
    const VkMemoryGetFdInfoKHR of = {VK_STRUCTURE_TYPE_MEMORY_GET_FD_INFO_KHR, nullptr, n.memory, kKind};
    Vulkan::check(function<PFN_vkGetMemoryFdKHR>(vk, "vkGetMemoryFdKHR")(vk.dev, &of, &what.handle.file), "memory for CUDA");
    what.type = 1;
    const Result r = driver.ImportExternalMemory(&n.there, &what);  // which owns the descriptor then
    if (r) close(what.handle.file);
#endif
    succeed(r);
    ExternalBufferDescription all = {};
    all.size = needed.size;
    Address address = 0;
    succeed(driver.ExternalMemoryGetMappedBuffer(&address, n.there, &all));
    n.buffer.size = ci.size, n.buffer.address = address;
  }
};

CudaMemory::CudaMemory(const Vulkan& vk) : vk_(vk) {}
CudaMemory::~CudaMemory() = default;

bool CudaMemory::has(const void* memory, ptrdiff_t stride) {
  if (!memory) return false;
  static std::mutex mutex;
  static std::unique_ptr<const Driver> driver;  // stays: a program does not unload it
  {
    const std::lock_guard<std::mutex> lock(mutex);
    if (!driver) {
      auto found = std::make_unique<const Driver>();
      if (!found->there) return false;
      driver = std::move(found);
    }
  }
  constexpr int kContext = 1;
  const auto address = static_cast<Address>(reinterpret_cast<uintptr_t>(memory));
  unsigned kind = 0;
  Context context = nullptr;
  if (driver->PointerGetAttribute(&kind, cuda::POINTER_MEMORY, address) || kind != cuda::MEMORY_DEVICE) return false;  // it knows only memory of CUDA
  if (stride <= 0) throw Failure(RIFE_BAD_ARGUMENT, "the rows of a frame in the memory of a GPU go from top to bottom");
  succeed(driver->PointerGetAttribute(static_cast<void*>(&context), kContext, address));
  const std::lock_guard<std::mutex> lock(mutex_);
  if (!state_) state_ = std::make_unique<State>(vk_, *driver, context);
  if (state_->context != context) throw Failure(RIFE_BAD_ARGUMENT, "the frames of a network are in memory of one context of CUDA");
  return true;
}

const Buf& CudaMemory::buffer(int job, int which, size_t bytes) {
  State::Near& n = state_->near_[job][which];
  const State::Here here(*state_);
  if (!n.buffer.address) {
    if (n.buffer.b) throw Failure(RIFE_FAILED, "an earlier import into CUDA failed");
    state_->make(n, bytes);
  }
  return n.buffer;
}

void CudaMemory::copy(const Buf& buffer, const Rows& r, bool in) {
  const State::Here here(*state_);
  Copy c = {};
  const auto theirs = static_cast<Address>(reinterpret_cast<uintptr_t>(r.memory)), ours = Address{buffer.address} + r.at;
  c.from_type = c.to_type = cuda::MEMORY_DEVICE;
  c.from_device = in ? theirs : ours, c.to_device = in ? ours : theirs;
  c.from_pitch = in ? static_cast<size_t>(r.stride) : r.pitch, c.to_pitch = in ? r.pitch : static_cast<size_t>(r.stride);
  c.bytes = r.bytes, c.rows = static_cast<size_t>(r.rows);
  succeed(state_->driver.Memcpy2DAsync(&c, state_->stream));
}

void CudaMemory::finish() {
  {
    const std::lock_guard<std::mutex> lock(mutex_);
    if (!state_) return;
  }
  const State::Here here(*state_);
  succeed(state_->driver.StreamSynchronize(state_->stream));
}
