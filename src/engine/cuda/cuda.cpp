// The Vulkan engine on CUDA. ../vulkan/network.cpp and engine.cpp decide which buffers, images and launches there are; here the class Vulkan that they talk to
// has another body, on NVIDIA's driver. Its handles stand for the objects below. The kernels are machine code already (build.py), nothing is compiled at run
// time.
#include <algorithm>
#include <cstring>
#ifdef _WIN32
#include <windows.h>
#else
#include <dlfcn.h>
#endif

#include "../../core/failure.h"
#include "../vulkan/vulkan.h"
#include "driver.h"
#include "kernels.h"

using namespace cuda;

const Driver& cuda::driver() {
  static const Driver all = [] {
#ifdef _WIN32
    const HMODULE library = LoadLibraryW(L"nvcuda.dll");
    const auto find = [&](const char* name) { return library ? reinterpret_cast<void*>(GetProcAddress(library, name)) : nullptr; };
#else
    void* const library = dlopen("libcuda.so.1", RTLD_NOW);
    const auto find = [&](const char* name) { return library ? dlsym(library, name) : nullptr; };
#endif
    if (!library) throw Failure(RIFE_NO_DEVICE, "there is no CUDA on this computer: it comes with the driver of an NVIDIA graphics card");
    Driver d;
#define X(name, symbol, parameters)                          \
  d.name = reinterpret_cast<decltype(d.name)>(find(symbol)); \
  if (!d.name) throw Failure(RIFE_NO_DEVICE, "NVIDIA's driver is too old for CUDA here, it has no " symbol);
    CUDA_FUNCTIONS(X)
#undef X
    if (d.Init(0)) throw Failure(RIFE_NO_DEVICE, "CUDA finds no NVIDIA graphics card");
    return d;
  }();
  return all;
}

namespace {

void succeed(Result r, const char* what) {  // the call, or the kernel
  if (!r) return;
  const char* text = nullptr;
  driver().GetErrorString(r, &text);
  throw Failure(RIFE_FAILED, std::string("CUDA, ") + what + ": " + (text ? text : std::to_string(r)));
}
#define CHECK(call) succeed(driver().call, #call)

struct Picture {  // what an Img stands for
  Array array;    // or rows in memory
  Resource resource;
  Format format;
  int w, h, texel;
  std::map<int, Image> sampled;  // by SamplerKind
  Surface written;
};
struct Prepared {  // what the descriptor set of a launch stands for
  std::string name;
  Function function;
  std::vector<char> parameters;
  int args;  // byte in them
  int lanes[3];
};
struct Fence {
  Event event;
};
struct Stamps {
  std::vector<Event> events;
};
// What a command buffer stands for: CUDA has none, its work goes to the GPU one by one
struct Work {
  std::vector<std::function<void(Stream)>> steps;
};

template <class To, class From>
To handle(From* p) {
  return reinterpret_cast<To>(p);
}
template <class To>
To handle(uint64_t number) {
  return reinterpret_cast<To>(static_cast<uintptr_t>(number));  // NOLINT(performance-no-int-to-ptr): a name of the memory, nobody reads through it
}
Address address_of(VkBuffer b) { return static_cast<Address>(reinterpret_cast<uintptr_t>(b)); }

}  // namespace

struct Vulkan::Cuda {
  const Driver& calls = driver();
  int number = 0;  // among those that CUDA shows
  Card device = 0;
  Context context = nullptr;
  Module module = nullptr;
  Stream stream = nullptr;
  std::vector<Address> memory;
  std::vector<void*> host;
  std::vector<std::unique_ptr<Picture>> pictures;
  std::vector<std::unique_ptr<Prepared>> prepared;
  std::vector<std::unique_ptr<Fence>> fences;
  std::vector<std::unique_ptr<Stamps>> stamps;
  std::vector<std::unique_ptr<Work>> work;

