// Whether frames in textures of Direct3D 12 and 11 (rife_shared) give the pictures of the way through the computer's memory, and how long all take. Windows
// only. "shared": textures with the flags for it, which Vulkan opens itself. "slice": one of an array without them, as decoders leave it, which is copied.
//   direct3d MODEL.gguf [1080|2160 FORMAT... | planes]
// Every line is a test: "ok" or what went wrong. With a height it times that instead, 30 seconds for a format. The writer is held back for 100 ms, so that only
// the fence says when a frame is there. No window, no sound.
#include <d3d11_4.h>
#include <d3d12.h>
#include <dxgi1_6.h>
#include <windows.h>
#include <wrl/client.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <memory>
#include <random>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

#include "rife.h"

using Microsoft::WRL::ComPtr;
using Bytes = std::vector<unsigned char>;

static void check(HRESULT r, const char* what) {
  char text[128];
  std::snprintf(text, sizeof(text), "%s: 0x%08lx", what, static_cast<unsigned long>(r));
  if (FAILED(r)) throw std::runtime_error(text);
}
static void check(bool ok, const char* what) {
  if (!ok) throw std::runtime_error(std::string(what) + ": " + rife_error());
}

struct Kind {
  const char* name;
  rife_format format;
  DXGI_FORMAT dxgi;
  int texel;  // bytes; of the luma for the last two
  rife_video video;
  bool planar() const { return !video.rgb; }
  // Of a picture without gaps
  size_t row(int w) const { return static_cast<size_t>(w) * texel; }
  size_t bytes(int w, int h) const { return row(w) * h * (planar() ? 3 : 2) / 2; }
};
static const Kind kKinds[] = {
    {"BGRA8", RIFE_BGRA8, DXGI_FORMAT_B8G8R8A8_UNORM, 4, {0, 0, 8, 0, 0, 1, 0, 0, RIFE_BGRA}},
    {"RGBA8", RIFE_RGBA8, DXGI_FORMAT_R8G8B8A8_UNORM, 4, {0, 0, 8, 0, 0, 1, 0, 0, RIFE_RGBA}},
    {"RGB10A2", RIFE_RGB10A2, DXGI_FORMAT_R10G10B10A2_UNORM, 4, {0, 0, 10, 0, 0, 1}},
    {"RGBA16F", RIFE_RGBA16F, DXGI_FORMAT_R16G16B16A16_FLOAT, 8, {0, 0, 32, 0, 0, 1, 0, 0, RIFE_RGBA}},
    {"NV12", RIFE_NV12, DXGI_FORMAT_NV12, 1, {0, 0, 8, 1, 1, 0}},
    {"P010", RIFE_P010, DXGI_FORMAT_P010, 2, {0, 0, 10, 1, 1, 0}},
};

