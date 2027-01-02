// Vulkan compute on one GPU. The loader of the system is opened at run time. Everything that is made here belongs to the object and is released with it, so
// the handles below can be copied freely. Errors are exceptions (Failure).
#pragma once
#include <array>
#include <atomic>
#include <cstdio>
#include <filesystem>
#include <functional>
#include <future>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <shared_mutex>
#include <string>
#include <tuple>
#include <vector>

#include "../engine.h"
#include "compiler.h"
#include "device.h"
#include "kernels.h"

// clang-format off
#define VK_FUNCTIONS(X) \
  X(DestroyDevice) X(DeviceWaitIdle) X(GetDeviceQueue) X(CreateBuffer) X(DestroyBuffer) X(GetBufferMemoryRequirements) X(GetBufferMemoryRequirements2) \
  X(BindBufferMemory) X(AllocateMemory) X(FreeMemory) X(MapMemory) X(CreateImage) X(DestroyImage) X(GetImageMemoryRequirements) \
  X(GetImageMemoryRequirements2) X(GetImageSubresourceLayout) X(BindImageMemory) X(CreateImageView) X(DestroyImageView) X(CreateSampler) \
  X(DestroySampler) X(CreateDescriptorSetLayout) X(DestroyDescriptorSetLayout) X(CreateDescriptorPool) X(DestroyDescriptorPool) \
  X(AllocateDescriptorSets) X(UpdateDescriptorSets) X(CreatePipelineLayout) X(DestroyPipelineLayout) X(CreateShaderModule) X(DestroyShaderModule) \
  X(CreateComputePipelines) X(DestroyPipeline) X(CreatePipelineCache) X(DestroyPipelineCache) X(GetPipelineCacheData) X(MergePipelineCaches) X(CreateCommandPool) \
  X(DestroyCommandPool) X(AllocateCommandBuffers) X(BeginCommandBuffer) X(EndCommandBuffer) X(CmdPipelineBarrier) \
  X(CmdBindPipeline) X(CmdBindDescriptorSets) X(CmdPushConstants) X(CmdDispatch) X(CmdCopyBuffer) X(CmdCopyBufferToImage) X(CmdCopyImageToBuffer) \
  X(CmdFillBuffer) X(CmdClearColorImage) X(CreateQueryPool) X(DestroyQueryPool) X(GetQueryPoolResults) X(CmdResetQueryPool) X(CmdWriteTimestamp) \
  X(QueueSubmit) X(CmdWaitEvents) X(CreateFence) X(DestroyFence) X(WaitForFences) X(ResetFences) X(CreateSemaphore) X(DestroySemaphore)
// clang-format on