  ~Cuda() {
    const Driver& c = calls;
    if (!context) return;
    c.CtxPushCurrent(context);
    if (stream) c.StreamSynchronize(stream), c.StreamDestroy(stream);
    for (const auto& f : fences) c.EventDestroy(f->event);
    for (const auto& s : stamps)
      for (const Event e : s->events) c.EventDestroy(e);
    for (const auto& p : pictures) {
      for (const auto& [kind, image] : p->sampled) c.TexObjectDestroy(image);
      if (p->written) c.SurfObjectDestroy(p->written);
      if (p->array) c.ArrayDestroy(p->array);
    }
    for (const Address m : memory) c.MemFree(m);
    for (void* const m : host) c.MemFreeHost(m);
    if (module) c.ModuleUnload(module);
    c.CtxPopCurrent(nullptr);
    c.DevicePrimaryCtxRelease(device);
  }

  // The functions of the driver work on the context of the thread that calls them: this one while it exists, then again the caller's own
  struct Here {
    explicit Here(const Cuda& c) { succeed(driver().CtxPushCurrent(c.context), "context"); }
    ~Here() { driver().CtxPopCurrent(nullptr); }
    Here(const Here&) = delete;
    Here& operator=(const Here&) = delete;
  };

  Image sampled(Picture& p, int kind) {
    Image& image = p.sampled[kind];
    if (image) return image;
    Sampling s = {};
    for (int& a : s.address) a = kind == Vulkan::NEAREST_BORDER ? ADDRESS_BORDER : ADDRESS_CLAMP;
    s.linear = kind == Vulkan::LINEAR, s.flags = p.format == U32 ? READ_AS_INTEGER : 0;
    CHECK(TexObjectCreate(&image, &p.resource, &s, nullptr));
    return image;
  }
  Surface written(Picture& p) {
    if (!p.written) CHECK(SurfObjectCreate(&p.written, &p.resource));
    return p.written;
  }
};

namespace {

struct Channels {
  Format format;
  unsigned count;
};
Channels channels_of(VkFormat f) {
  switch (f) {
    case VK_FORMAT_R8_UNORM:
      return {UNORM8, 1};
    case VK_FORMAT_R16_UNORM:
      return {UNORM16, 1};
    case VK_FORMAT_R16_SFLOAT:
      return {HALF, 1};
    case VK_FORMAT_R16G16_SFLOAT:
      return {HALF, 2};
    case VK_FORMAT_R16G16B16A16_SFLOAT:
      return {HALF, 4};
    case VK_FORMAT_R32G32B32A32_UINT:
      return {U32, 4};
    default:
      throw Failure(RIFE_FAILED, "an image in a format that the engine does not use with CUDA");
  }
}

void copy_rows(VkCommandBuffer c, Address from, size_t from_pitch, Address to, size_t to_pitch, size_t row, int rows) {
  Copy r = {};
  r.from_type = r.to_type = MEMORY_DEVICE, r.from_device = from, r.from_pitch = from_pitch, r.to_device = to, r.to_pitch = to_pitch, r.bytes = row,
  r.rows = rows;
  handle<Work*>(c)->steps.emplace_back([=](Stream s) { CHECK(Memcpy2DAsync(&r, s)); });
}

int attribute(Card device, int which) {
  int value = 0;
  CHECK(DeviceGetAttribute(&value, which, device));
  return value;
}
int generation(Card device) { return attribute(device, ATTRIBUTE_MAJOR) * 10 + attribute(device, ATTRIBUTE_MINOR); }

std::string driver_version() {  // of CUDA, the only one that these functions tell
  int v = 0;
  CHECK(DriverGetVersion(&v));
  return "CUDA " + std::to_string(v / 1000) + "." + std::to_string(v % 1000 / 10);
}

constexpr int kFirst = 75;  // Turing
const char* const kTooOld = "the kernels for CUDA begin with the GPUs of the generation Turing (GeForce GTX 16 and RTX 20)";

}  // namespace

