// The Vulkan engine on Metal. ../vulkan/network.cpp and engine.cpp decide which buffers, images and launches there are; here the class Vulkan that they talk to
// has another body, for the GPUs of Apple. Its handles stand for the objects below. Processor and GPU share the memory, so nothing is copied to give weights to
// the GPU or to read a map.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <TargetConditionals.h>
#if TARGET_OS_OSX
#import <IOKit/IOKitLib.h>
#endif

#undef INTEL  // a macro in the headers of Security

#include <algorithm>
#include <cstring>

#include "../../core/failure.h"
#include "../vulkan/vulkan.h"
#include "../vulkan/weights.h"
#include "groups.h"
#include "kernels.h"

namespace kernel_arguments {  // without network.h, whose Size is another one in Apple's headers
#include "../shaders/args.h"
}

namespace {

std::string text_of(NSString* s) { return s ? s.UTF8String : ""; }
[[noreturn]] void fail(const std::string& what, NSError* error) {
  throw Failure(RIFE_FAILED, "Metal, " + what + (error ? ": " + text_of(error.localizedDescription) : ""));
}

struct Memory {  // what a VkBuffer stands for
  id<MTLBuffer> buffer;
};
struct Picture {  // what an Img stands for
  id<MTLTexture> texture;
  int w, h, texel;
};
struct Binding {
  id<MTLBuffer> buffer;
  size_t offset;
  id<MTLTexture> texture;
  id<MTLSamplerState> sampler;
  int place;
};
struct Prepared {  // what the descriptor set of a launch stands for
  std::vector<Binding> bindings;
};
struct Compiled {
  id<MTLComputePipelineState> pipeline;
  MetalGroup group;
};
struct Fence {
  std::vector<id<MTLCommandBuffer>> work;  // since the last wait
};
struct Stamps {
  struct Stamp {
    id<MTLCommandBuffer> work;
    bool end;  // when it ended, else when it began
  };
  std::vector<Stamp> stamps;
};
struct Step {  // one of these
  Compiled compiled{};
  const Prepared* prepared = nullptr;
  std::vector<char> args = {};
  MTLSize groups = {};
  bool parallel = false;
  std::function<void(id<MTLBlitCommandEncoder>)> copy = {};
  Stamps::Stamp* stamp = nullptr;
};
// What a command buffer stands for: it may be submitted again and again, one of Metal only once
struct Work {
  std::vector<Step> steps;
};

template <class To, class From>
To handle(From* p) {
  return reinterpret_cast<To>(p);
}

// Encodes the steps. Launches that depend on each other have a barrier between them; between passes and submissions Metal itself sees what depends on what
class Encoding {
 public:
  Encoding(id<MTLCommandQueue> queue, Fence& fence) : queue_(queue), fence_(fence) {}

  void add(const Step& s) {
    if (s.stamp) {
      if (work_)
        *s.stamp = {work_, true}, send();
      else
        open(), *s.stamp = {work_, false};
      return;
    }
    open();
    if (s.copy) {
      close_launches();
      if (!copies_) copies_ = [work_ blitCommandEncoder];
      s.copy(copies_);
      return;
    }
    if (copies_) [copies_ endEncoding], copies_ = nil;
    if (!launches_) launches_ = [work_ computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];
    [launches_ setComputePipelineState:s.compiled.pipeline];
    if (!s.args.empty()) [launches_ setBytes:s.args.data() length:s.args.size() atIndex:0];
    for (const Binding& b : s.prepared->bindings) {
      if (b.buffer) [launches_ setBuffer:b.buffer offset:b.offset atIndex:b.place];
      if (b.texture) [launches_ setTexture:b.texture atIndex:b.place];
      if (b.sampler) [launches_ setSamplerState:b.sampler atIndex:b.place];
    }
    const MetalGroup& g = s.compiled.group;
    if (g.shared()) [launches_ setThreadgroupMemoryLength:g.shared() atIndex:0];
    [launches_ dispatchThreadgroups:s.groups threadsPerThreadgroup:MTLSizeMake(g.x, g.y, g.z)];
    if (!s.parallel) [launches_ memoryBarrierWithScope:MTLBarrierScopeBuffers | MTLBarrierScopeTextures];
  }
  void send() {
    if (!work_) return;
    close_launches();
    if (copies_) [copies_ endEncoding], copies_ = nil;
    [work_ commit];
    fence_.work.push_back(work_), work_ = nil;
  }

