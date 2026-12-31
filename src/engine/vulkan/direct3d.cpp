#ifndef _MSC_VER
#define WIDL_EXPLICIT_AGGREGATE_RETURNS  // MinGW's headers: methods return structures as Microsoft's compiler does it
#endif
#include "direct3d.h"

#include <d3d11_4.h>
#include <d3d12.h>
#include <windows.h>
#include <wrl/client.h>

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <iterator>
#include <mutex>
#include <string>
#include <tuple>
#include <type_traits>
#include <utility>
#include <vector>

#include "../../core/failure.h"
#include "../engine.h"

using Microsoft::WRL::ComPtr;

namespace direct3d {

namespace {

void check(HRESULT r, const char* what) {
  if (SUCCEEDED(r)) return;
  char code[16];
  std::snprintf(code, sizeof(code), "0x%08lx", static_cast<unsigned long>(r));
  throw Failure(RIFE_FAILED, std::string("Direct3D, ") + what + ": " + code);
}
void require(bool ok, const char* what) {
  if (!ok) throw Failure(RIFE_BAD_ARGUMENT, std::string("a texture of Direct3D: ") + what);
}

struct Format {
  rife_format format;
  DXGI_FORMAT whole, plane[2];  // of ours
  DXGI_FORMAT like[2];          // others that have the same bits
};
constexpr Format kFormats[] = {
    {RIFE_RGBA8, DXGI_FORMAT_R8G8B8A8_UNORM, {DXGI_FORMAT_R8G8B8A8_UNORM}, {DXGI_FORMAT_R8G8B8A8_TYPELESS, DXGI_FORMAT_R8G8B8A8_UNORM_SRGB}},
    {RIFE_BGRA8, DXGI_FORMAT_B8G8R8A8_UNORM, {DXGI_FORMAT_B8G8R8A8_UNORM}, {DXGI_FORMAT_B8G8R8A8_TYPELESS, DXGI_FORMAT_B8G8R8A8_UNORM_SRGB}},
    {RIFE_RGB10A2, DXGI_FORMAT_R10G10B10A2_UNORM, {DXGI_FORMAT_R10G10B10A2_UNORM}, {DXGI_FORMAT_R10G10B10A2_TYPELESS}},
    {RIFE_RGBA16F, DXGI_FORMAT_R16G16B16A16_FLOAT, {DXGI_FORMAT_R16G16B16A16_FLOAT}, {DXGI_FORMAT_R16G16B16A16_TYPELESS}},
    {RIFE_NV12, DXGI_FORMAT_NV12, {DXGI_FORMAT_R8_UNORM, DXGI_FORMAT_R8G8_UNORM}, {}},
    {RIFE_P010, DXGI_FORMAT_P010, {DXGI_FORMAT_R16_UNORM, DXGI_FORMAT_R16G16_UNORM}, {}},
};

template <class Fence>
void wait_for(Fence* fence, uint64_t value) {
  constexpr DWORD kLongest = 2000;  // ms
  if (fence->GetCompletedValue() >= value) return;
  const HANDLE there = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  const HRESULT r = fence->SetEventOnCompletion(value, there);
  const bool late = SUCCEEDED(r) && WaitForSingleObject(there, kLongest) != WAIT_OBJECT_0;
  CloseHandle(there);
  check(r, "fence");
  if (late) throw Failure(RIFE_FAILED, "the fence of a frame or an output has not reached " + std::to_string(value) + " after 2 seconds");
}

template <class Shared>
Handle handle_of(const ComPtr<Shared>& texture, ID3D12Device* twelve) {
  Handle h;
  if constexpr (std::is_same_v<Shared, ID3D12Resource>) {
    h.twelve = true;
    check(twelve->CreateSharedHandle(texture.Get(), nullptr, GENERIC_ALL, nullptr, &h.handle), "handle of a texture");
  } else {
    ComPtr<IDXGIResource1> shared;
    check(texture.As(&shared), "handle of a texture");
    check(shared->CreateSharedHandle(nullptr, DXGI_SHARED_RESOURCE_READ | DXGI_SHARED_RESOURCE_WRITE, nullptr, &h.handle), "handle of a texture");
  }
  return h;
}

}  // namespace

bool same_gpu(const std::string& luid, const void* other) {
  const HMODULE library = LoadLibraryW(L"dxgi.dll");
  using Create = HRESULT(WINAPI*)(REFIID, void**);
  const auto create = library ? reinterpret_cast<Create>(reinterpret_cast<void*>(GetProcAddress(library, "CreateDXGIFactory1"))) : nullptr;
  ComPtr<IDXGIFactory1> factory;
  if (!create || FAILED(create(IID_PPV_ARGS(&factory)))) return false;
  DXGI_ADAPTER_DESC1 two[2] = {};
  int found = 0;
  ComPtr<IDXGIAdapter1> adapter;
  for (UINT i = 0; factory->EnumAdapters1(i, adapter.ReleaseAndGetAddressOf()) == S_OK; ++i) {
    DXGI_ADAPTER_DESC1 d;
    if (FAILED(adapter->GetDesc1(&d))) continue;
    if (!std::memcmp(&d.AdapterLuid, luid.data(), sizeof(LUID))) two[0] = d, found |= 1;
    if (!std::memcmp(&d.AdapterLuid, other, sizeof(LUID))) two[1] = d, found |= 2;
  }
  const auto model = [](const DXGI_ADAPTER_DESC1& d) { return std::tuple(d.VendorId, d.DeviceId, d.SubSysId, d.Revision); };
  return found == 3 && model(two[0]) == model(two[1]);
}

// One of the two is the caller's. With Direct3D 11 there is also one of 12 for textures with two planes, which 11 can only copy together
struct Caller {
  ComPtr<IUnknown> identity;  // of its device: other pointers to one object may differ
  ComPtr<ID3D11Device5> eleven;
  ComPtr<ID3D11DeviceContext4> context;
  ComPtr<ID3D11Fence> fence11;
  ComPtr<ID3D12Device> twelve;
  ComPtr<ID3D12CommandQueue> queue;
  ComPtr<ID3D12Fence> fence12;  // the same fence, if there are both
  std::mutex mutex;             // of the following and the order of what signals it
  uint64_t value = 0;