std::vector<Engine::Gpu> Vulkan::gpus() {
  int n = 0;
  CHECK(DeviceGetCount(&n));
  std::vector<Engine::Gpu> found;
  for (int i = 0; i < n; ++i) {
    Card device = 0;
    char name[256] = {};
    uint8_t u[16] = {};
    CHECK(DeviceGet(&device, i));
    CHECK(DeviceGetName(name, sizeof(name), device));
    CHECK(DeviceGetUuid(u, device));
    Engine::Gpu g;
    g.name = name, g.id = uuid_text(u), g.driver = driver_version(), g.kernels = {"tensor cores"},
    g.kind = attribute(device, ATTRIBUTE_INTEGRATED) ? "integrated" : "card";
    CHECK(DeviceTotalMem(&g.memory, device));
    if (generation(device) < kFirst) g.missing = kTooOld;
    found.push_back(g);
  }
  return found;
}

Vulkan::Vulkan(int gpu, const std::string&, bool, const std::string&) : cuda_(std::make_shared<Cuda>()) {
  Cuda& c = *cuda_;
  c.number = gpu;
  CHECK(DeviceGet(&c.device, gpu));
  char name[256] = {};
  CHECK(DeviceGetName(name, sizeof(name), c.device));
  d.name = name, d.driver = driver_version(), d.generation = generation(c.device);
  if (d.generation < kFirst) refuse(kTooOld);
  d.units = attribute(c.device, ATTRIBUTE_UNITS), d.busy = 6 * d.units;
  d.group_memory = static_cast<size_t>(attribute(c.device, ATTRIBUTE_SHARED)), d.lanes = attribute(c.device, ATTRIBUTE_WARP);
  if (d.lanes != 32) refuse("the matrix kernels need warps of 32 threads");
  d.M = d.N = 16, d.matrix = d.fp32_sums = d.fp32 = d.in_order = d.interleaved = true, d.tick_ns = 1;
  Context context = nullptr;
  CHECK(DevicePrimaryCtxRetain(&context, c.device));
  c.context = context;
  const Cuda::Here here(c);
  if (const Result r = driver().ModuleLoadData(&c.module, cuda_code); r == NOT_COMPILED_FOR_IT)
    refuse("there are no kernels for its generation, " + std::to_string(d.generation));
  else
    succeed(r, "loading the kernels");
  CHECK(StreamCreate(&c.stream, 0));
}

Vulkan::~Vulkan() = default;

void Vulkan::refuse(const std::string& why) const { throw Failure(RIFE_NO_DEVICE, d.name + " (" + d.driver + ") cannot run the network with CUDA: " + why); }

// ------------------------------------------------------------------------------------------------------------ memory

Buf Vulkan::buffer(size_t size, bool host, bool) {
  const Cuda::Here here(*cuda_);
  Buf b;
  b.size = std::max<size_t>(size, 16);
  if (host) {
    void* memory = nullptr;
    CHECK(MemHostAlloc(&memory, b.size, 0));
    cuda_->host.push_back(memory);
    b.host = static_cast<char*>(memory), b.address = reinterpret_cast<uintptr_t>(memory);
  } else {
    Address memory = 0;
    CHECK(MemAlloc(&memory, b.size));
    cuda_->memory.push_back(memory);
    CHECK(MemsetD8Async(memory, 0, b.size, cuda_->stream));
    b.address = memory;
  }
  b.b = handle<VkBuffer>(b.address);
  return b;
}