struct Buf {
  VkBuffer b = VK_NULL_HANDLE;
  size_t size = 0;
  char* host = nullptr;
  size_t at = 0;         // first byte in shared memory (Vulkan::share)
  uint64_t address = 0;  // for pointers in kernels; none in on-chip and in shared memory
};
struct Img {
  VkImage i = VK_NULL_HANDLE;
  VkImageView v = VK_NULL_HANDLE;
  int w = 0, h = 0, texel = 0;
  size_t at = 0, pitch = 0;  // of Vulkan::images: first byte in the buffer and bytes from row to row
};
struct Bind {  // one binding of a kernel, in the order of the binding numbers
  VkDescriptorType type;
  VkDescriptorBufferInfo buffer = {};
  VkDescriptorImageInfo image = {};
  bool is_fixed = false;
  Bind(const Buf& b) : type(VK_DESCRIPTOR_TYPE_STORAGE_BUFFER), buffer{b.b, 0, b.size} {}
  Bind(const Img& i, VkSampler s) : type(VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER), image{s, i.v, VK_IMAGE_LAYOUT_GENERAL} {}
  static Bind fixed(const Img& i, VkSampler s) {  // a sampler that belongs to the kernel, as those that convert between layouts must
    Bind f(i, s);
    f.is_fixed = true;
    return f;
  }
  Bind(const Img& i) : type(VK_DESCRIPTOR_TYPE_STORAGE_IMAGE), image{VK_NULL_HANDLE, i.v, VK_IMAGE_LAYOUT_GENERAL} {}
  static Bind part(const Buf& b, uint64_t from, uint64_t bytes) {
    Bind p(b);
    p.buffer.offset = from, p.buffer.range = bytes;
    return p;
  }
  static Bind uniform(const Buf& b) {
    Bind u(b);
    u.type = VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER;
    return u;
  }
};
struct Kernel {  // a line of kernels.txt with the values of its specialization constants 0, 1, ...
  std::string name;
  std::vector<int> constants;
  int lanes;  // of a wave; 0: as the device description says for kernels that work per pixel
  Kernel(std::string n, std::vector<int> c = {}, int l = 0) : name(std::move(n)), constants(std::move(c)), lanes(l) {}
  Kernel(const char* n) : Kernel(std::string(n)) {}
  std::string key() const {
    std::string k = name;
    for (const int c : constants) k += " " + std::to_string(c);
    return lanes ? k + " w" + std::to_string(lanes) : k;
  }
};
struct Pipe {  // a kernel for the driver. Its layouts are there at once, `p` when it is compiled
  VkPipeline p;
  VkPipelineLayout layout;
  VkDescriptorSetLayout set;
  Compiler::Ticket compiled;
};
struct Launch {
  Kernel kernel{""};
  std::string role;            // what it computes, for measurements
  const Pipe* pipe = nullptr;  // none: only the two points below
  VkDescriptorSet set = VK_NULL_HANDLE;
  std::vector<char> args;
  uint32_t groups[3] = {};
  std::string layer;  // of a convolution: its kind and channels, and the places of its map (Cuts)
  int places = 0;
  bool same_submit = false;                                    // reads tile memory written earlier in this command buffer
  bool parallel = false;                                       // independent of the next launch, timed together even when the driver needs a barrier
  std::shared_ptr<float> took = std::make_shared<float>(0.f);  // ms, when any copy of this launch was timed last
  int time_at = -1;                                            // byte in `args` of the time of the output frame, if the kernel uses it
#ifdef RIFE_HEXAGON
  // Where another unit of the chip works between the launches of a program (hexagon/)
  VkEvent event = VK_NULL_HANDLE;
  uint32_t after = 0;  // timeline wait for this many DSP results
  Buf word;            // behind the launch this value goes into the word at the start of the buffer, for that unit to see
  uint32_t value = 0;
  std::function<void()> dsp;  // between completed GPU submissions
  VkBuffer from = VK_NULL_HANDLE, to = VK_NULL_HANDLE;
  size_t bytes = 0;
#endif
};
using Program = std::vector<Launch>;

inline size_t aligned(size_t n, size_t to) { return (n + to - 1) / to * to; }

inline std::string uuid_text(const uint8_t* u) {
  std::string s;
  char two[3];
  for (int i = 0; i < 16; ++i) {
    std::snprintf(two, sizeof(two), "%02x", u[i]);
    s += (i == 4 || i == 6 || i == 8 || i == 10 ? "-" : "") + std::string(two);
  }
  return s;
}

#ifdef __ANDROID__
// What a Vulkan device is to the kernel driver of an Adreno, and the open file that it belongs to
struct DriverContext {
  int file;
  uint32_t id;
  bool operator<(const DriverContext& o) const { return std::tie(file, id) < std::tie(o.file, o.id); }
};
#endif

class Vulkan {
 public:
  static std::vector<Engine::Gpu> gpus();  // the best one first

  // instruments: for measurements (bench/), also what the driver offers to watch the work with. kernels: one of Engine::Gpu::kernels, else the fastest
  Vulkan(int gpu, const std::string& cache, bool instruments = false, const std::string& kernels = {});
  ~Vulkan();
  Vulkan(const Vulkan&) = delete;
  Vulkan& operator=(const Vulkan&) = delete;

