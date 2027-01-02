// The functions of NVIDIA's driver that the CUDA engine uses, declared here so that no toolkit is needed to build it. The driver's library is opened at run
// time.
#pragma once
#include <cstddef>
#include <cstdint>

namespace cuda {

typedef int Result;  // 0: done
typedef int Card;
typedef unsigned long long Address, Image, Surface;  // memory, an image for sampling, one for writing
typedef struct Context_* Context;
typedef struct Module_* Module;
typedef struct Function_* Function;
typedef struct Stream_* Stream;
typedef struct Event_* Event;
typedef struct Array_* Array;

enum Format { U8 = 1, U16 = 2, U32 = 3, HALF = 0x10, UNORM8 = 0xc0, UNORM16 = 0xc3 };  // UNORM: numbers from 0 to 1, for kernels that write an image
enum { MEMORY_HOST = 1, MEMORY_DEVICE = 2, MEMORY_ARRAY = 3, MEMORY_ANY = 4 };
enum { RESOURCE_ARRAY = 0, RESOURCE_PITCH2D = 3 };
enum { ADDRESS_CLAMP = 1, ADDRESS_BORDER = 3 };
enum { READ_AS_INTEGER = 1 };
enum { ARRAY_WRITTEN = 2, ARRAY_GATHERED = 8 };
enum { EVENT_BLOCKS = 1 };
enum { ATTRIBUTE_SHARED = 8, ATTRIBUTE_WARP = 10, ATTRIBUTE_TEXTURE_ALIGNMENT = 14, ATTRIBUTE_TEXTURE_PITCH_ALIGNMENT = 51 };
enum { ATTRIBUTE_UNITS = 16, ATTRIBUTE_MAJOR = 75, ATTRIBUTE_MINOR = 76, ATTRIBUTE_INTEGRATED = 18 };
enum { POINTER_MEMORY = 2, POINTER_DEVICE = 9 };
enum { NOT_COMPILED_FOR_IT = 209 };

struct ArrayDescription {
  size_t width, height, depth;
  Format format;
  unsigned channels, flags;
};
struct Resource {
  int type;
  union {
    Array array;
    struct {
      Address memory;
      Format format;
      unsigned channels;
      size_t width, height, pitch;
    } rows;
    int reserved[32];
  } of;
  unsigned flags;
};
struct Sampling {
  int address[3];
  int linear;
  unsigned flags, anisotropy;
  int mipmap_linear;
  float bias, least, most, border[4];
  int reserved[12];
};
struct Copy {  // of a rectangle
  size_t from_x, from_y;
  unsigned from_type;
  const void* from_host;
  Address from_device;
  Array from_array;
  size_t from_pitch, to_x, to_y;
  unsigned to_type;
  void* to_host;
  Address to_device;
  Array to_array;
  size_t to_pitch, bytes, rows;
};

// clang-format off
#define CUDA_FUNCTIONS(X) \
  X(Init, "cuInit", (unsigned flags)) \
  X(DriverGetVersion, "cuDriverGetVersion", (int* version)) \
  X(DeviceGetCount, "cuDeviceGetCount", (int* count)) \
  X(DeviceGet, "cuDeviceGet", (Card* card, int ordinal)) \
  X(DeviceGetName, "cuDeviceGetName", (char* name, int length, Card card)) \
  X(DeviceGetUuid, "cuDeviceGetUuid_v2", (uint8_t* uuid, Card card)) \
  X(DeviceGetAttribute, "cuDeviceGetAttribute", (int* value, int attribute, Card card)) \
  X(DeviceTotalMem, "cuDeviceTotalMem_v2", (size_t* bytes, Card card)) \
  X(DevicePrimaryCtxRetain, "cuDevicePrimaryCtxRetain", (Context* context, Card card)) \
  X(DevicePrimaryCtxRelease, "cuDevicePrimaryCtxRelease_v2", (Card card)) \
  X(CtxPushCurrent, "cuCtxPushCurrent_v2", (Context context)) \
  X(CtxPopCurrent, "cuCtxPopCurrent_v2", (Context* context)) \
  X(ModuleLoadData, "cuModuleLoadData", (Module* module, const void* image)) \
  X(ModuleUnload, "cuModuleUnload", (Module module)) \
  X(ModuleGetGlobal, "cuModuleGetGlobal_v2", (Address* address, size_t* bytes, Module module, const char* name)) \
  X(ModuleGetFunction, "cuModuleGetFunction", (Function* function, Module module, const char* name)) \
  X(MemAlloc, "cuMemAlloc_v2", (Address* address, size_t bytes)) \
  X(MemFree, "cuMemFree_v2", (Address address)) \
  X(PointerGetAttribute, "cuPointerGetAttribute", (void* value, int attribute, Address address)) \
  X(MemHostAlloc, "cuMemHostAlloc", (void** memory, size_t bytes, unsigned flags)) \
  X(MemFreeHost, "cuMemFreeHost", (void* memory)) \
  X(MemsetD8Async, "cuMemsetD8Async", (Address to, unsigned char value, size_t count, Stream stream)) \
  X(MemcpyAsync, "cuMemcpyAsync", (Address to, Address from, size_t bytes, Stream stream)) \
  X(Memcpy2DAsync, "cuMemcpy2DAsync_v2", (const Copy* copy, Stream stream)) \
  X(ArrayCreate, "cuArray3DCreate_v2", (Array* array, const ArrayDescription* description)) \
  X(ArrayDestroy, "cuArrayDestroy", (Array array)) \
  X(TexObjectCreate, "cuTexObjectCreate", (Image* image, const Resource* resource, const Sampling* sampling, const void* view)) \
  X(TexObjectDestroy, "cuTexObjectDestroy", (Image image)) \
  X(SurfObjectCreate, "cuSurfObjectCreate", (Surface* surface, const Resource* resource)) \
  X(SurfObjectDestroy, "cuSurfObjectDestroy", (Surface surface)) \
  X(StreamCreate, "cuStreamCreate", (Stream* stream, unsigned flags)) \
  X(StreamDestroy, "cuStreamDestroy_v2", (Stream stream)) \
  X(StreamSynchronize, "cuStreamSynchronize", (Stream stream)) \
  X(EventCreate, "cuEventCreate", (Event* event, unsigned flags)) \
  X(EventDestroy, "cuEventDestroy_v2", (Event event)) \
  X(EventRecord, "cuEventRecord", (Event event, Stream stream)) \
  X(EventSynchronize, "cuEventSynchronize", (Event event)) \
  X(EventElapsedTime, "cuEventElapsedTime", (float* ms, Event from, Event to)) \
  X(LaunchKernel, "cuLaunchKernel", (Function f, unsigned groups_x, unsigned groups_y, unsigned groups_z, unsigned lanes_x, unsigned lanes_y, \
                                     unsigned lanes_z, unsigned group_memory, Stream stream, void** parameters, void** extra)) \
  X(GetErrorString, "cuGetErrorString", (Result result, const char** text))
// clang-format on

struct Driver {
#define X(name, symbol, parameters) Result(*name) parameters = nullptr;
  CUDA_FUNCTIONS(X)
#undef X
};
const Driver& driver();  // throws a Failure where there is none

}  // namespace cuda