Img Vulkan::image(int w, int h, VkFormat format, int texel, bool, size_t*) {
  const Cuda::Here here(*cuda_);
  const Channels c = channels_of(format);
  auto p = std::make_unique<Picture>(Picture{nullptr, {}, c.format, w, h, texel, {}, 0});
  const ArrayDescription a = {static_cast<size_t>(w), static_cast<size_t>(h), 0, c.format, c.count, ARRAY_WRITTEN | ARRAY_GATHERED};
  CHECK(ArrayCreate(&p->array, &a));
  p->resource.type = RESOURCE_ARRAY, p->resource.of.array = p->array;
  Img i;
  i.i = handle<VkImage>(p.get()), i.v = handle<VkImageView>(p.get()), i.w = w, i.h = h, i.texel = texel;
  cuda_->pictures.push_back(std::move(p));
  return i;
}

std::vector<Img> Vulkan::images(int w, int h, const std::vector<Texel>& texels, Buf* whole) {
  const size_t pitch = attribute(cuda_->device, ATTRIBUTE_TEXTURE_PITCH_ALIGNMENT), start = attribute(cuda_->device, ATTRIBUTE_TEXTURE_ALIGNMENT);
  std::vector<Img> made;
  size_t end = 0;
  for (const Texel& t : texels) {
    Img i;
    i.w = w, i.h = h, i.texel = t.bytes, i.at = end, i.pitch = aligned(static_cast<size_t>(w) * t.bytes, std::max<size_t>(pitch, 4 * t.bytes));
    end = aligned(end + i.pitch * h, start);
    made.push_back(i);
  }
  *whole = buffer(end);
  for (size_t k = 0; k < made.size(); ++k) {
    Img& i = made[k];
    const Channels c = channels_of(texels[k].format);
    auto p = std::make_unique<Picture>(Picture{nullptr, {}, c.format, w, h, i.texel, {}, 0});
    p->resource.type = RESOURCE_PITCH2D;
    p->resource.of.rows = {whole->address + i.at, c.format, c.count, static_cast<size_t>(w), static_cast<size_t>(h), i.pitch};
    i.i = handle<VkImage>(p.get()), i.v = handle<VkImageView>(p.get());
    cuda_->pictures.push_back(std::move(p));
  }
  return made;
}

VkSampler Vulkan::sampler(SamplerKind kind) { return handle<VkSampler>(static_cast<uint64_t>(kind) + 1); }
bool Vulkan::filters(VkFormat, SamplerKind kind) const { return kind != CUBIC; }
size_t Vulkan::tile_heap() const { return 0; }
Buf Vulkan::tile_buffer(size_t, size_t&) { refuse("on-chip memory"); }  // that is Qualcomm's

void Vulkan::copy(VkCommandBuffer c, const Buf& from, const Buf& to, size_t bytes) const {
  handle<Work*>(c)->steps.emplace_back([=](Stream s) { CHECK(MemcpyAsync(to.address, from.address, bytes, s)); });
}
void Vulkan::copy(VkCommandBuffer c, const Buf& from, size_t at, const Img& to) const {
  const Picture& p = *handle<Picture*>(to.i);
  Copy r = {};
  r.from_type = MEMORY_ANY, r.from_device = from.address + at, r.from_pitch = r.bytes = static_cast<size_t>(p.w) * p.texel;
  r.to_type = MEMORY_ARRAY, r.to_array = p.array, r.rows = p.h;
  handle<Work*>(c)->steps.emplace_back([=](Stream s) { CHECK(Memcpy2DAsync(&r, s)); });
}
void Vulkan::copy(VkCommandBuffer c, const Img& from, const Buf& to, size_t at, int row) const {
  const Picture& p = *handle<Picture*>(from.i);
  Copy r = {};
  r.from_type = MEMORY_ARRAY, r.from_array = p.array, r.bytes = static_cast<size_t>(p.w) * p.texel, r.rows = p.h;
  r.to_type = MEMORY_ANY, r.to_device = to.address + at, r.to_pitch = static_cast<size_t>(row) * p.texel;
  handle<Work*>(c)->steps.emplace_back([=](Stream s) { CHECK(Memcpy2DAsync(&r, s)); });
}