// The same picture for both ways: planes for the host, and as it lies in a texture
struct Picture {
  Bytes plane[3], texture;
  ptrdiff_t stride[3] = {};
};
static float half_to_float(uint16_t h) {  // of 0 to 1
  const int e = h >> 10 & 31, m = h & 1023;
  return e ? std::ldexp(static_cast<float>(1024 + m), e - 25) : std::ldexp(static_cast<float>(m), -24);
}
template <class T>
static T* as(Bytes& b) {
  return reinterpret_cast<T*>(b.data());
}
static size_t host_plane(const Kind& k, int w, int h, int p, ptrdiff_t* stride) {
  const rife_video& v = k.video;
  if (v.order) return p ? 0 : (*stride = static_cast<ptrdiff_t>(w) * (v.bits == 32 ? 16 : 4)) * static_cast<size_t>(h);
  const int pw = p && k.planar() ? w / 2 : w, ph = p && k.planar() ? h / 2 : h;
  return (*stride = static_cast<ptrdiff_t>(pw) * (v.bits > 8 ? 2 : 1)) * static_cast<size_t>(ph);
}
// Smooth, and moved by `shift` pixels, with noise in the last bits
static Picture picture(const Kind& k, int w, int h, int shift) {
  std::mt19937 random(static_cast<unsigned>(shift));
  Picture p;
  p.texture.resize(k.bytes(w, h));
  for (int i = 0; i < 3; ++i) p.plane[i].resize(host_plane(k, w, h, i, &p.stride[i]));
  const auto value = [&](int x, int y, int c, unsigned most) {
    const double v = 0.5 + 0.35 * std::sin((x + shift) * 0.05 + c) * std::cos(y * 0.04 + c);
    return std::min(most, static_cast<unsigned>(v * most) + random() % 4);
  };
  if (k.planar()) {
    const bool wide = k.texel == 2;
    const size_t luma = static_cast<size_t>(w) * h;
    const auto put = [&](Bytes& plane, size_t n, size_t at, unsigned v) {
      if (wide)
        as<uint16_t>(plane)[n] = static_cast<uint16_t>(v), as<uint16_t>(p.texture)[at] = static_cast<uint16_t>(v << 6);
      else
        plane[n] = p.texture[at] = static_cast<unsigned char>(v);
    };
    const unsigned most = wide ? 1023 : 255;
    for (int y = 0; y < h; ++y)
      for (int x = 0; x < w; ++x) put(p.plane[0], static_cast<size_t>(y) * w + x, static_cast<size_t>(y) * w + x, value(x, y, 0, most));
    for (int y = 0; y < h / 2; ++y)
      for (int x = 0; x < w / 2; ++x)
        for (int c = 0; c < 2; ++c)
          put(p.plane[1 + c], static_cast<size_t>(y) * (w / 2) + x, luma + static_cast<size_t>(y) * w + 2 * x + c, value(2 * x, 2 * y, 1 + c, most));
    return p;
  }
  for (int y = 0; y < h; ++y)
    for (int x = 0; x < w; ++x) {
      const size_t n = static_cast<size_t>(y) * w + x;
      if (k.format == RIFE_RGB10A2) {
        uint32_t word = 3u << 30;
        for (int c = 0; c < 3; ++c) {
          const unsigned v = value(x, y, c, 1023);
          as<uint16_t>(p.plane[c])[n] = static_cast<uint16_t>(v), word |= v << 10 * c;
        }
        as<uint32_t>(p.texture)[n] = word;
      } else {
        for (int c = 0; c < 4; ++c) {
          if (k.format == RIFE_RGBA16F) {
            const auto v = static_cast<uint16_t>(c == 3 ? 0x3c00 : value(x, y, c, 0x3bff));
            as<uint16_t>(p.texture)[4 * n + c] = v, as<float>(p.plane[0])[4 * n + c] = half_to_float(v);
          } else {
            p.texture[4 * n + c] = p.plane[0][4 * n + c] = static_cast<unsigned char>(c == 3 ? 255 : value(x, y, c, 255));
          }
        }
      }
    }
  return p;
}
// The largest difference between what the host got and what lies in the texture, in codes; for RGBA16F in 1 / 2048
static double difference(const Kind& k, int w, int h, Picture& host, Bytes& texture) {
  double most = 0;
  const auto see = [&](double a, double b) { most = std::max(most, std::abs(a - b)); };
  const size_t n = static_cast<size_t>(w) * h;
  if (k.planar()) {
    const auto sample = [&](Bytes& b, size_t i) { return k.texel == 2 ? static_cast<double>(as<uint16_t>(b)[i]) : b[i]; };
    const double top = k.texel == 2 ? 64 : 1;
    for (size_t i = 0; i < n; ++i) see(sample(host.plane[0], i), sample(texture, i) / top);
    for (size_t i = 0; i < n / 2; ++i) see(sample(host.plane[1 + i % 2], i / 2), sample(texture, n + i) / top);
    return most;
  }
  for (size_t i = 0; i < n * 4; ++i) {
    if (k.format == RIFE_RGB10A2) {
      if (i % 4 < 3) see(as<uint16_t>(host.plane[i % 4])[i / 4], as<uint32_t>(texture)[i / 4] >> 10 * (i % 4) & 1023);
    } else if (k.format == RIFE_RGBA16F) {
      see(as<float>(host.plane[0])[i] * 2048., half_to_float(as<uint16_t>(texture)[i]) * 2048.);
    } else {
      see(host.plane[0][i], texture[i]);
    }
  }
  return most;
}

