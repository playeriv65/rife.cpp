// rife.cpp: the frames between two video frames, computed by the network RIFE on a GPU, with Vulkan or CUDA, or on the processor.
//
// A function that fails returns NULL or a status; rife_error() has the reason as text. Strings are UTF-8. Set a structure to zero before you fill it
// (`= {0}`): zero is what a field that you do not know should have, also one that a later version adds.
//
// A program that was compiled with one version runs with the library of every later one that has the same first two numbers; from 1.0 on the first is enough.
#ifndef RIFE_H
#define RIFE_H
#include <stddef.h>
#include <stdint.h>

#define RIFE_VERSION_MAJOR 0
#define RIFE_VERSION_MINOR 2
#define RIFE_VERSION_PATCH 4

#if !defined(RIFE_BUILD)  // by the build of the shared library only
#define RIFE_API
#elif defined(_WIN32)
#define RIFE_API __declspec(dllexport)
#else
#define RIFE_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef enum rife_status {
  RIFE_OK = 0,
  RIFE_BAD_ARGUMENT = 1,
  RIFE_BAD_MODEL = 2,      // no such file, or not one that this version reads
  RIFE_NO_DEVICE = 3,      // no such GPU, or one (or a processor) without a feature that the network needs
  RIFE_FAILED = 4,         // out of memory, device lost
  RIFE_WRONG_PICTURE = 5,  // this GPU with this driver computes the test picture of the model wrongly or crashes at it (rife_checks)
  RIFE_BUSY = 6,           // rife_tune: other programs use the GPU, or its clock does not settle
} rife_status;

typedef enum rife_order {
  RIFE_PLANES = 0,
  RIFE_RGB = 1,
  RIFE_RGBA = 2,  // the fourth sample is not read, and comes back as the largest
  RIFE_BGR = 3,
  RIFE_BGRA = 4,
} rife_order;

// What all frames of a video have in common. They have three planes.
typedef struct rife_video {
  int width, height;              // of the first plane
  int bits;                       // 8: one byte per sample; 9 to 16: the low bits of two bytes; 32: floating point from 0 to 1, only with `order`
  int subsample_x, subsample_y;   // planes 1 and 2 have width >> subsample_x and height >> subsample_y, rounded up; 0 or 1
  int rgb;                        // the planes are R, G, B; else Y, U, V. The network sees the luma, or RGB if its model file says so; all planes move along
  int given_width, given_height;  // of the frames that are given, where they are larger than those that come back: they are scaled down to width x height, and
                                  // everything is computed from that. 0: the same size
  int order;                      // with rgb: of the samples of a pixel, if they lie side by side in plane 0 (rife_order); planes 1 and 2 stay NULL
} rife_video;

struct AHardwareBuffer;  // of Android

// Memory of the GPU that another program interface has made: Direct3D, CUDA, Vulkan. The backend "vulkan" on Windows and Linux computes from it and into it.
// Addresses of CUDA go straight into rife_frame.plane and rife_output.plane. docs/shared_memory.md
typedef enum rife_handle {
  RIFE_OPAQUE_FD = 1,       // Linux: a file descriptor, exported by Vulkan or CUDA on the same GPU
  RIFE_DMA_BUF = 2,         // Linux: a file descriptor, with rows only
  RIFE_OPAQUE_WIN32 = 3,    // Windows: a HANDLE, exported by Vulkan or CUDA on the same GPU
  RIFE_D3D11_TEXTURE = 4,   // Windows: an ID3D11Texture2D*, any one: also the array of a decoder, without flags for sharing
  RIFE_D3D12_RESOURCE = 5,  // Windows: an ID3D12Resource*, a texture in the state COMMON during the calls
} rife_handle;

typedef enum rife_format {
  RIFE_ROWS = 0,  // no texture: rows of samples as `bits` and `order` of the video say; it must have an order
  // Textures in the layout of the driver. For videos in RGB:
  RIFE_RGBA8 = 1,
  RIFE_BGRA8 = 2,
  RIFE_RGB10A2 = 3,
  RIFE_RGBA16F = 4,  // what is not between 0 and 1 is clipped
  // For videos in 4:2:0:
  RIFE_NV12 = 5,
  RIFE_P010 = 6,
} rife_format;