bool Vulkan::on_gpu(const void* memory, ptrdiff_t stride) const {
  const Cuda::Here here(*cuda_);
  const auto address = reinterpret_cast<uintptr_t>(memory);
  unsigned kind = 0;
  int device = 0;
  if (!memory || driver().PointerGetAttribute(&kind, POINTER_MEMORY, address) || kind != MEMORY_DEVICE) return false;  // it knows only memory of CUDA
  CHECK(PointerGetAttribute(&device, POINTER_DEVICE, address));
  if (device != cuda_->number)
    throw Failure(RIFE_BAD_ARGUMENT, "a frame is in the memory of GPU " + std::to_string(device) + ", and the network on GPU " + std::to_string(cuda_->number));
  if (stride <= 0) throw Failure(RIFE_BAD_ARGUMENT, "the rows of a frame in the memory of a GPU go from top to bottom");
  return true;
}
void Vulkan::copy_in(VkCommandBuffer c, const void* from, ptrdiff_t stride, const Img& to) const {
  const Picture& p = *handle<Picture*>(to.i);
  Copy r = {};
  r.from_type = MEMORY_DEVICE, r.from_device = reinterpret_cast<uintptr_t>(from), r.from_pitch = static_cast<size_t>(stride);
  r.to_type = MEMORY_ARRAY, r.to_array = p.array, r.bytes = static_cast<size_t>(p.w) * p.texel, r.rows = p.h;
  handle<Work*>(c)->steps.emplace_back([=](Stream s) { CHECK(Memcpy2DAsync(&r, s)); });
}
void Vulkan::copy_in(VkCommandBuffer c, const void* from, ptrdiff_t stride, const Buf& to, size_t pitch, size_t row, int rows) const {
  copy_rows(c, reinterpret_cast<uintptr_t>(from), static_cast<size_t>(stride), to.address, pitch, row, rows);
}
void Vulkan::copy_out(VkCommandBuffer c, const Buf& from, size_t at, size_t pitch, void* to, ptrdiff_t stride, size_t row, int rows) const {
  copy_rows(c, from.address + at, pitch, reinterpret_cast<uintptr_t>(to), static_cast<size_t>(stride), row, rows);
}

void Vulkan::upload(const Buf& b, const void* data, size_t bytes) {
  const Cuda::Here here(*cuda_);
  CHECK(MemcpyAsync(b.address, reinterpret_cast<uintptr_t>(data), bytes, cuda_->stream));
  CHECK(StreamSynchronize(cuda_->stream));
}
void Vulkan::download(const Buf& b, void* data, size_t bytes) {
  const Cuda::Here here(*cuda_);
  CHECK(MemcpyAsync(reinterpret_cast<uintptr_t>(data), b.address, bytes, cuda_->stream));
  CHECK(StreamSynchronize(cuda_->stream));
}

// ------------------------------------------------------------------------------------------------------------ launches