 private:
  void open() {
    if (!work_) work_ = [queue_ commandBufferWithUnretainedReferences];
  }
  void close_launches() {
    if (launches_) [launches_ endEncoding], launches_ = nil;
  }
  id<MTLCommandQueue> queue_;
  Fence& fence_;
  id<MTLCommandBuffer> work_ = nil;
  id<MTLComputeCommandEncoder> launches_ = nil;
  id<MTLBlitCommandEncoder> copies_ = nil;
};

MTLPixelFormat format_of(VkFormat f) {
  switch (f) {
    case VK_FORMAT_R8_UNORM:
      return MTLPixelFormatR8Unorm;
    case VK_FORMAT_R16_UNORM:
      return MTLPixelFormatR16Unorm;
    case VK_FORMAT_R16_SFLOAT:
      return MTLPixelFormatR16Float;
    case VK_FORMAT_R16G16_SFLOAT:
      return MTLPixelFormatRG16Float;
    case VK_FORMAT_R16G16B16A16_SFLOAT:
      return MTLPixelFormatRGBA16Float;
    default:
      throw Failure(RIFE_FAILED, "an image in a format that the engine does not use with Metal");
  }
}

std::string& source_text() {
  static std::string text;
  return text;
}

NSArray<id<MTLDevice>>* devices() {
#if TARGET_OS_OSX
  static NSArray<id<MTLDevice>>* const all = MTLCopyAllDevices();
#else
  static NSArray<id<MTLDevice>>* const all = [] {
    const id<MTLDevice> one = MTLCreateSystemDefaultDevice();
    return one ? @[ one ] : @[];
  }();
#endif
  return all;
}

std::string system_version() {  // the driver is a part of the system
  return text_of(NSProcessInfo.processInfo.operatingSystemVersionString);
}

// There is no UUID, only a number that changes with a restart: one from the name, which on one computer only one GPU has
std::string id_of(id<MTLDevice> device) {
  uint64_t h[2] = {0xcbf29ce484222325, 0x84222325cbf29ce4};
  for (uint64_t& part : h)
    for (const char c : text_of(device.name)) part = (part ^ static_cast<uint8_t>(c)) * 0x100000001b3;
  uint8_t bytes[16];
  std::memcpy(bytes, h, sizeof(bytes));
  return uuid_text(bytes);
}

int cores_of(id<MTLDevice> device) {
#if TARGET_OS_OSX
  const io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(device.registryID));
  if (!service) return 0;
  const CFTypeRef found = IORegistryEntrySearchCFProperty(service, kIOServicePlane, CFSTR("gpu-core-count"), kCFAllocatorDefault, kIORegistryIterateRecursively);
  IOObjectRelease(service);
  const NSNumber* const n = CFBridgingRelease(found);
  return [n isKindOfClass:NSNumber.class] ? n.intValue : 0;
#else
  (void)device;
  return 0;
#endif
}

id<MTLLibrary> library_on(id<MTLDevice> device) {
  NSError* error = nil;
  const dispatch_data_t code = dispatch_data_create(metal_library, metal_library_bytes, nullptr, ^{
                                                                                         });
  const id<MTLLibrary> library = [device newLibraryWithData:code error:&error];
  if (!library) fail("loading the kernels", error);
  return library;
}

id<MTLLibrary> source_on(id<MTLDevice> device) {  // of metal_source; nil without
  if (source_text().empty()) return nil;
  MTLCompileOptions* const options = [MTLCompileOptions new];
  options.languageVersion = MTLLanguageVersion3_0;  // as build.py
  NSError* error = nil;
  const id<MTLLibrary> library = [device newLibraryWithSource:@(source_text().c_str()) options:options error:&error];
  if (!library) fail("compiling the text", error);
  return library;
}

id<MTLComputePipelineState> pipeline(id<MTLDevice> device, id<MTLLibrary> library, const Kernel& kernel, NSError** error) {
  MTLFunctionConstantValues* const constants = [MTLFunctionConstantValues new];
  for (size_t i = 0; i < kernel.constants.size(); ++i) [constants setConstantValue:&kernel.constants[i] type:MTLDataTypeInt atIndex:i];
  const id<MTLFunction> function = [library newFunctionWithName:@(kernel.name.c_str()) constantValues:constants error:error];
  if (!function) return nil;
  MTLComputePipelineDescriptor* const d = [MTLComputePipelineDescriptor new];
  d.computeFunction = function, d.label = @(kernel.key().c_str());
  d.threadGroupSizeIsMultipleOfThreadExecutionWidth = kernel.lanes != 0;
  return [device newComputePipelineStateWithDescriptor:d options:MTLPipelineOptionNone reflection:nil error:error];
}