// The other program: textures and a fence that it shares, of Direct3D 12 or 11
class Program {
 public:
  virtual ~Program() = default;
  virtual rife_memory_info texture(const Kind& k, int w, int h, bool written, bool shared) = 0;  // the next one, from 0 on
  // Returns at once: the GPU writes when `hold` is over, and then the fence has the value that this returns
  virtual uint64_t write(int texture, const Bytes& data, bool hold) = 0;
  virtual void let() = 0;
  virtual Bytes read(int texture, uint64_t when) = 0;  // what is there when the fence has this value
  virtual bool counts() const = 0;                     // whether calls get values of a fence
  uint64_t value = 0;
};
constexpr int kSlices = 3, kSlice = 1;  // of an array, and the one that is used

class Program12 : public Program {
 public:
  explicit Program12(IDXGIAdapter1* adapter) {
    check(D3D12CreateDevice(adapter, D3D_FEATURE_LEVEL_11_0, IID_PPV_ARGS(&device_)), "Direct3D 12");
    const D3D12_COMMAND_QUEUE_DESC q = {D3D12_COMMAND_LIST_TYPE_DIRECT};
    check(device_->CreateCommandQueue(&q, IID_PPV_ARGS(&queue_)), "queue");
    check(device_->CreateFence(0, D3D12_FENCE_FLAG_NONE, IID_PPV_ARGS(&fence_)), "fence");
    check(device_->CreateFence(0, D3D12_FENCE_FLAG_NONE, IID_PPV_ARGS(&gate_)), "fence");
    check(device_->CreateFence(0, D3D12_FENCE_FLAG_NONE, IID_PPV_ARGS(&own_)), "fence");
  }
  ~Program12() override { finish(); }
  rife_memory_info texture(const Kind& k, int w, int h, bool written, bool shared) override {
    const D3D12_HEAP_PROPERTIES heap = {D3D12_HEAP_TYPE_DEFAULT};
    D3D12_RESOURCE_DESC d = {};
    d.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D, d.Width = static_cast<UINT64>(w), d.Height = static_cast<UINT>(h),
    d.DepthOrArraySize = shared ? 1 : kSlices, d.MipLevels = 1;
    d.Format = k.dxgi, d.SampleDesc.Count = 1, d.Flags = written && shared ? D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS : D3D12_RESOURCE_FLAG_NONE;
    Texture t;
    check(device_->CreateCommittedResource(&heap, shared ? D3D12_HEAP_FLAG_SHARED : D3D12_HEAP_FLAG_NONE, &d, D3D12_RESOURCE_STATE_COMMON, nullptr,
                                           IID_PPV_ARGS(&t.there)),
          "texture");
    t.planes = k.planar() ? 2 : 1;
    if (!shared) t.at = kSlice, t.apart = kSlices;
    d.DepthOrArraySize = 1;
    UINT64 bytes = 0;
    device_->GetCopyableFootprints(&d, 0, t.planes, 0, t.lies, t.rows, t.row, &bytes);
    for (const bool up : {true, false}) {
      const D3D12_HEAP_PROPERTIES host = {up ? D3D12_HEAP_TYPE_UPLOAD : D3D12_HEAP_TYPE_READBACK};
      D3D12_RESOURCE_DESC b = {};
      b.Dimension = D3D12_RESOURCE_DIMENSION_BUFFER, b.Width = bytes, b.Height = 1, b.DepthOrArraySize = b.MipLevels = 1, b.SampleDesc.Count = 1;
      b.Layout = D3D12_TEXTURE_LAYOUT_ROW_MAJOR;
      check(device_->CreateCommittedResource(&host, D3D12_HEAP_FLAG_NONE, &b, up ? D3D12_RESOURCE_STATE_GENERIC_READ : D3D12_RESOURCE_STATE_COPY_DEST, nullptr,
                                             IID_PPV_ARGS(up ? &t.up : &t.down)),
            "buffer");
    }
    textures_.push_back(t);
    rife_memory_info i = {};
    i.kind = RIFE_D3D12_RESOURCE, i.handle = reinterpret_cast<intptr_t>(t.there.Get()), i.fence = reinterpret_cast<intptr_t>(fence_.Get());
    return i;
  }
  bool counts() const override { return true; }
  uint64_t write(int texture, const Bytes& data, bool hold) override {
    Texture& t = textures_.at(static_cast<size_t>(texture));
    finish();  // of the upload buffer
    each_row(t, t.up.Get(), [&](unsigned char* there, size_t at, size_t n) { std::memcpy(there, data.data() + at, n); });
    if (hold) check(queue_->Wait(gate_.Get(), ++gates_), "wait");
    copy(t, true);
    check(queue_->Signal(fence_.Get(), ++value), "signal");
    return value;
  }
  void let() override { check(gate_->Signal(gates_), "signal"); }
  Bytes read(int texture, uint64_t when) override {
    Texture& t = textures_.at(static_cast<size_t>(texture));
    check(queue_->Wait(fence_.Get(), when), "wait");
    copy(t, false);
    finish();
    Bytes data;
    each_row(t, t.down.Get(),
             [&](const unsigned char* there, size_t at, size_t n) { data.resize(std::max(data.size(), at + n)), std::memcpy(&data[at], there, n); });
    return data;
  }