// Set to zero what is not named for the kind. Textures of Direct3D need `kind` and `handle`, those of Direct3D 12 also `fence`: the rest is read from them
typedef struct rife_memory_info {
  rife_handle kind;
  intptr_t handle;  // the pointer, HANDLE or file descriptor
  // A fence that counts, 0: none. For Direct3D 12 an ID3D12Fence*, for the kinds 1 to 3 the exported timeline semaphore of Vulkan. Direct3D 11 needs none
  intptr_t fence;
  // Of the kinds 1 to 3:
  rife_format format;
  int width, height;  // of a texture. A frame lies in its top left corner
  int written;        // of a texture, 1: outputs go there too. Then it was made with VK_IMAGE_USAGE_STORAGE_BIT
  uint64_t size;      // bytes of the whole allocation
  uint64_t offset;    // of the first row, a multiple of 256
  ptrdiff_t stride;   // bytes from row to row, a multiple of 4, with room for a multiple of 4 pixels
  uint64_t modifier;  // of a dma-buf, as DRM names it. Only 0, linear, can be read
} rife_memory_info;

typedef struct rife_memory rife_memory;  // from rife_import_memory

// One use of it, as a frame or an output
typedef struct rife_shared {
  rife_memory* memory;
  int slice;        // of an array of textures of Direct3D
  uint64_t wait;    // the call begins when the fence has reached this value. After 2 seconds it fails, and has changed nothing. 0: it does not wait
  uint64_t signal;  // of an output: the value that the fence gets when the picture is there; not if the call fails. 0: none
} rife_shared;

// A frame in the caller's memory, which must stay unchanged during the call it is given to.
// Each row of an input or output plane starts at a multiple of the sample size in bytes. Rows do not overlap.
typedef struct rife_frame {
  uint64_t id;           // the same number means the same picture: it is copied and encoded once and kept for the next calls
  const void* plane[3];  // all NULL: the frame is prepared (rife_prepare). With the backend "cuda" also memory of CUDA on the GPU of the network, in which
                         // everything has been written (docs/cuda.md)
  ptrdiff_t stride[3];   // bytes from row to row
  int full_range;        // of Y, U and V, 0: 16 is black and 235 white. A `buffer` may say so itself. R, G and B always have the full range
  int chroma_location;   // of smaller planes, ITU-T H.273: 0 left, 1 centre, 2 top left, 3 top, 4 bottom left, 5 bottom
  union {                // instead of `plane`:
    struct AHardwareBuffer* buffer;  // Android: the frame as the decoder has left it, in the top left corner. Or RGBA, see rife_output
    const rife_shared* shared;       // Windows and Linux
  };
} rife_frame;

typedef struct rife_output {
  void* plane[3];  // may be memory of CUDA too, whatever the frames are in; the call returns when it is written
  ptrdiff_t stride[3];
  double milliseconds;               // set by the call: how long the GPU worked for it, copies included unless other units do them meanwhile
  union {                            // instead of `plane`:
    struct AHardwareBuffer* buffer;  // Android: R8G8B8A8, or R10G10B10A2 for more than 8 bits. With RIFE_RGBA always R8G8B8A8: the bytes of the
                                     // samples, so that more than 8 bits take two texels a pixel; docs/android.md
    const rife_shared* shared;       // Windows and Linux
  };
} rife_output;

// What the engine does to be faster or better than the network alone, each part on its own (docs/levels.md says what each is worth). With all of them off it
// computes what PyTorch computes from the same weights
typedef enum rife_part {
  RIFE_SHARED_RUN = 1,        // outputs between the same two frames share a run of the network, except in fast motion; off: every output has a run for its time
  RIFE_LOCAL_CORRECTION = 2,  // the last step of the correction only where the step before leaves a difference; off: everywhere
  RIFE_CORRECTION = 4,        // the flow is corrected on the full frames
  RIFE_SPARSE_MOTION = 8,     // only on the processor: the motion at the time of an output is found for every second pixel of every second row and is linear
                              // between them; off: for every pixel. GPUs always do the latter
  RIFE_ALL_PARTS = 15
} rife_part;