  // ---------------------------------------------------------------------------------------------------------- memory
  // host: in the memory of the host, mapped; else zeroed, unless `clear` is false: for what a copy or a kernel fills before anybody reads it
  Buf buffer(size_t size, bool host = false, bool clear = true);
  // Images are in the layout of the kernels and zeroed, unless on chip. linear: rows of texels. The driver's own tiling is read from memory in blocks of 256
  // bytes and more, which costs a kernel that picks a few texels out of every block most of its bandwidth
  Img image(int w, int h, VkFormat format, int texel, bool linear = false, size_t* chip = nullptr);
  struct Texel {
    VkFormat format;
    int bytes;
  };
  // Images in rows of texels in one piece of memory that `whole` covers as a buffer: kernels sample them and write single values
  std::vector<Img> images(int w, int h, const std::vector<Texel>& texels, Buf* whole);
  // A single allocation shared with the DSP. Only dma-buf can also back linear images.
#ifdef RIFE_HEXAGON
  void require_import() const;
  bool dsp_timeline() const { return dsp_timeline_ != VK_NULL_HANDLE; }
  void make_dsp_timeline();
  void send_dsp(const std::vector<VkCommandBuffer>& pieces, const std::vector<uint32_t>& waits, VkFence done);
  void advance_dsp() {
    if (dsp_value_ < dsp_end_) signal_dsp(dsp_value_ + 1);
  }
  void drain_dsp();
  std::string share(int dma_buf, size_t size);
  void stage(size_t size) {
    shared_ = {};
    shared_.size = size;
  }
  bool staged() const { return !shared_.m; }
  void discard_import();  // FastRPC refused it or the transfer probe failed
#endif
  bool sharing = false;
  Buf shared_buffer(size_t size);
  Buf shared_view(size_t at, size_t size);  // a buffer over a part of it
  // In the on-chip memory from `at` on, which moves behind it. The content lives inside one command buffer
  Buf tile_buffer(size_t size, size_t& at);
  size_t tile_heap() const;  // bytes, 0 without
  // Coordinates in texels, clamped to the edge; CUBIC takes normalized ones; NEAREST_BORDER is zero outside
  enum SamplerKind { NEAREST, LINEAR, CUBIC, NEAREST_BORDER };
  VkSampler sampler(SamplerKind kind);
  void require_buffer(VkBufferUsageFlags usage, VkExternalMemoryHandleTypeFlagBits kind, VkExternalMemoryFeatureFlagBits direction) const;
  bool supports(const VkImageCreateInfo& image, VkExternalMemoryHandleTypeFlagBits from = {}) const;
  bool writes(VkFormat format) const;                     // texture_out writes without a format
  bool filters(VkFormat format, SamplerKind kind) const;  // whether images of this format can be sampled with LINEAR or CUBIC

  void copy(VkCommandBuffer c, const Buf& from, const Buf& to, size_t bytes) const;        // from the first one on
  void copy(VkCommandBuffer c, const Buf& from, size_t at, const Img& to) const;           // a whole image, its rows without gaps
  void copy(VkCommandBuffer c, const Img& from, const Buf& to, size_t at, int row) const;  // row: texels from row to row
  // Memory of the caller on this GPU. There is some with CUDA only
  bool on_gpu(const void* memory, ptrdiff_t stride) const;
  void copy_in(VkCommandBuffer c, const void* from, ptrdiff_t stride, const Img& to) const;
  void copy_in(VkCommandBuffer c, const void* from, ptrdiff_t stride, const Buf& to, size_t pitch, size_t row, int rows) const;
  void copy_out(VkCommandBuffer c, const Buf& from, size_t at, size_t pitch, void* to, ptrdiff_t stride, size_t row, int rows) const;
  void upload(const Buf& b, const void* data, size_t bytes);  // done before the next work
  void download(const Buf& b, void* data, size_t bytes);