 private:
  struct Texture {
    ComPtr<ID3D12Resource> there, up, down;
    UINT planes = 1, at = 0, apart = 1, rows[2] = {};  // at: subresource of the first plane
    UINT64 row[2] = {};
    D3D12_PLACED_SUBRESOURCE_FOOTPRINT lies[2] = {};
  };
  template <class F>
  static void each_row(const Texture& t, ID3D12Resource* buffer, F f) {
    void* p = nullptr;
    check(buffer->Map(0, nullptr, &p), "map");
    size_t at = 0;
    for (UINT i = 0; i < t.planes; ++i)
      for (UINT y = 0; y < t.rows[i]; ++y, at += static_cast<size_t>(t.row[i]))
        f(static_cast<unsigned char*>(p) + t.lies[i].Offset + static_cast<size_t>(y) * t.lies[i].Footprint.RowPitch, at, static_cast<size_t>(t.row[i]));
    buffer->Unmap(0, nullptr);
  }
  void copy(Texture& t, bool in) {
    ComPtr<ID3D12CommandAllocator> memory;
    ComPtr<ID3D12GraphicsCommandList> list;
    check(device_->CreateCommandAllocator(D3D12_COMMAND_LIST_TYPE_DIRECT, IID_PPV_ARGS(&memory)), "commands");
    check(device_->CreateCommandList(0, D3D12_COMMAND_LIST_TYPE_DIRECT, memory.Get(), nullptr, IID_PPV_ARGS(&list)), "commands");
    for (UINT i = 0; i < t.planes; ++i) {  // out of COMMON a texture goes into the state of a copy by itself, and back at the end
      D3D12_TEXTURE_COPY_LOCATION texture = {}, buffer = {};
      texture.pResource = t.there.Get(), texture.Type = D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX, texture.SubresourceIndex = t.at + i * t.apart;
      buffer.pResource = in ? t.up.Get() : t.down.Get(), buffer.Type = D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT, buffer.PlacedFootprint = t.lies[i];
      D3D12_RESOURCE_BARRIER b = {};
      b.Type = D3D12_RESOURCE_BARRIER_TYPE_TRANSITION, b.Transition.pResource = t.there.Get(), b.Transition.Subresource = t.at + i * t.apart;
      b.Transition.StateBefore = D3D12_RESOURCE_STATE_COMMON, b.Transition.StateAfter = in ? D3D12_RESOURCE_STATE_COPY_DEST : D3D12_RESOURCE_STATE_COPY_SOURCE;
      list->ResourceBarrier(1, &b);
      list->CopyTextureRegion(in ? &texture : &buffer, 0, 0, 0, in ? &buffer : &texture, nullptr);
      std::swap(b.Transition.StateBefore, b.Transition.StateAfter);
      list->ResourceBarrier(1, &b);
    }
    check(list->Close(), "commands");
    ID3D12CommandList* const lists[] = {list.Get()};
    queue_->ExecuteCommandLists(1, lists);
    running_.push_back({memory, list});
  }
  void finish() {
    if (queue_->Signal(own_.Get(), ++owns_) == S_OK) own_->SetEventOnCompletion(owns_, nullptr);  // without an event it waits
    running_.clear();
  }
  ComPtr<ID3D12Device> device_;
  ComPtr<ID3D12CommandQueue> queue_;
  ComPtr<ID3D12Fence> fence_, gate_, own_;
  uint64_t gates_ = 0, owns_ = 0;
  std::vector<Texture> textures_;
  std::vector<std::pair<ComPtr<ID3D12CommandAllocator>, ComPtr<ID3D12GraphicsCommandList>>> running_;
};