// In place of a GPU: the processor of the computer computes, the same pictures, slower. It needs AVX2, or Linux on ARM (docs/cpu.md); rife_describe_gpu tells
// of it too
#define RIFE_PROCESSOR (-1)

// The original entry points read through backend. To use npu_wait, pass sizeof(rife_options) to the corresponding _sized function.
typedef struct rife_options {
  const char* model;   // file made by tools/convert.py
  int gpu;             // 0 to rife_gpu_count() - 1, or RIFE_PROCESSOR
  int network_height;  // the network sees a smaller picture if the video has more lines (pixels of its shorter side); 0: as the levels of the
                       // model say. The output is always sampled from the full frames
  int realtime;       // 1: for playback. A level that is asked for (rife_pick_level, rife_level_ready) is made ready and timed on a thread of low priority, and
                      // then the faster ones that rife_pick_level may need instead. 0: for files. Every level is made ready when it is first asked for
  const char* cache;  // directory for the compiled kernels, which makes the next start fast; NULL: the user's cache directory
  // Android with an Adreno GPU: it works at about this clock, and not above it while no other program uses it. Its driver asks for the highest one whenever a
  // program computes; a lower one saves 25 to 30% of the phone's power (docs/android.md). As a limit the system takes the first value of a process until its
  // end. 0: as the driver wants
  int gpu_megahertz;
  int off;                    // sum of the parts (rife_part) that are turned off
  const char* output_filter;  // with which the output samples the frames: "bspline9", "catmull_rom" or "bilinear"; NULL: that of the model file
  const char* arithmetic;     // "fp16", or "int8": maps and most filters with 8 bits, which is faster on some GPUs and close to fp16 (docs/levels.md). Needs a
                              // model file that holds both and the matrix step 16 x 16 x 16 on fp16 and on 8-bit integers,
                              // which GPUs of AMD have and those of NVIDIA do not; NULL: fp16
  const char*
      backend;  // what computes; the pictures are the same. NULL: what this library is built with, "vulkan", on Apple's systems "metal". The other one is a
                // second file beside this one. Where it cannot run rife_open fails:
                // "cuda" for NVIDIA GPUs from the generation Turing on: librife-cuda.so or rife-cuda.dll. `gpu` counts as rife_cuda_gpu_count (docs/cuda.md)
                // "vulkan" on a Mac: librife-vulkan.dylib, and a layer of Vulkan over Metal. `gpu` counts as rife_vulkan_gpu_count (docs/metal.md)
  const char* npu_wait;  // Shared DSP memory only: NULL or "event" for speed, "semaphore" to let other GPU work run between batches (docs/hexagon.md)
} rife_options;

// One network on one GPU for one kind of video
typedef struct rife rife;

// rife_open does not wait for the kernels, which the driver compiles when a GPU, a driver or a size of video is new: up to some seconds.
// rife_close does not wait for them either; the exit of the process does, for those that the driver is working on.
//
// It does wait the first time that a model runs on a GPU with its driver and this version of the library: then it computes the test picture of the model file,
// which takes as long as compiling the kernels for it (docs/vulkan.md). If the picture is wrong it takes the kernels without matrix units, and if that is
// wrong too it fails with RIFE_WRONG_PICTURE: show the video as it is, or open RIFE_PROCESSOR if nobody has chosen the GPU. What it has found lies in the
// folder of `cache`; a program that cannot write there has it for as long as it runs. Open the network on a thread of its own if a film plays meanwhile
RIFE_API rife* rife_open(const rife_options* options, const rife_video* video);
RIFE_API rife* rife_open_sized(const rife_options* options, size_t options_size, const rife_video* video);
RIFE_API void rife_close(rife* r);