// Apple7 (A14, M1) has the matrix step. A virtual GPU does not name its family, so one that says less is asked for a kernel
std::string missing_on(id<MTLDevice> device) {
  if ([device supportsFamily:MTLGPUFamilyApple7]) return "";
  if ([device supportsFamily:MTLGPUFamilyApple1]) {
    const id<MTLComputePipelineState> tried = pipeline(device, library_on(device), Kernel("conv", {0, 1, 1, 1, 1}, 32), nullptr);
    if (tried && tried.threadExecutionWidth == 32) return "";
  }
  return "the kernels for Metal begin with the GPUs of A14 and M1";
}

}  // namespace

void metal_source(const std::string& text) { source_text() = text; }

struct Vulkan::Metal {
  id<MTLDevice> device;
  id<MTLCommandQueue> queue;
  id<MTLLibrary> library, source;
  std::map<int, id<MTLSamplerState>> samplers;
  std::vector<std::unique_ptr<Memory>> memory;
  std::vector<std::unique_ptr<Picture>> pictures;
  std::vector<std::unique_ptr<Prepared>> prepared;
  std::vector<std::unique_ptr<Fence>> fences;
  std::vector<std::unique_ptr<Stamps>> stamps;
  std::vector<std::unique_ptr<Work>> work;
  std::mutex pipelines_mutex;
  std::map<const Pipe*, Compiled> pipelines;

  Compiled of(const Pipe* p) {
    const std::lock_guard<std::mutex> lock(pipelines_mutex);
    return pipelines.at(p);
  }
  id<MTLLibrary> with(const Kernel& kernel) const { return [source.functionNames containsObject:@(kernel.name.c_str())] ? source : library; }
};

std::vector<Engine::Gpu> Vulkan::gpus() {
  std::vector<Engine::Gpu> found;
  @autoreleasepool {
    for (const id<MTLDevice> device in devices()) {
      Engine::Gpu g;
      g.name = text_of(device.name), g.id = id_of(device), g.driver = system_version(), g.kernels = {"matrix 8x8x8"};
      g.kind = device.hasUnifiedMemory ? "integrated" : "card", g.memory = device.recommendedMaxWorkingSetSize, g.missing = missing_on(device);
      found.push_back(g);
    }
  }
  std::stable_partition(found.begin(), found.end(), [](const Engine::Gpu& g) { return g.missing.empty(); });
  return found;
}

Vulkan::Vulkan(int gpu, const std::string&, bool, const std::string&) : metal_(std::make_shared<Metal>()) {
  @autoreleasepool {
    Metal& m = *metal_;
    const std::string wanted = gpus().at(gpu).id;
    for (const id<MTLDevice> device in devices())
      if (id_of(device) == wanted) m.device = device;
    d.name = text_of(m.device.name), d.driver = system_version();
    if (const std::string why = missing_on(m.device); !why.empty()) refuse(why);
    m.queue = [m.device newCommandQueue], m.library = library_on(m.device), m.source = source_on(m.device);
    const int cores = cores_of(m.device);
    d.units = cores ? cores : 5;  // a phone does not tell; those from A14 on have 4 to 6
    d.busy = 6 * d.units, d.M = 32, d.N = 8, d.K = {8}, d.lanes = 32, d.matrix = d.asked = d.interleaved = true, d.tick_ns = 1;
    d.group_memory = m.device.maxThreadgroupMemoryLength;
    d.group_lanes = static_cast<int>(m.device.maxThreadsPerThreadgroup.width);
  }
  compiler_ = std::make_shared<Compiler>(Compiler::threads_here(), [] {});
}

Vulkan::~Vulkan() {
  compiler_.reset();
  if (metal_)
    for (const auto& f : metal_->fences)
      for (const id<MTLCommandBuffer>& work : f->work) [work waitUntilCompleted];
}

void Vulkan::refuse(const std::string& why) const { throw Failure(RIFE_NO_DEVICE, d.name + " (" + d.driver + ") cannot run the network with Metal: " + why); }