  explicit Caller(ID3D11Device* of) {
    check(of->QueryInterface(IID_PPV_ARGS(&eleven)), "this Windows is too old, 10 from version 1703 on is needed");
    check(of->QueryInterface(IID_PPV_ARGS(&identity)), "device");
    ComPtr<ID3D11DeviceContext> c;
    ComPtr<ID3D11Multithread> threads;
    eleven->GetImmediateContext(&c);
    check(c.As(&context), "context"), check(c.As(&threads), "context");
    threads->SetMultithreadProtected(TRUE);  // the caller may draw while a call copies
    check(eleven->CreateFence(0, D3D11_FENCE_FLAG_SHARED, IID_PPV_ARGS(&fence11)), "fence");
  }
  explicit Caller(const ComPtr<ID3D12Device>& of) : twelve(of) {
    check(of.As(&identity), "device");
    check(twelve->CreateFence(0, D3D12_FENCE_FLAG_NONE, IID_PPV_ARGS(&fence12)), "fence");
    make_queue();
  }
  ComPtr<IDXGIAdapter> adapter() const {  // of a device of 11
    ComPtr<IDXGIDevice> dxgi;
    ComPtr<IDXGIAdapter> its;
    check(eleven.As(&dxgi), "adapter"), check(dxgi->GetAdapter(&its), "adapter");
    return its;
  }
  void need_twelve() {
    if (twelve) return;
    const HMODULE library = LoadLibraryW(L"d3d12.dll");
    const auto create = library ? reinterpret_cast<PFN_D3D12_CREATE_DEVICE>(reinterpret_cast<void*>(GetProcAddress(library, "D3D12CreateDevice"))) : nullptr;
    require(create, "this Windows has no Direct3D 12, which textures with two planes need");
    ComPtr<ID3D12Device> made;
    check(create(adapter().Get(), D3D_FEATURE_LEVEL_11_0, IID_PPV_ARGS(&made)), "Direct3D 12");
    HANDLE handle = nullptr;
    check(fence11->CreateSharedHandle(nullptr, GENERIC_ALL, nullptr, &handle), "fence");
    const HRESULT r = made->OpenSharedHandle(handle, IID_PPV_ARGS(&fence12));
    CloseHandle(handle);
    check(r, "fence");
    twelve = made;
    make_queue();
  }
  void make_queue() {
    const D3D12_COMMAND_QUEUE_DESC beside_the_drawing = {D3D12_COMMAND_LIST_TYPE_COMPUTE, 0, D3D12_COMMAND_QUEUE_FLAG_NONE, 0};
    check(twelve->CreateCommandQueue(&beside_the_drawing, IID_PPV_ARGS(&queue)), "queue");
  }
  void wait(uint64_t until) const {
    if (fence11)
      wait_for(fence11.Get(), until);
    else
      wait_for(fence12.Get(), until);
  }
  // With `mutex`: what the context has got so far begins, and is done at the value that this returns
  uint64_t flush() {
    check(context->Signal(fence11.Get(), ++value), "fence");
    context->Flush();
    return value;
  }
};

struct Texture::State {
  std::shared_ptr<Caller> device;
  ComPtr<ID3D11Texture2D> eleven;  // one of them
  ComPtr<ID3D12Resource> twelve;
  ComPtr<ID3D12Fence> fence;  // of the caller, with Direct3D 12
  const Format* format = nullptr;
  UINT mips = 1, slices = 1;
  bool shared = false, writable = false;
};

Texture::Texture(rife_memory_info& info) : state_(std::make_unique<State>()) {
  State& s = *state_;
  auto* const given = reinterpret_cast<IUnknown*>(info.handle);  // NOLINT(performance-no-int-to-ptr)
  require(given, "it is NULL");
  DXGI_FORMAT format = DXGI_FORMAT_UNKNOWN;
  UINT samples = 1;
  if (info.kind == RIFE_D3D11_TEXTURE) {
    check(given->QueryInterface(IID_PPV_ARGS(&s.eleven)), "this is no ID3D11Texture2D");
    D3D11_TEXTURE2D_DESC d;
    s.eleven->GetDesc(&d);
    format = d.Format, samples = d.SampleDesc.Count, s.mips = d.MipLevels, s.slices = d.ArraySize;
    info.width = static_cast<int>(d.Width), info.height = static_cast<int>(d.Height);
    constexpr UINT kKinds = D3D11_RESOURCE_MISC_SHARED_NTHANDLE | D3D11_RESOURCE_MISC_SHARED_KEYEDMUTEX;
    s.shared = (d.MiscFlags & kKinds) == D3D11_RESOURCE_MISC_SHARED_NTHANDLE;
    s.writable = d.BindFlags & D3D11_BIND_UNORDERED_ACCESS;
  } else {
    check(given->QueryInterface(IID_PPV_ARGS(&s.twelve)), "this is no ID3D12Resource");
    const D3D12_RESOURCE_DESC d = s.twelve->GetDesc();
    require(d.Dimension == D3D12_RESOURCE_DIMENSION_TEXTURE2D, "it has not two dimensions");
    format = d.Format, samples = d.SampleDesc.Count, s.mips = d.MipLevels, s.slices = d.DepthOrArraySize;
    info.width = static_cast<int>(d.Width), info.height = static_cast<int>(d.Height);
    D3D12_HEAP_FLAGS heap = D3D12_HEAP_FLAG_NONE;
    s.shared = SUCCEEDED(s.twelve->GetHeapProperties(nullptr, &heap)) && heap & D3D12_HEAP_FLAG_SHARED;
    s.writable = d.Flags & D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS;
    if (info.fence)
      check(reinterpret_cast<IUnknown*>(info.fence)->QueryInterface(IID_PPV_ARGS(&s.fence)), "this is no ID3D12Fence");  // NOLINT(performance-no-int-to-ptr)
  }
  s.format = std::find_if(std::begin(kFormats), std::end(kFormats),
                          [&](const Format& f) { return f.whole == format || (format && (f.like[0] == format || f.like[1] == format)); });
  if (s.format == std::end(kFormats)) throw Failure(RIFE_BAD_ARGUMENT, "textures of the DXGI format " + std::to_string(format) + " cannot be frames");
  require(samples == 1, "it has several samples a pixel");
  s.shared = s.shared && s.format->whole == format && s.mips == 1 && s.slices == 1;
  info.format = s.format->format;

  static std::mutex mutex;
  static std::vector<std::weak_ptr<Caller>> all;  // one for every device of the callers
  const std::lock_guard<std::mutex> lock(mutex);
  all.erase(std::remove_if(all.begin(), all.end(), [](const auto& d) { return d.expired(); }), all.end());
  ComPtr<ID3D11Device> eleven;
  ComPtr<ID3D12Device> twelve;
  ComPtr<IUnknown> identity;
  if (s.eleven)
    s.eleven->GetDevice(&eleven), check(eleven.As(&identity), "device");
  else
    check(s.twelve->GetDevice(IID_PPV_ARGS(&twelve)), "device"), check(twelve.As(&identity), "device");
  for (const auto& known : all)
    if (const auto d = known.lock(); d && d->identity == identity) s.device = d;
  if (s.device) return;
  s.device = eleven ? std::make_shared<Caller>(eleven.Get()) : std::make_shared<Caller>(twelve);
  all.push_back(s.device);
}
Texture::~Texture() = default;

Handle Texture::open() const {
  const State& s = *state_;
  if (!s.shared) return {};
  return s.eleven ? handle_of(s.eleven, nullptr) : handle_of(s.twelve, s.device->twelve.Get());
}
bool Texture::writable() const { return state_->writable; }
int Texture::slices() const { return static_cast<int>(state_->slices); }

bool Texture::is_on(const std::string& luid) const {
  LUID its = {};
  if (state_->twelve) {
    its = state_->device->twelve->GetAdapterLuid();
  } else {
    DXGI_ADAPTER_DESC d;
    check(state_->device->adapter()->GetDesc(&d), "adapter");
    its = d.AdapterLuid;
  }
  if (luid.size() != sizeof(its)) return false;
  if (!std::memcmp(&its, luid.data(), sizeof(its))) return true;
  // Remote desktop can give the same GPU a second adapter. A second Vulkan GPU of the same model makes this ambiguous.
  if (!same_gpu(luid, &its)) return false;
  static const auto all = Engine::gpus();
  return std::none_of(all.begin(), all.end(), [&](const Engine::Gpu& g) { return g.luid != luid && !g.luid.empty() && same_gpu(g.luid, &its); });
}

void Texture::wait(uint64_t value) const {
  if (value && state_->twelve) require(state_->fence, "it was imported without a fence"), wait_for(state_->fence.Get(), value);
}
std::function<void()> Texture::begin() const {
  if (!state_->eleven) return [] {};
  const std::lock_guard<std::mutex> lock(state_->device->mutex);
  return [device = state_->device, begun = state_->device->flush()] { device->wait(begun); };
}
void Texture::signal(uint64_t value) const {
  if (value && state_->twelve) check(state_->fence->Signal(value), "fence");
}

struct Copies::State {
  std::shared_ptr<Caller> device;
  const Format* format = nullptr;
  UINT w = 0, h = 0;
  bool apart = false;               // the planes
  ComPtr<ID3D11Texture2D> whole;    // with Direct3D 11: what its context copies from and to
  ComPtr<ID3D12Resource> whole_12;  // the same, opened by our device of 12
  ComPtr<ID3D12Resource> plane[2];  // not for a texture with one plane of Direct3D 11: `whole` serves
  ComPtr<ID3D12CommandAllocator> memory;
  ComPtr<ID3D12GraphicsCommandList> list;
  uint64_t done = 0;  // the value of the fence when the last copy is