// The frame at time t between frame a (t = 0) and frame b (t = 1), written to `out` when the call returns. The two frames need not be neighbours. Levels
// are the speeds of a model for this size of video, 0 is the fastest and rife_levels() - 1 the best one: how large the network's picture is and how many of
// its blocks run.
//
// May be called from several threads at once; the calls then overlap their copying and computing.
RIFE_API rife_status rife_interpolate(rife* r, const rife_frame* a, const rife_frame* b, float t, int level, rife_output* out);

// The same for who knows how many frames there will be between these two, which decides what they share (RIFE_SHARED_RUN): a single one is computed for its own
// time, several share a run of the network, 0 says that nobody knows. rife_interpolate is a call with 0, and shares. The number of a pair may differ from that
// of the next one, and a wrong one costs time or a little sharpness: it never gives a wrong picture. With realtime = 0 the picture depends on nothing but the
// arguments, in whatever order threads make their calls. With realtime = 1 fast motion between the frames before also gives every one its own run, as far as
// that motion is known by then
RIFE_API rife_status rife_interpolate_one_of(rife* r, const rife_frame* a, const rife_frame* b, float t, int level, int outputs, rife_output* out);

// Gives a frame ahead of the calls that need it, such as when a decoder or a camera has it: it is copied once, straight into memory that the GPU reads, and the
// GPU begins to compute its features for this level. The call returns as soon as the frame is copied, and the caller's memory is free for the next one. From
// then on the frame is named by its `id` alone, with planes that are NULL, in every function that takes frames and a `rife*`, until rife_release. All other
// fields stay as they were given here.
//
// Any number of frames may be prepared at a time. Each has its own memory on the side of the computer, which the next one takes over when it is released, so
// that a stream allocates nothing. The GPU holds the three frames that were prepared or used last. An older one is uploaded and computed again when a
// call needs it, so prepare no more than two ahead of the calls. A frame that no call ever uses is released like any other.
//
// The processor (RIFE_PROCESSOR) only copies ahead. Not for frames that lie in the memory of the GPU already, nor together with an NPU: RIFE_BAD_ARGUMENT.
// Like rife_interpolate it waits while the level is not ready. From any thread
RIFE_API rife_status rife_prepare(rife* r, const rife_frame* frame, int level);
RIFE_API void rife_release(rife* r, uint64_t id);  // when no call that uses the frame runs any more. Numbers of frames that are not prepared do nothing

// Makes memory of another interface usable for this network, once per texture or buffer: then name it in rife_frame.shared and rife_output.shared as often as
// you like. NULL if the driver cannot, or if it is not on the GPU of this network (rife_gpu_of_adapter). All handles stay yours: the library takes duplicates
// or references of its own, and you may close them as soon as this returns. The memory itself lives until both sides have let it go.
RIFE_API rife_memory* rife_import_memory(rife* r, const rife_memory_info* info);
RIFE_API void rife_free_memory(rife* r, rife_memory* memory);  // when no call that uses it runs any more. rife_close does it for those that are left

#ifdef RIFE_OPPONENTS
// Only in the library of RIFE Kit, for its picture in two halves: an area of the new frame comes from another method, made on the GPU at the same time
typedef enum rife_method {
  RIFE_DIS = 1,   // optical flow of Kroeger et al. 2016 with the patches of OpenCV's preset "medium", in both directions
  RIFE_MEMC = 2,  // motion compensation in blocks, from published papers about TV chips
} rife_method;
typedef struct rife_area {
  int x, y, width, height;  // in the first plane of the output
} rife_area;
RIFE_API rife_status rife_interpolate_beside(rife* r, const rife_frame* a, const rife_frame* b, float t, int level, rife_method method, rife_area area,
                                             rife_output* out);
#endif

// A frame that is given, in the size and the format of those that come back: a player that shows both has them look alike
RIFE_API rife_status rife_pass(rife* r, const rife_frame* a, rife_output* out);