// ------------------------------------------------------------------------------------------------------------ memory

Buf Vulkan::buffer(size_t size, bool, bool) {
  Buf b;
  b.size = std::max<size_t>(size, 16);
  const id<MTLBuffer> buffer = [metal_->device newBufferWithLength:b.size options:MTLResourceStorageModeShared];
  if (!buffer) fail("no memory for " + std::to_string(b.size) + " bytes", nil);
  b.host = static_cast<char*>(buffer.contents);
  std::memset(b.host, 0, b.size);
  metal_->memory.push_back(std::make_unique<Memory>(Memory{buffer}));
  b.b = handle<VkBuffer>(metal_->memory.back().get());
  return b;
}

Img Vulkan::image(int w, int h, VkFormat format, int texel, bool, size_t*) {
  @autoreleasepool {
    MTLTextureDescriptor* const t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format_of(format) width:w height:h mipmapped:NO];
    t.storageMode = MTLStorageModePrivate, t.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    const id<MTLTexture> texture = [metal_->device newTextureWithDescriptor:t];
    if (!texture) fail("no memory for an image", nil);
    metal_->pictures.push_back(std::make_unique<Picture>(Picture{texture, w, h, texel}));
  }
  Img i;
  Picture* const p = metal_->pictures.back().get();
  i.i = handle<VkImage>(p), i.v = handle<VkImageView>(p), i.w = w, i.h = h, i.texel = texel;
  return i;
}

std::vector<Img> Vulkan::images(int w, int h, const std::vector<Texel>& texels, Buf* whole) {
  std::vector<Img> made;
  size_t end = 0;
  for (const Texel& t : texels) {
    Img i;
    i.w = w, i.h = h, i.texel = t.bytes;
    // Kernels write four texels at a time
    const size_t row = std::max<size_t>([metal_->device minimumLinearTextureAlignmentForPixelFormat:format_of(t.format)], 4 * static_cast<size_t>(t.bytes));
    i.at = aligned(end, row), i.pitch = aligned(static_cast<size_t>(w) * t.bytes, row);
    end = i.at + i.pitch * h;
    made.push_back(i);
  }
#if TARGET_OS_SIMULATOR  // images over a buffer only take memory there that the processor does not see
  constexpr MTLStorageMode storage = MTLStorageModePrivate;
  metal_->memory.push_back(std::make_unique<Memory>(Memory{[metal_->device newBufferWithLength:end options:MTLResourceStorageModePrivate]}));
  whole->b = handle<VkBuffer>(metal_->memory.back().get()), whole->size = end;
#else
  constexpr MTLStorageMode storage = MTLStorageModeShared;
  *whole = buffer(end);
#endif
  @autoreleasepool {
    for (size_t k = 0; k < made.size(); ++k) {
      Img& i = made[k];
      MTLTextureDescriptor* const t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format_of(texels[k].format) width:w height:h mipmapped:NO];
      t.storageMode = storage, t.usage = MTLTextureUsageShaderRead;
      const id<MTLTexture> texture = [handle<Memory*>(whole->b)->buffer newTextureWithDescriptor:t offset:i.at bytesPerRow:i.pitch];
      if (!texture) fail("no image over a buffer", nil);
      metal_->pictures.push_back(std::make_unique<Picture>(Picture{texture, w, h, i.texel}));
      Picture* const p = metal_->pictures.back().get();
      i.i = handle<VkImage>(p), i.v = handle<VkImageView>(p);
    }
  }
  return made;
}

VkSampler Vulkan::sampler(SamplerKind kind) {
  if (!metal_->samplers.count(kind)) {
    MTLSamplerDescriptor* const s = [MTLSamplerDescriptor new];
    s.minFilter = s.magFilter = kind == LINEAR ? MTLSamplerMinMagFilterLinear : MTLSamplerMinMagFilterNearest;
    s.sAddressMode = s.tAddressMode = kind == NEAREST_BORDER ? MTLSamplerAddressModeClampToZero : MTLSamplerAddressModeClampToEdge;
    s.normalizedCoordinates = NO;
    metal_->samplers[kind] = [metal_->device newSamplerStateWithDescriptor:s];
  }
  return reinterpret_cast<VkSampler>(static_cast<uintptr_t>(kind) + 1);
}
bool Vulkan::filters(VkFormat, SamplerKind kind) const { return kind != CUBIC; }
size_t Vulkan::tile_heap() const { return 0; }
Buf Vulkan::tile_buffer(size_t, size_t&) { refuse("on-chip memory"); }  // that is Qualcomm's