  // --------------------------------------------------------------------------------------------------------- kernels
  Launch launch(const Kernel& kernel, const std::string& role, const std::vector<Bind>& binds, const std::vector<char>& args, uint32_t gx, uint32_t gy = 1,
                uint32_t gz = 1);
  void bind(const Launch& l, const std::vector<Bind>& binds) const;  // others for a launch that the GPU is not working on
  template <class A>
  Launch launch(const Kernel& kernel, const std::string& role, const std::vector<Bind>& binds, const A& args, uint32_t gx, uint32_t gy = 1, uint32_t gz = 1) {
    const char* bytes = reinterpret_cast<const char*>(&args);
    return launch(kernel, role, binds, std::vector<char>(bytes, bytes + sizeof(A)), gx, gy, gz);
  }
  // The kernels of a launch are compiled beside its thread. behind: those of launches made while it is set can wait for the ones that a frame needs now.
  // Recording a launch waits for its kernel, and throws if the driver refuses it
  bool behind = false;
  void hurry(const Pipe& p) const;
  static bool compiled(const Pipe& p) { return p.compiled->done; }
  int stop() const;  // nothing more is compiled. How many kernels the driver still works on; the destructor waits for them
  bool tiled_coefficients(bool together);
  void keep_no_kernels() { cache_file_.clear(); }  // right after the constructor: those that are compiled from now on are not saved
  [[noreturn]] void refuse(const std::string& why) const;

  // --------------------------------------------------------------------------------------------------------- running
  void barrier(VkCommandBuffer c) const;  // everything before is visible to everything after, copies and the host included
  void record(VkCommandBuffer c, const Launch& l) const;
  VkCommandBuffer commands();                             // a new one, ready for `begin`
  void begin(VkCommandBuffer c, bool once = true) const;  // once: it will be recorded anew before it is submitted again
  VkFence fence();                                        // a new one, not signalled
  VkQueryPool timestamps(uint32_t n);
  void forget(VkCommandBuffer c, VkQueryPool pool, uint32_t n) const;  // before they are written again
  void stamp(VkCommandBuffer c, VkQueryPool pool, uint32_t i) const;   // when everything before is done
  std::vector<uint64_t> ticks(VkQueryPool pool, uint32_t n) const;     // the first n, when the GPU has written them
  void end(VkCommandBuffer c) const;
  void submit(VkCommandBuffer c, VkFence done);  // one thread at a time
  // The same in two parts: what new things need, by the thread that makes them; and the work, by any thread
  void send_setup();
  void enqueue(VkCommandBuffer c, VkFence done);
  VkResult idle() const;
  void wait(VkFence done) const;  // and resets it
  // With Device::copies_beside two more queues, which copy while the first one computes, one for each direction. Work for one of the three: starts when all of
  // `after` are signalled, signals `then`; c may be none; a semaphore is waited for once each time it is signalled
  enum Lane { kCompute, kIn, kOut };
  void send(Lane lane, VkCommandBuffer c, const std::vector<VkSemaphore>& after, VkSemaphore then, VkFence done);
  VkSemaphore semaphore();
  VkCommandBuffer copying(const Buf& from, const Buf& to, size_t bytes);  // for the lanes kIn and kOut, to be sent again and again
#ifdef __ANDROID__
  // An Adreno's driver asks for the highest clock whenever a program computes. After this it does not, and the GPU works at about this clock unless it has too
  // much to do
  void ask_for_clock(int megahertz);
#endif
  void run(const std::function<void(VkCommandBuffer)>& f, const std::function<void()>& meanwhile = {});
  void run(const Program& p, const std::function<void()>& meanwhile = {}) {
    auto first = p.begin();
    const auto submit_until = [&](auto end) {
      if (first == end) return;
      run(
          [&](VkCommandBuffer c) {
            for (auto it = first; it != end; ++it) {
#ifdef RIFE_HEXAGON
              if (it->after) {
                barrier(c);
                this->end(c);
                dsp_waits_.push_back(it->after);
                if (dsp_pieces_.size() == dsp_waits_.size()) dsp_pieces_.push_back(commands());
                c = dsp_pieces_[dsp_waits_.size()];
                begin(c);
                barrier(c);
              }
#endif
              record(c, *it);
            }
          },
          meanwhile);
    };
#ifdef RIFE_HEXAGON
    for (auto it = first; it != p.end(); ++it) {
      if (!it->dsp) continue;
      submit_until(it);
      it->dsp();
      first = it + 1;
    }
#endif
    submit_until(p.end());
  }