RIFE_API int rife_levels(const rife* r);
RIFE_API const char* rife_level_name(const rife* r, int level);  // lines of the network's picture and how many of its blocks run: "720-5", "1080-5"

// The level that a person or a program asks for by name
typedef struct rife_wish {
  int level;  // -1: the name is none, see rife_error()
  int stays;  // 1: also when the GPU is too slow for it
} rife_wish;
// Without a network only whether the name is one: level 0 if so.
// "smooth", "balanced" or "quality": what docs/levels.md says for this size of video, and faster ones while a film plays and the GPU does not keep up.
// "max-720-5": the same from this level down, for programs that have timed the GPU. "720-5": this one and no other; if this size of video does not have it, the
// best one that is no larger. One with more blocks than the model of r has is none
RIFE_API rife_wish rife_find_level(const rife* r, const char* name);
// What it computes with, as rife_gpu_kernels says it: slower ones where the fastest failed the check. With the DSP of a Snapdragon beside the GPU
// "matrix 64x64x16 + Hexagon v81 1f3a5c7e", until that stops: then the GPU goes on alone (docs/hexagon.md)
RIFE_API const char* rife_kernels(const rife* r);
// Whether a call with this level will not have to wait for its kernels: 1, or 0 and it is made ready next. Returns at once; ask again. -1: it cannot be made
// ready
RIFE_API int rife_level_ready(rife* r, int level);
// How far the driver is with the kernels of a level, for programs that show it: `done` of `needed`, counted, both 0 until somebody has asked for the level. A
// level is ready soon after the last one. r = NULL: those for the test picture, while a rife_open of this process computes it. From any thread, returns at once
RIFE_API rife_status rife_level_kernels(const rife* r, int level, int* done, int* needed);
// For playback, both with `realtime` only. How long a new frame of a level takes on the GPU, copies included: the mean over the new frames between the same two
// frames, which nine in ten of the last seconds kept to; 0 before the level is ready
RIFE_API double rife_level_milliseconds(const rife* r, int level);
// The level for the next frame: that of the wish if it stays, else the best one up to it that takes at most so long, 0 if none does. Ask for every frame. When
// there is time to spare it tries a better level, and goes back if that takes too long. Levels that take longer than another one without a better picture are
// only taken if they stay (docs/levels.md). Only levels that are ready are chosen: until then the one before goes on, and -1 says that there is none yet: show
// the video as it is
RIFE_API int rife_pick_level(rife* r, double milliseconds, rife_wish wish);

// For programs that draw while the engine works, on the same GPU: the two share it, and a picture then takes two to three times as long. With a gap the work
// for a frame goes to the GPU in pieces of 1.5 ms, each followed by a pause `gap` times as long. 0.4 halves the longest waits of the others, and new frames
// take 40% longer (docs/vulkan.md); set it while a window is resized, for example. 0: in one piece, as at the start. At any time and from any thread; frames
// that are already on their way stay as they are
RIFE_API rife_status rife_set_gap(rife* r, float gap);

// How different two frames are, from their first plane, in the size of those that come back; takes a fraction of a millisecond, on the
// processor 2 to 3 if they are larger. On error both values are negative; see rife_error().
typedef struct rife_change {
  float cut;        // 0: b follows from a by movement; 1: nothing of a helps to predict b. Above about 0.8 they are different scenes
  float brightest;  // largest change of the mean brightness of a small area, in 8-bit steps. Below about 1 they are the same picture
} rife_change;
RIFE_API rife_change rife_compare(const rife_video* video, const rife_frame* a, const rife_frame* b);
// The same on the GPU, for frames that are there already (AHardwareBuffer, rife_shared, memory of CUDA). They stay there for the calls of rife_interpolate
RIFE_API rife_status rife_compare_on_gpu(rife* r, const rife_frame* a, const rife_frame* b, rife_change* change);

// What that means: whether there is anything to compute between the two. The limits suit video. Without movement the first frame stays until the second
typedef enum rife_motion {
  RIFE_MOVES = 0,
  RIFE_STILL = 1,  // the same picture again
  RIFE_CUT = 2,    // another scene
} rife_motion;
RIFE_API rife_motion rife_motion_of(rife_change change);