void Vulkan::copy(VkCommandBuffer c, const Buf& from, const Buf& to, size_t bytes) const {
  const id<MTLBuffer> source = handle<Memory*>(from.b)->buffer, target = handle<Memory*>(to.b)->buffer;
  Step s;
  s.copy = [=](id<MTLBlitCommandEncoder> e) { [e copyFromBuffer:source sourceOffset:0 toBuffer:target destinationOffset:0 size:bytes]; };
  handle<Work*>(c)->steps.push_back(std::move(s));
}
void Vulkan::copy(VkCommandBuffer c, const Buf& from, size_t at, const Img& to) const {
  const id<MTLBuffer> source = handle<Memory*>(from.b)->buffer;
  const Picture p = *handle<Picture*>(to.i);
  Step s;
  s.copy = [=](id<MTLBlitCommandEncoder> e) {
    const size_t row = static_cast<size_t>(p.w) * p.texel;
    [e copyFromBuffer:source
               sourceOffset:at
          sourceBytesPerRow:row
        sourceBytesPerImage:row * p.h
                 sourceSize:MTLSizeMake(p.w, p.h, 1)
                  toTexture:p.texture
           destinationSlice:0
           destinationLevel:0
          destinationOrigin:MTLOriginMake(0, 0, 0)];
  };
  handle<Work*>(c)->steps.push_back(std::move(s));
}
void Vulkan::copy(VkCommandBuffer c, const Img& from, const Buf& to, size_t at, int row) const {
  const id<MTLBuffer> target = handle<Memory*>(to.b)->buffer;
  const Picture p = *handle<Picture*>(from.i);
  Step s;
  s.copy = [=](id<MTLBlitCommandEncoder> e) {
    const size_t pitch = static_cast<size_t>(row) * p.texel;
    [e copyFromTexture:p.texture
                     sourceSlice:0
                     sourceLevel:0
                    sourceOrigin:MTLOriginMake(0, 0, 0)
                      sourceSize:MTLSizeMake(p.w, p.h, 1)
                        toBuffer:target
               destinationOffset:at
          destinationBytesPerRow:pitch
        destinationBytesPerImage:pitch * p.h];
  };
  handle<Work*>(c)->steps.push_back(std::move(s));
}

// Frames in the memory of the GPU: none yet. A CVPixelBuffer or an MTLTexture of the caller would come in here
bool Vulkan::on_gpu(const void*, ptrdiff_t) const { return false; }
void Vulkan::copy_in(VkCommandBuffer, const void*, ptrdiff_t, const Img&) const {}
void Vulkan::copy_in(VkCommandBuffer, const void*, ptrdiff_t, const Buf&, size_t, size_t, int) const {}
void Vulkan::copy_out(VkCommandBuffer, const Buf&, size_t, size_t, void*, ptrdiff_t, size_t, int) const {}

void Vulkan::upload(const Buf& b, const void* data, size_t bytes) { std::memcpy(b.host, data, bytes); }
void Vulkan::download(const Buf& b, void* data, size_t bytes) { std::memcpy(data, b.host, bytes); }

// ------------------------------------------------------------------------------------------------------------ launches