class Program11 : public Program {
 public:
  explicit Program11(IDXGIAdapter1* adapter) {
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11DeviceContext> context;
    check(D3D11CreateDevice(adapter, D3D_DRIVER_TYPE_UNKNOWN, nullptr, 0, nullptr, 0, D3D11_SDK_VERSION, &device, nullptr, &context), "Direct3D 11");
    check(device.As(&device_), "Direct3D 11.4"), check(context.As(&context_), "Direct3D 11.4");
    check(device_->CreateFence(0, D3D11_FENCE_FLAG_SHARED, IID_PPV_ARGS(&gate_)), "fence");
    // Only Direct3D 12 can signal a fence from the processor
    HANDLE handle = nullptr;
    check(gate_->CreateSharedHandle(nullptr, GENERIC_ALL, nullptr, &handle), "handle of a fence");
    check(D3D12CreateDevice(adapter, D3D_FEATURE_LEVEL_11_0, IID_PPV_ARGS(&helper_)), "Direct3D 12");
    const HRESULT r = helper_->OpenSharedHandle(handle, IID_PPV_ARGS(&hand_));
    CloseHandle(handle), check(r, "fence");
  }
  rife_memory_info texture(const Kind& k, int w, int h, bool written, bool shared) override {
    D3D11_TEXTURE2D_DESC d = {};
    d.Width = static_cast<UINT>(w), d.Height = static_cast<UINT>(h), d.MipLevels = 1, d.ArraySize = shared ? 1 : kSlices;
    d.Format = k.dxgi, d.SampleDesc.Count = 1;
    d.BindFlags = !shared && k.planar() ? D3D11_BIND_DECODER : D3D11_BIND_SHADER_RESOURCE;
    if (shared && written) d.BindFlags |= D3D11_BIND_UNORDERED_ACCESS;
    if (shared) d.MiscFlags = D3D11_RESOURCE_MISC_SHARED | D3D11_RESOURCE_MISC_SHARED_NTHANDLE;
    Texture t = {&k, w, h, shared ? 0u : kSlice, {}, {}, {}};
    check(device_->CreateTexture2D(&d, nullptr, &t.there), "texture");
    d.ArraySize = 1, d.Usage = D3D11_USAGE_STAGING, d.BindFlags = d.MiscFlags = 0, d.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    check(device_->CreateTexture2D(&d, nullptr, &t.down), "texture");
    d.Usage = D3D11_USAGE_DEFAULT, d.BindFlags = D3D11_BIND_SHADER_RESOURCE, d.CPUAccessFlags = 0;
    check(device_->CreateTexture2D(&d, nullptr, &t.up), "texture");
    textures_.push_back(t);
    rife_memory_info i = {};
    i.kind = RIFE_D3D11_TEXTURE, i.handle = reinterpret_cast<intptr_t>(t.there.Get());
    return i;
  }
  bool counts() const override { return false; }
  uint64_t write(int texture, const Bytes& data, bool hold) override {
    Texture& t = textures_.at(static_cast<size_t>(texture));
    if (hold) check(context_->Wait(gate_.Get(), ++gates_), "wait");
    context_->UpdateSubresource(t.up.Get(), 0, nullptr, data.data(), static_cast<UINT>(t.kind->row(t.w)), 0);
    context_->CopySubresourceRegion(t.there.Get(), t.slice, 0, 0, 0, t.up.Get(), 0, nullptr);
    return 0;
  }
  void let() override { check(hand_->Signal(gates_), "signal"); }
  Bytes read(int texture, uint64_t) override {
    Texture& t = textures_.at(static_cast<size_t>(texture));
    context_->CopySubresourceRegion(t.down.Get(), 0, 0, 0, 0, t.there.Get(), t.slice, nullptr);
    D3D11_MAPPED_SUBRESOURCE m = {};
    check(context_->Map(t.down.Get(), 0, D3D11_MAP_READ, 0, &m), "map");
    Bytes data(t.kind->bytes(t.w, t.h));
    const size_t row = t.kind->row(t.w);
    for (size_t y = 0; y < data.size() / row; ++y) std::memcpy(&data[y * row], static_cast<const char*>(m.pData) + y * m.RowPitch, row);
    context_->Unmap(t.down.Get(), 0);
    return data;
  }