// What to show at `time` between two frames that are shown at `from` and `to`, all in seconds: one of them if it is that close, else a new one. Close is a
// millisecond, to which many files round their times, or an eighth of the way where that is less. For frames that have no times take their numbers.
// Before `from` it is the first, after `to` the second
typedef enum rife_shown {
  RIFE_FIRST = 0,
  RIFE_NEW = 1,
  RIFE_SECOND = 2,
} rife_shown;
RIFE_API rife_shown rife_shown_at(double from, double to, double time);

RIFE_API int rife_gpu_count(void);  // negative: no Vulkan, see rife_error()
RIFE_API const char* rife_gpu_name(int gpu);
RIFE_API const char* rife_gpu_kernels(int gpu);  // the fastest for its driver: "matrix 16x16x16" for its matrix units, else "plain", without fp16 "plain fp32"
RIFE_API const char* rife_gpu_driver(int gpu);   // name and version: "NVIDIA 590.44.01"
// The number of the GPU that Windows calls by this LUID, 8 bytes: DXGI_ADAPTER_DESC.AdapterLuid, ID3D12Device::GetAdapterLuid. Negative: none that Vulkan has
RIFE_API int rife_gpu_of_adapter(const void* luid);
RIFE_API const char* rife_gpu_id(int gpu);  // stays the same when the order of the GPUs changes; the UUID that also nvidia-smi shows

// What the engine does with a feature of a GPU
typedef enum rife_use {
  RIFE_NOT_USED = 0,
  RIFE_USED = 1,
  RIFE_NEEDED = 2,      // it does not run without
  RIFE_ON_REQUEST = 3,  // with an option of rife_options
} rife_use;

typedef struct rife_feature {
  const char* id;         // stays the same between versions: "matrix"
  const char* name;       // "matrix units"
  const char* technical;  // what Vulkan or the maker calls it: "VK_KHR_cooperative_matrix"
  const char* value;      // size or kind: "16x16x16"; may be empty
  int present;
  rife_use use;  // by this version on this GPU
} rife_feature;

// The four texts above and everything else that decides how the engine runs there
typedef struct rife_gpu {
  const char *name, *id, *driver, *kernels;
  const char* kind;     // "discrete", "integrated", "virtual", "cpu" or "other"
  const char* vulkan;   // version: "1.4.303"
  uint64_t memory;      // bytes; of a GPU in the processor what the system lets it have
  const char* missing;  // why the engine does not run there: the exact features; NULL if it does
  const rife_feature* features;
  int feature_count;
  const char* untried;  // always NULL; 0.2.2 and older named kernels here that they did not take by themselves
} rife_gpu;
RIFE_API const rife_gpu* rife_describe_gpu(int gpu);  // NULL: no such GPU
// The same for the backend "cuda", which counts only NVIDIA's, in the order of CUDA and without those that CUDA_VISIBLE_DEVICES leaves out. The `id` of a GPU
// is the same in both. Negative and NULL: no CUDA, see rife_error()
RIFE_API int rife_cuda_gpu_count(void);
RIFE_API const rife_gpu* rife_describe_cuda_gpu(int gpu);
// The same for the backend "vulkan": on a Mac what the layers over Metal show, one GPU once for each of them; elsewhere those of rife_gpu_count
RIFE_API int rife_vulkan_gpu_count(void);
RIFE_API const rife_gpu* rife_describe_vulkan_gpu(int gpu);
// What to take where nobody has chosen: the first GPU that runs the engine, or RIFE_PROCESSOR if there is none and the processor can. The library never
// replaces the GPU that it is asked for. Who takes the processor in place of a GPU says so. 0 if nothing here can: opening it says why
RIFE_API int rife_best_gpu(void);