Launch Vulkan::launch(const Kernel& kernel, const std::string& role, const std::vector<Bind>& binds, const std::vector<char>& args, uint32_t gx, uint32_t gy,
                      uint32_t gz) {
  const auto [it, is_new] = pipes_.emplace(kernel.key(), Pipe{});
  Pipe& pipe = it->second;
  const auto known = metal_kernels().find(kernel.name);
  const bool own = known == metal_kernels().end();
  if (is_new)
    pipe.compiled = compiler_->add(
        [m = metal_, &pipe, kernel, known, own] {
          @autoreleasepool {
            MetalGroup group{MetalGroup::Fixed, kernel.lanes, 1, 1};
            const size_t memory = m->device.maxThreadgroupMemoryLength;
            if (kernel.name == "encoder") {
              group.kind = MetalGroup::Encoder;
              group.small = memory < MetalEncoderTile<ENCODER_ROWS, ENCODER_COLUMNS>::bytes;
            } else if (kernel.name == "conv") {
              const auto& c = kernel.constants;
              group = {MetalGroup::Conv, kernel.lanes, 1, 1, c[2], c[3], c[4]};
            } else if (own) {
              fail("unknown kernel " + kernel.name, nil);
            } else {
              const auto& lanes = known->second.lanes;
              group = {MetalGroup::Fixed, lanes[0], lanes[1], lanes[2]};
              if (metal_kernels().count(kernel.name + "_small")) {
                group.kind = MetalGroup::Head;
                group.y = kernel.constants[2];
                group.small = group.y == 8;
              }
            }
            for (;;) {
              Kernel choice = kernel;
              if (group.small) choice.name += "_small";
              if (own) choice.lanes = group.x;
              if (group.kind == MetalGroup::Conv) {
                choice.constants[0] = static_cast<int>(group.shared());
                choice.constants[3] = group.sharing;
                choice.constants[4] = group.pixels;
              }
              NSError* error = nil;
              const id<MTLComputePipelineState> made = pipeline(m->device, m->with(choice), choice, &error);
              if (!made) fail("the kernel " + choice.key(), error);
              if (own && made.threadExecutionWidth != 32) fail("the kernel " + choice.key() + " does not run 32 lanes at a time", nil);
              const MetalLimits limit{memory, made.maxTotalThreadsPerThreadgroup};
              const size_t fixed = made.staticThreadgroupMemoryLength;
              if (group.fits(limit, fixed)) {
                const std::lock_guard<std::mutex> lock(m->pipelines_mutex);
                m->pipelines[&pipe] = {made, group};
                break;
              }
              if (!group.reduce(limit, fixed))
                fail("the kernel " + choice.key() + " needs " + std::to_string(group.threads()) + " threads and " + std::to_string(fixed + group.shared()) +
                         " bytes of threadgroup memory, limits " + std::to_string(limit.threads) + " and " + std::to_string(memory),
                     nil);
            }
          }
        },
        !behind);
  else if (!behind)
    hurry(pipe);

  auto p = std::make_unique<Prepared>();
  int buffers = 1, textures = 0;  // the first buffer has the arguments
  for (size_t i = 0; i < binds.size(); ++i) {
    const Bind& b = binds[i];
    Binding to = {};
    if (b.type == VK_DESCRIPTOR_TYPE_STORAGE_BUFFER || b.type == VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER) {
      to.buffer = handle<Memory*>(b.buffer.buffer)->buffer, to.offset = b.buffer.offset, to.place = buffers++;
    } else {
      to.texture = handle<Picture*>(b.image.imageView)->texture, to.place = textures++;
      if (b.type == VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER) to.sampler = metal_->samplers.at(static_cast<int>(reinterpret_cast<uintptr_t>(b.image.sampler)) - 1);
    }
    if (!own) to.place = i < known->second.places.size() ? known->second.places[i] : -1;
    if (to.place >= 0) p->bindings.push_back(to);
  }
  Launch l{kernel, role, &pipe, handle<VkDescriptorSet>(p.get()), args, {gx, gy, gz}};
  metal_->prepared.push_back(std::move(p));
  return l;
}

void Vulkan::record(VkCommandBuffer c, const Launch& l) const {
  compiler_->wait(l.pipe->compiled);
  Step s;
  s.compiled = metal_->of(l.pipe), s.prepared = handle<Prepared*>(l.set);
  s.args = l.args, s.groups = MTLSizeMake(l.groups[0], l.groups[1], l.groups[2]), s.parallel = l.parallel;
  const MetalGroup& g = s.compiled.group;
  s.groups.width *= g.more;
  if (g.small && g.kind == MetalGroup::Encoder) {
    int size[2];  // h and w at the start of MetalEncoderArgs
    std::memcpy(size, s.args.data(), sizeof(size));
    s.groups = MTLSizeMake(tiles(size[1], ENCODER_SMALL_COLUMNS), tiles(size[0], ENCODER_SMALL_ROWS), 1);
  } else if (g.small && g.kind == MetalGroup::Head && l.kernel.constants[2] != g.y) {
    int height;
    std::memcpy(&height, s.args.data() + offsetof(kernel_arguments::HeadArgs, h), sizeof(height));
    s.groups.height = tiles(height, g.y - 1);
  }
  s.args.resize(aligned(s.args.size(), 16));  // of a structure whose largest member has 16 bytes
  handle<Work*>(c)->steps.push_back(std::move(s));
}
void Vulkan::barrier(VkCommandBuffer) const {}  // it only stands beside copies, which are a pass of their own
void Vulkan::hurry(const Pipe& p) const { compiler_->hurry(p.compiled); }
int Vulkan::stop() const { return compiler_->stop(); }
const std::map<std::string, Pipe>& Vulkan::pipelines() const {
  for (const auto& [key, p] : pipes_) compiler_->wait(p.compiled);
  return pipes_;
}
PFN_vkVoidFunction Vulkan::function(const char*) const { return nullptr; }