 private:
  struct Texture {
    const Kind* kind;
    int w, h;
    UINT slice;
    ComPtr<ID3D11Texture2D> there, down, up;
  };
  ComPtr<ID3D11Device5> device_;
  ComPtr<ID3D11DeviceContext4> context_;
  ComPtr<ID3D11Fence> gate_;
  ComPtr<ID3D12Device> helper_;
  ComPtr<ID3D12Fence> hand_;
  uint64_t gates_ = 0;
  std::vector<Texture> textures_;
};

struct Network {
  Network(const char* model, int gpu, const Kind& k, int w, int h) {
    rife_options o = {};
    o.model = model, o.gpu = gpu;
    rife_video v = k.video;
    v.width = w, v.height = h;
    r = rife_open(&o, &v);
    check(r != nullptr, "rife_open");
    level = rife_find_level(r, "balanced").level;
  }
  ~Network() { rife_close(r); }
  Network(const Network&) = delete;
  Network& operator=(const Network&) = delete;
  rife_shared use(Program& p, const Kind& k, int w, int h, bool written, bool shared) {
    const rife_memory_info i = p.texture(k, w, h, written, shared);
    rife_shared s = {};
    s.memory = rife_import_memory(r, &i), s.slice = shared ? 0 : kSlice;
    check(s.memory != nullptr, "rife_import_memory");
    return s;
  }
  rife* r;
  int level = 0;
};
static rife_frame host_frame(const Picture& p, uint64_t id) {
  rife_frame f = {};
  f.id = id;
  for (int i = 0; i < 3; ++i) f.plane[i] = p.plane[i].empty() ? nullptr : p.plane[i].data(), f.stride[i] = p.stride[i];
  return f;
}
static rife_frame shared_frame(const rife_shared& s, uint64_t id) {
  rife_frame f = {};
  f.id = id, f.shared = &s;
  return f;
}
static rife_output host_output(Picture& p) {
  rife_output o = {};
  for (int i = 0; i < 3; ++i) o.plane[i] = p.plane[i].empty() ? nullptr : p.plane[i].data(), o.stride[i] = p.stride[i];
  return o;
}

// The same picture both ways
static std::string same(const char* model, int gpu, Program& p, const Kind& k, bool sharing) {
  constexpr int kWidth = 640, kHeight = 360;
  Network n(model, gpu, k, kWidth, kHeight);
  const Picture a = picture(k, kWidth, kHeight, 0), b = picture(k, kWidth, kHeight, 6);
  Picture expected = a;
  rife_frame first = host_frame(a, 1), second = host_frame(b, 2);
  rife_output out = host_output(expected);
  check(rife_interpolate(n.r, &first, &second, 0.4f, n.level, &out) == RIFE_OK, "host");

  rife_shared s[3] = {};
  for (int i = 0; i < 3; ++i) s[i] = n.use(p, k, kWidth, kHeight, i == 2, sharing);
  p.write(0, b.texture, false), p.write(1, a.texture, false);  // old pictures
  s[1].wait = p.write(1, b.texture, false), s[0].wait = p.write(0, a.texture, true), s[2].signal = p.counts() ? ++p.value : 0;
  std::thread later([&] { std::this_thread::sleep_for(std::chrono::milliseconds(100)), p.let(); });
  const auto start = std::chrono::steady_clock::now();
  first = shared_frame(s[0], 3), second = shared_frame(s[1], 4), out = {}, out.shared = &s[2];
  const rife_status status = rife_interpolate(n.r, &first, &second, 0.4f, n.level, &out);
  const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
  later.join();
  check(status == RIFE_OK, "shared");
  Bytes made = p.read(2, s[2].signal);
  const double most = difference(k, kWidth, kHeight, expected, made);
  char text[96];
  if (most <= (k.format == RIFE_RGBA16F ? 1 : 0) && ms > 80) return "ok";
  std::snprintf(text, sizeof(text), "WRONG: largest difference %g codes, the call took %.0f ms", most, ms);
  return text;
}