Launch Vulkan::launch(const Kernel& kernel, const std::string& role, const std::vector<Bind>& binds, const std::vector<char>& args, uint32_t gx, uint32_t gy,
                      uint32_t gz) {
  const Cuda::Here here(*cuda_);
  auto p = std::make_unique<Prepared>();
  std::string name = kernel.name, longer = name;  // with as many of its constants as there is a kernel for (kernels.txt)
  for (const int c : kernel.constants) {
    longer += "_" + std::to_string(c);
    if (cuda_kernels().count(longer)) name = longer;
  }
  p->name = name;
  succeed(driver().ModuleGetFunction(&p->function, cuda_->module, name.c_str()), name.c_str());
  const auto put = [&](size_t at, const void* data, size_t bytes) { std::memcpy(p->parameters.data() + at, data, bytes); };
  const auto value = [&](const Bind& b) -> Address {
    if (b.type == VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER)
      return cuda_->sampled(*handle<Picture*>(b.image.imageView), static_cast<int>(reinterpret_cast<uintptr_t>(b.image.sampler)) - 1);
    if (b.type == VK_DESCRIPTOR_TYPE_STORAGE_IMAGE) return cuda_->written(*handle<Picture*>(b.image.imageView));
    return address_of(b.buffer.buffer) + b.buffer.offset;
  };
  const auto translated = cuda_kernels().find(name);
  if (translated == cuda_kernels().end()) {  // written for CUDA: one block of arguments, which begins with the images
    p->parameters = args, p->args = 0, p->lanes[0] = kernel.lanes, p->lanes[1] = p->lanes[2] = 1;
    for (size_t i = 0; i < binds.size(); ++i) {
      const Address v = value(binds[i]);
      put(8 * i, &v, sizeof(v));
    }
  } else {
    const CudaKernel& k = translated->second;
    p->parameters.assign(k.bytes, 0), p->args = std::max(k.args, 0);
    std::copy_n(k.lanes, 3, p->lanes);
    if (k.args >= 0) put(k.args, args.data(), args.size());
    for (size_t i = 0; i < kernel.constants.size() && i < k.constants.size(); ++i)
      if (k.constants[i] >= 0) put(k.constants[i], &kernel.constants[i], sizeof(int));
    if (k.lanes_are >= 0) p->lanes[0] = kernel.constants[k.lanes_are];
    for (size_t i = 0; i < binds.size() && i < k.slots.size(); ++i) {
      const CudaKernel::Slot& to = k.slots[i];
      if (!to.bytes) continue;
      const Address v = value(binds[i]);
      if (binds[i].type == VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER) {  // weights, in constant memory that belongs to this kernel
        Address weights = 0;
        CHECK(ModuleGetGlobal(&weights, nullptr, cuda_->module, (name + "_weights").c_str()));
        CHECK(MemcpyAsync(weights, v, to.bytes, cuda_->stream));
      } else {
        put(to.at, &v, sizeof(v));
      }
    }
  }
  Launch l{kernel, role, nullptr, handle<VkDescriptorSet>(p.get()), translated == cuda_kernels().end() ? p->parameters : args, {gx, gy, gz}};
  cuda_->prepared.push_back(std::move(p));
  return l;
}

void Vulkan::record(VkCommandBuffer c, const Launch& l) const {
  const Prepared& p = *handle<Prepared*>(l.set);
  std::vector<char> parameters = p.parameters;
  std::copy(l.args.begin(), l.args.end(), parameters.begin() + p.args);  // the time may be another one
  const uint32_t x = l.groups[0], y = l.groups[1], z = l.groups[2];
  handle<Work*>(c)->steps.emplace_back([&p, x, y, z, parameters = std::move(parameters)](Stream s) {
    size_t bytes = parameters.size();
    void* extra[] = {reinterpret_cast<void*>(1), const_cast<char*>(parameters.data()), reinterpret_cast<void*>(2), &bytes, nullptr};
    succeed(driver().LaunchKernel(p.function, x, y, z, p.lanes[0], p.lanes[1], p.lanes[2], 0, s, nullptr, extra), p.name.c_str());
  });
}
void Vulkan::barrier(VkCommandBuffer) const {}  // what a stream gets runs one after the other
// Nothing is compiled here: all kernels are ready at once
void Vulkan::hurry(const Pipe&) const {}
int Vulkan::stop() const { return 0; }
const std::map<std::string, Pipe>& Vulkan::pipelines() const { return pipes_; }
PFN_vkVoidFunction Vulkan::function(const char*) const { return nullptr; }

// ------------------------------------------------------------------------------------------------------------ running

VkCommandBuffer Vulkan::commands() {
  cuda_->work.push_back(std::make_unique<Work>());
  return handle<VkCommandBuffer>(cuda_->work.back().get());
}
void Vulkan::begin(VkCommandBuffer c, bool) const { handle<Work*>(c)->steps.clear(); }
void Vulkan::end(VkCommandBuffer) const {}