  int count() const { return apart ? 2 : 1; }

  // Copies every plane between ours and a texture whose first subresource of it is `at`, `apart` from plane to plane. With the mutex of the device
  void copy(ID3D12Resource* theirs, UINT at, UINT apart, bool in) {
    check(memory->Reset(), "commands"), check(list->Reset(memory.Get(), nullptr), "commands");
    for (UINT p = 0; p < static_cast<UINT>(count()); ++p) {
      D3D12_RESOURCE_BARRIER b[2] = {};
      b[0].Transition = {theirs, at + p * apart, D3D12_RESOURCE_STATE_COMMON, in ? D3D12_RESOURCE_STATE_COPY_SOURCE : D3D12_RESOURCE_STATE_COPY_DEST};
      b[1].Transition = {plane[p].Get(), 0, D3D12_RESOURCE_STATE_COMMON, in ? D3D12_RESOURCE_STATE_COPY_DEST : D3D12_RESOURCE_STATE_COPY_SOURCE};
      list->ResourceBarrier(2, b);
      D3D12_TEXTURE_COPY_LOCATION outside = {}, ours = {};
      outside.pResource = theirs, outside.SubresourceIndex = at + p * apart, ours.pResource = plane[p].Get();
      const D3D12_BOX box = {0, 0, 0, w >> p, h >> p, 1};
      list->CopyTextureRegion(in ? &ours : &outside, 0, 0, 0, in ? &outside : &ours, &box);
      for (auto& one : b) std::swap(one.Transition.StateBefore, one.Transition.StateAfter);
      list->ResourceBarrier(2, b);
    }
    check(list->Close(), "commands");
    ID3D12CommandList* const all[] = {list.Get()};
    device->queue->ExecuteCommandLists(1, all);
    check(device->queue->Signal(device->fence12.Get(), ++device->value), "fence");
  }
  void copy(const Texture::State& t, UINT slice, bool in) {
    const UINT at = slice * t.mips;
    ID3D11DeviceContext4* const c = device->context.Get();
    if (whole && in) {
      const D3D11_BOX box = {0, 0, 0, w, h, 1};
      c->CopySubresourceRegion(whole.Get(), 0, 0, 0, 0, t.eleven.Get(), at, &box);
      device->flush();
    }
    if (plane[0]) {
      if (whole && in) check(device->queue->Wait(device->fence12.Get(), device->value), "fence");
      copy(whole ? whole_12.Get() : t.twelve.Get(), whole ? 0 : at, whole ? 1 : t.mips * t.slices, in);
      if (whole && !in) check(c->Wait(device->fence11.Get(), device->value), "fence");
    }
    if (whole && !in) {
      const D3D11_BOX box = {0, 0, 0, w, h, 1};
      c->CopySubresourceRegion(t.eleven.Get(), at, 0, 0, 0, whole.Get(), 0, &box);
      device->flush();
    }
    done = device->value;
  }
};

Copies::Copies(const Texture& like, int width, int height, bool written, bool apart) : state_(std::make_unique<State>()) {
  State& s = *state_;
  s.device = like.state_->device, s.format = like.state_->format, s.apart = s.format->plane[1] && (apart || !s.device->eleven);
  const UINT to = s.format->plane[1] ? 1 : 0;  // two planes: even sizes, as the colour has half of them
  s.w = (static_cast<UINT>(width) + to) & ~to, s.h = (static_cast<UINT>(height) + to) & ~to;
  Caller& d = *s.device;
  if (d.eleven) {
    D3D11_TEXTURE2D_DESC t = {s.w, s.h, 1, 1, s.format->whole, {1, 0}, D3D11_USAGE_DEFAULT, D3D11_BIND_SHADER_RESOURCE, 0, 0};
    if (written && !s.apart) t.BindFlags |= D3D11_BIND_UNORDERED_ACCESS;
    t.MiscFlags = D3D11_RESOURCE_MISC_SHARED | D3D11_RESOURCE_MISC_SHARED_NTHANDLE;
    check(d.eleven->CreateTexture2D(&t, nullptr, &s.whole), "texture to share");
    if (!s.apart) return;
    {
      const std::lock_guard<std::mutex> lock(d.mutex);
      d.need_twelve();
    }
    const Handle h = handle_of(s.whole, nullptr);
    const HRESULT r = d.twelve->OpenSharedHandle(h.handle, IID_PPV_ARGS(&s.whole_12));
    CloseHandle(h.handle);
    check(r, "texture to share with Direct3D 12");
  }
  const D3D12_HEAP_PROPERTIES heap = {D3D12_HEAP_TYPE_DEFAULT, D3D12_CPU_PAGE_PROPERTY_UNKNOWN, D3D12_MEMORY_POOL_UNKNOWN, 0, 0};
  for (int p = 0; p < s.count(); ++p) {
    D3D12_RESOURCE_DESC t = {};
    t.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D, t.Width = s.w >> p, t.Height = s.h >> p, t.DepthOrArraySize = t.MipLevels = 1;
    t.Format = s.format->plane[p], t.SampleDesc.Count = 1, t.Flags = written ? D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS : D3D12_RESOURCE_FLAG_NONE;
    check(d.twelve->CreateCommittedResource(&heap, D3D12_HEAP_FLAG_SHARED, &t, D3D12_RESOURCE_STATE_COMMON, nullptr, IID_PPV_ARGS(&s.plane[p])),
          "texture to share");
  }
  constexpr D3D12_COMMAND_LIST_TYPE kType = D3D12_COMMAND_LIST_TYPE_COMPUTE;
  check(d.twelve->CreateCommandAllocator(kType, IID_PPV_ARGS(&s.memory)), "commands");
  check(d.twelve->CreateCommandList(0, kType, s.memory.Get(), nullptr, IID_PPV_ARGS(&s.list)), "commands");
  check(s.list->Close(), "commands");
}
Copies::~Copies() {
  try {
    waiting()();
  } catch (const std::exception&) {  // NOLINT(bugprone-empty-catch): the device is lost
  }
}

bool Copies::fits(const Texture& t) const { return state_->device == t.state_->device && state_->format == t.state_->format; }
int Copies::count() const { return state_->count(); }
Handle Copies::open(int plane) const {
  const State& s = *state_;
  return s.plane[plane] ? handle_of(s.plane[plane], s.device->twelve.Get()) : handle_of(s.whole, nullptr);
}
std::function<void()> Copies::waiting() const {
  return [device = state_->device, done = state_->done] { device->wait(done); };
}

void Copies::in(const Texture& from, int slice) {
  waiting()();
  const std::lock_guard<std::mutex> lock(state_->device->mutex);
  state_->copy(*from.state_, static_cast<UINT>(slice), true);
}
void Copies::out(const Texture& to, int slice, uint64_t value) const {
  const Texture::State& t = *to.state_;
  {
    const std::lock_guard<std::mutex> lock(state_->device->mutex);
    state_->copy(t, static_cast<UINT>(slice), false);
    if (t.twelve && value) check(state_->device->queue->Signal(t.fence.Get(), value), "fence");
  }
  if (t.twelve && !t.fence) waiting()();  // nothing else can tell the caller
}

}  // namespace direct3d