  static void check(VkResult r, const std::string& what);

  bool system_buffers() const { return system_buffers_; }  // whether it can use those of Android (android.h)
  uint32_t family() const { return family_; }              // of the queue
  int memory_type(uint32_t bits, VkMemoryPropertyFlags want, VkMemoryPropertyFlags like = 0, VkMemoryPropertyFlags avoid = 0) const;

  Device d;
  // Kernels beside the engine's own, by name. Threads may be compiling
  void add(const std::map<std::string, Spirv>& more) {
    const std::lock_guard<std::mutex> held(kernels_lock_);
    kernels_.insert(more.begin(), more.end());
  }
  const std::map<std::string, Pipe>& pipelines() const;  // by Kernel::key, all compiled

  struct Instruments {
    bool wanted = false;
    bool cycles = false;                                           // kernels can read the clock of the cores
    bool statistics = false;                                       // the driver's compiler can be asked for its numbers
    bool code = false;                                             // set it to keep the machine code of the kernels that are compiled from then on
    bool unoptimized = false;                                      // set it to have the driver compile them without optimizing
    int lanes = 0;                                                 // set it for waves of this size in kernels that leave it to the driver; needs `sized`
    bool sized = false;                                            // the driver lets a kernel choose
    std::function<void(const std::string& key, double ms)> watch;  // called when a thread begins to compile a kernel, with -1, and when it has it
    // Other kernels, constants, waves and groups than the engine gives a launch
    std::function<void(Kernel&, std::array<uint32_t, 3>& groups, const std::vector<Bind>&, const std::vector<char>& args)> change;
    VkQueue queue = VK_NULL_HANDLE;  // runs beside the other one
    uint32_t family = 0;
  } instruments;
  PFN_vkVoidFunction function(const char* name) const;  // of the device; nullptr without

  VkDevice dev = VK_NULL_HANDLE;
#define X(f) PFN_vk##f f = nullptr;
  VK_FUNCTIONS(X)
#undef X
  PFN_vkGetBufferDeviceAddress GetBufferDeviceAddress = nullptr;  // with Device::addresses

 private:
  void create_device();
  void destroy();
  void add_descriptor_pool();
  void dispatch(VkCommandBuffer c, const Launch& l) const;
  void lay_out(Pipe& p, const Kernel& kernel, const std::vector<Bind>& binds, size_t args);
  const Spirv& code_of(const std::string& kernel) const;
  std::map<std::string, Spirv> kernels_ = embedded_kernels();
  mutable std::mutex kernels_lock_;
  void compile(Pipe& p, const Kernel& kernel, VkPipelineCreateFlags watched) const;
  void open_cache(const std::string& folder, const uint8_t* uuid);
  void save_cache();
  VkPipelineCache make_cache(const std::vector<char>& data) const;
  VkPipelineCache read_cache(const std::filesystem::path& file);
  struct Place {
    VkDeviceMemory memory;
    size_t at;
  };
  VkDeviceMemory allocate(size_t size, uint32_t type);
  Place on_gpu(const VkMemoryRequirements& r);  // a part of a larger piece: hundreds of small ones would take longer than everything else
  // What new things need once: recorded now, submitted together before the next work
  VkCommandBuffer setup();
  mutable std::mutex queue_mutex_;
  mutable std::atomic<bool> failed_{false};
  mutable std::atomic<bool> hung_{false};  // a wait ran out: the GPU may be at work for ever, and nothing waits for it again
  VkResult wait_for_device() const;        // vkDeviceWaitIdle, which has no time limit
  void failed(VkResult result, const char* what) const;
#ifdef __ANDROID__
  std::set<DriverContext> contexts_;  // of `dev`
#endif
  VkBuffer make_buffer(size_t size, VkBufferUsageFlags usage, bool shared = false);
  VkImage make_image(int w, int h, VkFormat format, bool linear, VkImageUsageFlags usage, bool shared = false);
  Buf shared_space(size_t size, size_t alignment, uint32_t types, const size_t* offset = nullptr);
  VkImageView view(VkImage i, VkFormat format);
  void ready(VkImage i, bool clear);
  VkDeviceMemory tile_block();
  size_t place(const VkTileMemoryRequirementsQCOM& t, size_t& at) const;