static std::string never(const char* model, int gpu, Program& p) {
  const Kind& k = kKinds[0];
  Network n(model, gpu, k, 640, 360);
  rife_shared s[2] = {};
  for (int i = 0; i < 2; ++i) s[i] = n.use(p, k, 640, 360, true, true);
  s[0].wait = p.value + 1000;
  const rife_frame f = shared_frame(s[0], 1);
  rife_output out = {};
  out.shared = &s[1];
  const auto start = std::chrono::steady_clock::now();
  const rife_status status = rife_pass(n.r, &f, &out);
  const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
  return status != RIFE_OK && ms > 1500 && ms < 5000 ? "ok" : "WRONG: " + std::to_string(ms) + " ms, " + (status ? rife_error() : "no error");
}

// Wall-clock ms of a call: 5 s to warm up, then 5 s and at least 240 frames
static void speed(const char* model, int gpu, Program& p, const char* api, const Kind& k, int w, int h) {
  Network n(model, gpu, k, w, h);
  constexpr int kPictures = 4;
  std::vector<Picture> pictures;
  for (int i = 0; i < kPictures; ++i) pictures.push_back(picture(k, w, h, 6 * i));
  rife_shared uses[2][kPictures + 1] = {};  // slices, shared
  for (int i = 0, texture = 0; i <= kPictures; ++i)
    for (const bool sharing : {false, true}) {
      rife_shared& s = uses[sharing][i];
      s = n.use(p, k, w, h, i == kPictures, sharing);
      if (i < kPictures) s.wait = p.write(texture, pictures[static_cast<size_t>(i)].texture, false);
      ++texture;
    }
  Picture made = pictures[0];
  uint64_t id = 0;
  for (const char* const way : {"host", "shared", "slice"}) {
    const bool on_gpu = *way == 's';
    rife_shared* const s = uses[way[1] == 'h'];
    const auto frame = [&](int i) { return on_gpu ? shared_frame(s[i], ++id) : host_frame(pictures[static_cast<size_t>(i)], ++id); };
    rife_output out = {};
    if (on_gpu)
      out.shared = &s[kPictures];
    else
      out = host_output(made);
    std::vector<double> ms;
    double gpu_ms = 0;
    for (const bool counts : {false, true}) {
      rife_frame a = frame(0);
      const auto begin = std::chrono::steady_clock::now();
      for (int i = 1; std::chrono::steady_clock::now() - begin < std::chrono::seconds(5) || (counts && ms.size() < 240); ++i) {
        const rife_frame b = frame(i % kPictures);
        if (on_gpu && p.counts()) s[kPictures].signal = ++p.value;
        const auto start = std::chrono::steady_clock::now();
        check(rife_interpolate(n.r, &a, &b, 0.5f, n.level, &out) == RIFE_OK, "speed");
        if (counts) ms.push_back(std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count()), gpu_ms += out.milliseconds;
        a = b;
      }
    }
    std::sort(ms.begin(), ms.end());
    double all = 0;
    for (const double v : ms) all += v;
    const auto at = [&](double q) { return ms[static_cast<size_t>(q * static_cast<double>(ms.size() - 1))]; };
    std::printf("%s %-7s %4dx%-4d %-6s mean %6.2f  P90 %6.2f  P95 %6.2f  P99 %6.2f  max %6.2f  GPU %6.2f ms, %zu frames, %s\n", api, k.name, w, h, way,
                all / static_cast<double>(ms.size()), at(0.9), at(0.95), at(0.99), ms.back(), gpu_ms / static_cast<double>(ms.size()), ms.size(),
                rife_level_name(n.r, n.level));
    std::fflush(stdout);
  }
}