// ------------------------------------------------------------------------------------------------------------ running

VkCommandBuffer Vulkan::commands() {
  metal_->work.push_back(std::make_unique<Work>());
  return handle<VkCommandBuffer>(metal_->work.back().get());
}
void Vulkan::begin(VkCommandBuffer c, bool) const { handle<Work*>(c)->steps.clear(); }
void Vulkan::end(VkCommandBuffer) const {}

VkFence Vulkan::fence() {
  metal_->fences.push_back(std::make_unique<Fence>());
  return handle<VkFence>(metal_->fences.back().get());
}
VkQueryPool Vulkan::timestamps(uint32_t n) {
  metal_->stamps.push_back(std::make_unique<Stamps>());
  metal_->stamps.back()->stamps.resize(n);
  return handle<VkQueryPool>(metal_->stamps.back().get());
}
void Vulkan::forget(VkCommandBuffer, VkQueryPool, uint32_t) const {}
// The GPUs of Apple tell the time only where a submission begins or ends, so a time in the middle ends one
void Vulkan::stamp(VkCommandBuffer c, VkQueryPool pool, uint32_t i) const {
  Step s;
  s.stamp = &handle<Stamps*>(pool)->stamps[i];
  handle<Work*>(c)->steps.push_back(std::move(s));
}
std::vector<uint64_t> Vulkan::ticks(VkQueryPool pool, uint32_t n) const {
  std::vector<uint64_t> t;
  const auto& stamps = handle<Stamps*>(pool)->stamps;
  // Submissions may overlap, so that the later one seems to end first; whoever subtracts two times expects them in order, as from Vulkan
  for (uint32_t i = 0; i < n; ++i)
    t.push_back(std::max(t.empty() ? 0 : t.back(), static_cast<uint64_t>((stamps[i].end ? stamps[i].work.GPUEndTime : stamps[i].work.GPUStartTime) * 1e9)));
  return t;
}

void Vulkan::enqueue(VkCommandBuffer c, VkFence done) {
  const std::lock_guard<std::mutex> lock(queue_mutex_);
  @autoreleasepool {
    Encoding encoding(metal_->queue, *handle<Fence*>(done));
    for (const Step& s : handle<Work*>(c)->steps) encoding.add(s);
    encoding.send();
  }
}
void Vulkan::submit(VkCommandBuffer c, VkFence done) { enqueue(c, done); }
void Vulkan::send_setup() {}
// Copies beside the computing (Device::copies_beside): not here
void Vulkan::send(Lane, VkCommandBuffer, const std::vector<VkSemaphore>&, VkSemaphore, VkFence) {}
VkSemaphore Vulkan::semaphore() { return VK_NULL_HANDLE; }
VkCommandBuffer Vulkan::copying(const Buf&, const Buf&, size_t) { return VK_NULL_HANDLE; }
void Vulkan::wait(VkFence done) const {
  std::vector<id<MTLCommandBuffer>> work;
  work.swap(handle<Fence*>(done)->work);
  for (const id<MTLCommandBuffer>& w : work) [w waitUntilCompleted];
  for (const id<MTLCommandBuffer>& w : work)
    if (w.status == MTLCommandBufferStatusError) fail("computing", w.error);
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
  if (r != VK_SUCCESS) throw Failure(RIFE_FAILED, what + " with Metal");
}
const std::map<std::string, Spirv>& embedded_kernels() {
  static const std::map<std::string, Spirv> none;
  return none;
}
const std::map<std::string, Spirv>& measuring_kernels() { return embedded_kernels(); }
rife_rates Engine::measure(int, const std::string&, bool) { throw Failure(RIFE_BAD_ARGUMENT, "the rates of a GPU are measured with Vulkan"); }