// A computation of a model's test picture on a GPU with its present driver, by this version of the library
typedef struct rife_check {
  const char* model;    // its name and date
  const char* kernels;  // see rife_gpu_kernels
  // "right"; "wrong"; "failed": the driver gave an error; "unfinished": the program ended, perhaps in the driver, or it still runs. Of a DSP also
  // "not started", and "lost": it stopped, perhaps while a film played
  const char* result;
  double db;           // of a right or wrong picture: how close it is, 60 and more are usual, under 50 is wrong
  const char* detail;  // wrong: from which part of the network on, if the model file has values for them; failed, not started, lost: the error
} rife_check;
// What is known of a GPU of either backend, the oldest first, for people and for reports. Returns how many; `cache` as in rife_options. They stay until the
// next call in this thread
RIFE_API int rife_checks(const rife_gpu* gpu, const char* cache, const rife_check** checks);

// Computes the test picture of the model as the first rife_open on this GPU does, and remembers the result for it. The driver may crash or hang meanwhile, so a
// program that has a film to lose calls it before, in a process of its own that has a time limit, as `rife device.try` does. RIFE_WRONG_PICTURE: no kernels are
// right there
RIFE_API rife_status rife_try_kernels(const rife_options* options);
RIFE_API rife_status rife_try_kernels_sized(const rife_options* options, size_t options_size);

// How long a new frame of a level takes on the GPU, without copies: as it is, and with what rife_tune has found, the same if that gains nothing there
typedef struct rife_gain {
  int width, height;
  int lines, blocks;  // the level: rife_level_name
  double before_ms, after_ms;
} rife_gain;
// Times other ways to cut the layers of the network into waves on this very GPU, inside of whole frames of these kinds of video, and remembers in the folder
// of `cache` those that are faster beyond the noise: every rife_open of this user takes them from then on, until driver or library change or the next
// rife_tune. They add up in another order, so the pictures are rounded differently than before: 63 to 74 dB between both, single samples up to 13 of 255 apart.
// Seconds to minutes of full load, so only when a person asks for it, at a quiet moment. progress: called with 0 to 1, returns 0 to stop (RIFE_FAILED), may be
// NULL. Whoever fails has changed nothing. Vulkan only
RIFE_API rife_status rife_tune(const rife_options* options, const rife_video* videos, int count, int (*progress)(void* user, double done), void* user);
RIFE_API rife_status rife_tune_sized(const rife_options* options, size_t options_size, const rife_video* videos, int count,
                                     int (*progress)(void* user, double done), void* user);
// What rife_tune has found on a GPU. Returns how many, which is 0 before it has run there, and -1 where that was for another driver or version of the library
// and is not used any more. They stay until the next call in this thread
RIFE_API int rife_gains(const rife_gpu* gpu, const char* cache, const rife_gain** gains);
RIFE_API rife_status rife_untune(const rife_gpu* gpu, const char* cache);  // forgets it

// What a GPU reaches in small kernels that do one thing only, in a few seconds of full load. 0: it does not have that
typedef struct rife_rates {
  double read_gb_s, write_gb_s, copy_gb_s;  // of its memory; copy counts both directions
  double fp16_tflops, fp32_tflops;          // multiply-adds in plain arithmetic, two operations each
  double matrix_tflops;                     // the matrix step of the engine, fp16
  double matrix_int8_tops;                  // the same step on 8-bit integers
  double gsamples_s;                        // bilinear samples of RGBA with 8 bits
  double megahertz;                         // of its cores in the plain fp16 arithmetic; 0: the driver does not tell
} rife_rates;
RIFE_API rife_status rife_measure_gpu(int gpu, rife_rates* rates);
// read_gb_s, fp16_tflops and megahertz only, in about half a second: for programs that look again now and then, as computers lower their clock
RIFE_API rife_status rife_measure_gpu_briefly(int gpu, rife_rates* rates);

// Of the last call that failed in this thread
RIFE_API rife_status rife_error_code(void);
RIFE_API const char* rife_error(void);
RIFE_API const char* rife_version(void);  // of the library that runs: "0.1.0"

#ifdef __cplusplus
}
#endif
#endif