int main(int argc, char** argv) {
  if (argc < 2) return std::printf("direct3d MODEL.gguf [1080|2160 FORMAT... | planes]\n"), 2;
  const int height = argc > 2 ? std::atoi(argv[2]) : 0;
  // As with a driver that lays out textures with two planes in its own way, NVIDIA's: they are copied plane by plane. In a build with RIFE_FAULTS
  if (argc > 2 && argv[2] == std::string("planes")) _putenv("RIFE_LACKS=planes");
  int wrong = 0;
  const auto say = [&](const std::string& what, const std::function<std::string()>& test) {
    std::string result;
    try {
      result = test();
    } catch (const std::exception& e) {
      result = std::string("FAILED: ") + e.what();
    }
    wrong += result != "ok";
    std::printf("%-36s %s\n", what.c_str(), result.c_str());
    std::fflush(stdout);
  };
  try {
    ComPtr<IDXGIFactory1> factory;
    ComPtr<IDXGIAdapter1> adapter, main;
    check(CreateDXGIFactory1(IID_PPV_ARGS(&factory)), "DXGI");
    // Windows may have a second adapter for the same GPU, for the screens of programs for remote desktops. Vulkan knows one of them, rife_gpu_of_adapter
    // both
    DXGI_ADAPTER_DESC1 d = {};
    std::vector<ComPtr<IDXGIAdapter1>> others;
    int gpu = -1;
    for (UINT i = 0; factory->EnumAdapters1(i, adapter.ReleaseAndGetAddressOf()) == S_OK; ++i) {
      check(adapter->GetDesc1(&d), "adapter");
      const int known = rife_gpu_of_adapter(&d.AdapterLuid);
      std::printf("adapter %u: %ls, %04x:%04x, LUID %08lx, flags %x, %zu MB = GPU %d\n", i, d.Description, d.VendorId, d.DeviceId, d.AdapterLuid.LowPart,
                  d.Flags, static_cast<size_t>(d.DedicatedVideoMemory >> 20), known);
      if (gpu >= 0 && known == gpu) others.push_back(adapter);
      if (gpu < 0 && known >= 0) gpu = known, main = adapter;
    }
    check(gpu >= 0, "no adapter that Vulkan has");
    std::printf("GPU %d, %s, driver %s, rife %s\n", gpu, rife_gpu_name(gpu), rife_gpu_driver(gpu), rife_version());
    if (height) {
      for (int i = 3; i < argc; ++i)
        for (const Kind& k : kKinds)
          if (k.name == std::string(argv[i])) {
            Program11 program(main.Get());
            speed(argv[1], gpu, program, "D3D11", k, height * 16 / 9, height);
          }
      return 0;
    }
    for (const bool twelve : {true, false}) {
      const std::string api = twelve ? "D3D12" : "D3D11";
      const auto program = [&]() -> std::unique_ptr<Program> {
        if (twelve) return std::make_unique<Program12>(main.Get());
        return std::make_unique<Program11>(main.Get());
      };
      for (const bool sharing : {true, false})
        for (const Kind& k : kKinds) say(api + " " + k.name + (sharing ? " shared" : " slice"), [&] { return same(argv[1], gpu, *program(), k, sharing); });
      if (twelve) say(api + " fence that never comes", [&] { return never(argv[1], gpu, *program()); });
    }
    for (const auto& other : others)
      for (const bool sharing : {true, false})
        for (const int k : {0, 4})
          say(std::string("D3D11 ") + kKinds[k].name + (sharing ? " shared" : " slice") + ", other adapter", [&] {
            Program11 program(other.Get());
            return same(argv[1], gpu, program, kKinds[k], sharing);
          });
  } catch (const std::exception& e) {
    std::printf("FAILED: %s\n", e.what());
    ++wrong;
  }
  std::printf(wrong ? "%d wrong\n" : "all right\n", wrong);
  return wrong ? 1 : 0;
}