  VkInstance instance_ = VK_NULL_HANDLE;
  VkPhysicalDevice phys_ = VK_NULL_HANDLE;
  VkQueue queue_ = VK_NULL_HANDLE, beside_[2] = {};
  uint32_t family_ = 0, copies_ = 0;  // of the first queue, of the other two
  bool system_buffers_ = false;
  bool flags2_ = false, write_without_format_ = false;
  VkPhysicalDeviceMemoryProperties mem_{};
  int tile_type_ = -1;
#ifdef __APPLE__
  void try_images();
#endif
  VkDeviceMemory tile_memory_ = VK_NULL_HANDLE;
  struct {
    VkDeviceMemory m = VK_NULL_HANDLE;
    size_t size = 0, used = 0;
    uint32_t type = 0;
  } shared_;
#ifdef RIFE_HEXAGON
  bool memory_fd_ = false, dma_buf_ = false;
  std::vector<uint32_t> dsp_waits_;
  PFN_vkSignalSemaphore SignalSemaphore = nullptr;
  VkSemaphore dsp_timeline_ = VK_NULL_HANDLE;
  uint64_t dsp_value_ = 0, dsp_end_ = 0;
  std::vector<VkCommandBuffer> dsp_pieces_;
  void signal_dsp(uint64_t value);
#endif
  PFN_vkCmdBindTileMemoryQCOM CmdBindTileMemoryQCOM = nullptr;

  std::map<std::string, Pipe> pipes_;
  VkPipelineCache cache_ = VK_NULL_HANDLE;
  mutable std::shared_mutex pipelines_;  // concurrent creation, exclusive snapshot
  std::string cache_file_;
  std::mutex cache_mutex_;  // of the following, for save_cache
  std::string layout_key_;
  size_t cached_ = 0;  // bytes
  std::filesystem::file_time_type cache_seen_;
  std::future<const std::vector<uint32_t>&> unpacking_;  // the kernels, on a thread of its own while the driver starts
  std::shared_ptr<Compiler> compiler_;
  VkPhysicalDeviceLimits limits_{};
  uint32_t timestamp_bits_ = 0;
  std::array<char, 2> layout_ = {'-', '-'};  // separate planes, then all three together
  bool layout_changed_ = false;
  std::map<uint32_t, std::pair<Place, size_t>> pieces_;  // per type of memory: free from here, bytes left
  Buf stage_;                                            // for upload and download
  size_t staged_ = 0;                                    // bytes of it that `setup_` reads
  VkCommandBuffer setup_ = VK_NULL_HANDLE;
  VkFence setup_done_ = VK_NULL_HANDLE;
  enum { kIdle, kRecording, kSent } setup_state_ = kIdle;
  VkCommandBuffer own_ = VK_NULL_HANDLE;  // for run
  VkFence own_done_ = VK_NULL_HANDLE;
  // To be released
  VkCommandPool pool_ = VK_NULL_HANDLE, copies_pool_ = VK_NULL_HANDLE;
  std::vector<VkSemaphore> semaphores_;
  std::vector<VkDescriptorPool> sets_;  // the last one has room
  std::map<int, VkSampler> samplers_;
  std::vector<VkBuffer> buffers_;
  std::vector<VkImage> images_;
  std::vector<VkImageView> views_;
  std::vector<VkDeviceMemory> memory_;
  std::vector<VkFence> fences_;
  std::vector<VkQueryPool> queries_;

  struct Cuda;  // what the body for CUDA has instead of the above (../cuda/cuda.cpp)
  std::shared_ptr<Cuda> cuda_;
  struct Metal;  // the same for Metal (../metal/metal.mm)
  std::shared_ptr<Metal> metal_;
};