VkFence Vulkan::fence() {
  const Cuda::Here here(*cuda_);
  auto f = std::make_unique<Fence>();
  CHECK(EventCreate(&f->event, EVENT_BLOCKS));
  cuda_->fences.push_back(std::move(f));
  return handle<VkFence>(cuda_->fences.back().get());
}
VkQueryPool Vulkan::timestamps(uint32_t n) {
  const Cuda::Here here(*cuda_);
  cuda_->stamps.push_back(std::make_unique<Stamps>());
  std::vector<Event>& events = cuda_->stamps.back()->events;
  events.resize(n);
  for (Event& e : events) CHECK(EventCreate(&e, EVENT_BLOCKS));
  return handle<VkQueryPool>(cuda_->stamps.back().get());
}
void Vulkan::forget(VkCommandBuffer, VkQueryPool, uint32_t) const {}
void Vulkan::stamp(VkCommandBuffer c, VkQueryPool pool, uint32_t i) const {
  const Event e = handle<Stamps*>(pool)->events[i];
  handle<Work*>(c)->steps.emplace_back([e](Stream s) { CHECK(EventRecord(e, s)); });
}
std::vector<uint64_t> Vulkan::ticks(VkQueryPool pool, uint32_t n) const {
  const Cuda::Here here(*cuda_);
  const std::vector<Event>& events = handle<Stamps*>(pool)->events;
  CHECK(EventSynchronize(events[n - 1]));
  std::vector<uint64_t> t(n, 0);
  for (uint32_t i = 1; i < n; ++i) {
    float ms = 0;
    CHECK(EventElapsedTime(&ms, events[0], events[i]));
    t[i] = static_cast<uint64_t>(static_cast<double>(ms) * 1e6);
  }
  return t;
}

void Vulkan::enqueue(VkCommandBuffer c, VkFence done) {
  const Cuda::Here here(*cuda_);
  const std::lock_guard<std::mutex> lock(queue_mutex_);
  for (const auto& step : handle<Work*>(c)->steps) step(cuda_->stream);
  CHECK(EventRecord(handle<Fence*>(done)->event, cuda_->stream));
}
void Vulkan::submit(VkCommandBuffer c, VkFence done) { enqueue(c, done); }
void Vulkan::send_setup() {}
// Copies beside the computing (Device::copies_beside): not here
void Vulkan::send(Lane, VkCommandBuffer, const std::vector<VkSemaphore>&, VkSemaphore, VkFence) {}
VkSemaphore Vulkan::semaphore() { return VK_NULL_HANDLE; }
VkCommandBuffer Vulkan::copying(const Buf&, const Buf&, size_t) { return VK_NULL_HANDLE; }
void Vulkan::wait(VkFence done) const {
  const Cuda::Here here(*cuda_);
  CHECK(EventSynchronize(handle<Fence*>(done)->event));
}
void Vulkan::run(const std::function<void(VkCommandBuffer)>& f, const std::function<void()>& meanwhile) {
  if (!own_) own_ = commands(), own_done_ = fence();
  begin(own_);
  f(own_);
  submit(own_, own_done_);
  if (meanwhile) meanwhile();
  wait(own_done_);
}

// What the C++ of the Vulkan engine calls only for other GPUs or for measurements of its own kernels
void Vulkan::check(VkResult r, const std::string& what) {
  if (r != VK_SUCCESS) throw Failure(RIFE_FAILED, what + " with CUDA");
}
const std::map<std::string, Spirv>& embedded_kernels() {
  static const std::map<std::string, Spirv> none;
  return none;
}
const std::map<std::string, Spirv>& measuring_kernels() { return embedded_kernels(); }
rife_rates Engine::measure(int, const std::string&, bool) { throw Failure(RIFE_BAD_ARGUMENT, "the rates of a GPU are measured with Vulkan"); }
