# The Vulkan engine

`src/engine/shaders` has the kernels (Slang) and `args.h` the data layout, `src/engine/vulkan` the host side: `vulkan` is a thin layer over the API that owns what it makes,
`weights` packs the layers in the order of the kernels, `network` prepares the launches, `engine` moves frames in and out. `bench` measures all of it (bench/README.md). The engine for CUDA shares the host side: [cuda.md](cuda.md).

- The network sees the luma of a frame, resized to multiples of 128 with a triangle filter (`reduce.slang`), whose width the model file may change (`rife.reduction_width`); width and height may be scaled a little differently.
- A network of a model file with `rife.input` "rgb" ([model_file.md](model_file.md), "Colours") sees the colours instead, in a picture of four fp16 values per pixel. The kernels that read it into the network have a second form,
  `rgb_` in `kernels.txt`: `reduce`, the encoder's first layer, the inputs of the blocks. Their maps have the luma's place for red and green and blue of both pictures behind all other channels (`weights.cpp` puts the filters into that order):
  15 inputs fit into the 16 channels of the first block, 28 take 32 instead of 24. The convolutions that follow are the same for both inputs.
- The planes of the output are sampled from the planes of the frames, with flow and mask enlarged from the maps of the blocks to the pixels of each plane (`output.slang`, `flow.slang`); chroma planes keep
  their place relative to the luma. The model file names the filter. For the cubic B-spline `coefficients.slang` prepares every new frame, and four bilinear samples make one of its 16 taps.
  Each output pixel samples a neighbourhood in both frames. Tiling can make these reads cheaper, but rows let the writer store four texels at once.
  On first use Vulkan times the coefficient pass and two-frame B-spline output together. For 4:2:0 and 4:2:2 the luma has its own image.
  They share one measurement on a 3840×384 strip. For 4:4:4 and RGB, all three planes share one image, measured separately on 3840×96.
  Tiling requires linear filtering and wins if it is faster in at least two of three pairs of GPU timings.
  The 16×8 output group requests one 16-lane subgroup per row when the device can set this size and run eight such subgroups together.
  With 4K 480-4 (8-bit 4:4:4, 5 s warm-up and 5 s measured in turns), tiling at 16 lanes reduced frame time on the Arc 140V with plain convolutions from 12.26 to 6.24 ms.
  On tiled images there, requesting 16 lanes reduced output from 2.24 to 1.74 ms. On the Quadro RTX 6000 with matrix steps, tiling took frame time from 1.81 to 1.85 ms
  and allocated 1.4 MiB more. On the OnePlus 15 with GPU and DSP it took frame time from 8.85 to 8.39 ms and allocated 0.8 MiB more.
  On that phone the GPU alone, hot, was slower with tiles at 4K, 14.94 instead of 13.76 ms, as each thread could store four pixels at once into rows; cold it is 2.5% faster.
- Before that `correct.slang` makes the flow fit the two frames better, on their full-size luma: steps of least squares at 1/2 and 1/1 resolution, from 1/4 on if the frame has 1.8 times the
  lines of the network's picture. At times other than 0.5 only for such frames. The step at 1/2 also says how much difference it leaves; the step at 1/1 looks only at places of 60 x 28 pixels where
  that is more than 2 of 255. That is 35% of the picture (115 pairs; P95 75%), and costs 0.5% LPIPS.
- The outputs between two frames come from one run of the network and the correction, in the middle; `output.slang` moves flow and mask to the time of the output. The engine keeps the last run.
  24 frames per second shown at 60 then need one run per frame, not two. It costs LPIPS in fast motion only, so from a mean motion of 64 pixels (at 1080 lines) on every output has a run for its
  own time, as has one that is alone in its interval (50 to 60). `motion.slang` measures it with every run, `src/core/intervals.h` decides. Files decide by the interval itself and throw a run away in fast motion. Playback decides
  by the interval before, and shares after a cut: on the 90 videos of DAVIS (24 frames per second, 6118 intervals, 8% fast) that is wrong for 2%, half of them fast ones that share a run, with 73 pixels
  in the median.
- Launches are prepared once per slot, pair of slots and exit. A new time changes 4 bytes of the arguments.
- Without the matrix step `plain.slang` computes the convolutions. The encoder and the full-resolution block can each
  use `planes.slang` instead, with their own choice of map layout and strip height (see "Tuning").
- Which kernels: the fastest that the driver has what is needed for, on every GPU alike. "Is the picture right?" below says what happens where those fail. Right pictures of matrix steps have been seen on NVIDIA, AMD's RDNA 3 and Adreno 8xx.

## What the driver needs

`Features` in `vulkan.cpp` asks the driver for each feature in the core or its extension. No kernel needs `scalarBlockLayout`, including those with pointers and matrix steps.

| Where | Requirement | What uses it |
|---|---|---|
| Every run | Vulkan 1.1 | SPIR-V 1.3 and the queries for features |
| Every run | Compute queue with nonzero `timestampValidBits` | Commands and the engine's timings around dispatches |
| Every run | `storageBuffer16BitAccess` | Half values in buffers, including in `average_luma` and `input_area` with fp32 arithmetic |
| Every run | `shaderStorageImageExtendedFormats` | `unpack` and `scale` write R8, the image versions of `coefficients` and the last convolution write half formats |
| fp16 arithmetic | `shaderFloat16` | Convolutions and per-pixel sums. Without it see "Without fp16 arithmetic" |
| Matrix steps | Vulkan 1.3 and `VK_KHR_cooperative_matrix` with a supported shape | Slang emits SPIR-V 1.6 for these convolutions and encoders |
| Matrix steps | `vulkanMemoryModel`, `vulkanMemoryModelDeviceScope` | All matrix kernels declare the memory model. Most, including `conv_shared`, also declare device scope |
| Matrix steps | `subgroupSizeControl`, `computeFullSubgroups` | The pipelines specify a width and require full subgroups |
| Pointers | `bufferDeviceAddress` | `plain_*_pointers` and `conv_shared` |
| 8-bit models | `shaderInt8`, `storageBuffer8BitAccess` and the declared `uniformAndStorageBuffer8BitAccess` | `reduce8`, `input8`, `encoder8` and `conv8` |
| External images | `shaderStorageImageWriteWithoutFormat` | `texture_out` |
| Android buffers | Foreign queues, Android hardware buffer import and `samplerYcbcrConversion` | `system_frame` and `system_output` |
| Shared memory | External memory and semaphores (fd, dma-buf or Win32), timeline semaphores where available | Import and synchronization in `shared.cpp` |
| Portability drivers | `VK_KHR_portability_subset` when advertised | Device creation |
| Rounding | Shader float controls | `adapted` requests round-to-nearest for conversions to fp16 where needed |
| Sampling | `VK_EXT_filter_cubic` | Hardware cubic filtering on request |
| Tile memory | `VK_QCOM_tile_memory_heap` | Allocating maps on chip |
| Measurements | Pipeline executable properties and shader clocks | Compiler statistics and the `clock` kernel |

The fp16 matrix shapes in `steps.h` are 64 x 64, 16 x 8, 16 x 16, 8 x 8 and 8 x 16, all with K = 16.
The 16 x 8 path also needs K = 8 for short channel counts and 16 x 16 x 16 for the encoder.

# Measured

How long whole frames take, on every device and beside other engines, is in [numbers.md](numbers.md). Here is why.

## When tiling pays for its stores

A pixel needs four bilinear samples from each of two coefficient images. Neighbouring pixels reuse the same rows.
[Intel's manual for an older generation](https://cdrdv2-public.intel.com/685886/intel-gfx-prm-osrc-skl-vol05-memory-views.pdf) calls linear images the slowest for the sampler, as pixels above each other do not share a cache line.
A [Tile4 block](https://docs.mesa3d.org/isl/tiling.html) groups short pieces of adjacent rows together.
[The address bits](https://gitlab.freedesktop.org/mesa/mesa/-/blob/main/src/intel/isl/isl.c#L855) put four 16-byte pieces in 64 bytes.
This illustrates the locality. Vulkan leaves the exact layout to the driver.

Each thread reads one RGBA16F image for four output pixels with small displacements. Rates are in billions of bilinear samples per second.
The Arc used unnormalized coordinates with performance queries, the Quadro normalized coordinates with timestamps alone.

| GPU | Image | Rows | Tiled |
|---|---|---:|---:|
| Arc 140V | 64 × 64 | 100.2 | 100.1 |
| Arc 140V | 512 × 512 | 30.1 | 100.2 |
| Arc 140V | 3840 × 2160 | 9.0 | 45.7 |
| Quadro RTX 6000 | 3840 × 2160 | 126.1 | 125.7 |

On [Xe2](https://cdrdv2-public.intel.com/824434/2024_Intel_Tech%20Tour%20TW_Xe2%20and%20Lunar%20Lakes%20GPU.pdf)
under Windows 11 (32.0.101.9033) the cost appears when the sampler refills its cache.
At 512 × 512 over 99.9% of those reads hit L3. Rows need 0.192 L3 reads per sample against 0.056.
At 4K the sampler also gets fewer requests through per second. Replaying the 480-4 output gave 13.5 million sampler cache misses either way.
Rows issued 21.0 million L3 reads at 2.25 billion per second, tiles 13.3 million at 7.01 billion per second.
The number of bytes read from memory differed by only 8%. Changing the row pitch moved the time from 9.33 to 6.07 ms at best. Tiles took 1.83 to 1.93 ms.
The counters leave open how the sampler combines requests and which banks they reach.

For 4K the two frames need 66.36 million coefficient samples. A separate run without counters gave 9.51 and 42.48 billion per second on the Arc.
That gives 6.98 and 1.56 ms for those samples alone. The whole output took 7.33 and 1.76 ms with plain convolutions.
The Quadro took 0.720 and 0.718 ms. The 780M took 3.31 and 3.14 ms, the Adreno 840 on a cold start 3.76 and 3.22 ms.

Dense sampling can benefit from tiling. Whether it saves time depends on how much more it costs to produce the image.
Rows let the coefficient kernel write four adjacent texels in one store for luma and for paired chroma. A tiled image takes one store per texel.
Sparse reads have a different cost.
At 1080p 720-5, tiling just the luma and encoder features took the block inputs from 0.75 to 0.36 ms on the Arc
and from 0.094 to 0.103 ms on the Quadro. These times exclude the cost of producing the maps.

## Right numbers

- `tests/test_engine.py` runs the kernels on lavapipe (Mesa's Vulkan on the CPU) with the matrix step and the filters written out. No phone or GPU.
- Other clips on the phone, output frame at B4 / B3 in dB: parkour 1080p 57.9 / 58.4, frame step 4 48.2 / 48.4, bmx-bumps step 4 48.6 / 47.4,
  720p t = 0.2 61.1 / 61.0, E1 with random weights 55.2 / 57.6. The CUDA and HIP kernels lose the same 10 dB on the clips with large motion.
- NVIDIA's driver cuts off values that become fp16 unless the kernel declares `RoundingModeRTE` (`adapted` in `vulkan.cpp`). On a Quadro RTX 6000 (550.120), pictures with much grain, computed samples: 56 dB
  without, 62 dB with it, as on Mesa's Vulkan. The declaration costs less than 1% of a frame.
- NVIDIA's sampler has 8 fraction bits in the place and in the weights of the four texels (`tests/sampler.py`).
- Run `bench` once on every new GPU and driver, it compares every output frame: 60 dB and more are right. On a Quadro RTX 6000 driver 550.120 multiplied fp16 pairs from uniform buffers wrongly, 40 dB, which looks
  right at first sight. The kernels per pixel sum up in fp32 on NVIDIA since then (`FP32` in `common.slang`).
- What remains are fp16 sums (this matrix step has no fp32 ones) and the 8-bit weights of the sampler: computed samples (define `EXACT`) give 63-66 dB.

## Is the picture right?

A driver that computes wrongly reports nothing. So `rife_open` computes the test pictures in the model file (640 x 360) when a model is new to a GPU, its driver or this version of the library (`src/checked.cpp`):

1. The kernels are tried in this order, as far as the driver has what they need: with matrix units, `plain` in fp16, then `plain fp32`. The first choice runs with the DSP first where available ([hexagon.md](hexagon.md)).
   At least 50 dB at every tested exit: right, used and remembered. A wrong picture, an error of the driver (also a GPU that it has reset), or two programs that ended meanwhile: the next ones, until driver or library change, and every `rife_open` says why on the standard error.
2. Before each check a line says that it has begun. Where the next start finds it without an end, and no program that still computes, the driver or the program has crashed, or a person has ended it: hence the second try. Such ends count for
   every model. A program that exits in the ordinary way takes its line back.
3. None right: `RIFE_WRONG_PICTURE`, now and at every later start, until driver, library or model change. If nobody has named this GPU, the program, the plugin for VapourSynth and the Python package take the processor instead and say so ([cpu.md](cpu.md)). Else the program says `wrong_picture`; in playback the plugin returns the film as it is, and so does our mpv.
4. Errors with every kind of kernels, such as no memory left, are reported and not remembered.
5. While another process computes a picture on this GPU the next one waits for it. After 20 s it takes what is left without the kernels that seem to hang there; the last ones it tries all the same.

`rife` lets a process of its own compute it, `rife device.try` (`rife_try_kernels`), so that a crash does not hit a film; that process ends after 120 s whatever the driver does. In somebody else's program the library does it in `rife_open`: a crash takes that
program down, at most twice for each kind of kernels.

The library owns the file, `checks-<UUID of the GPU>.txt` beside the compiled kernels (`rife_options.cache`), so that all programs of a user share it; delete it to check again. Lines are only added. Without a folder to
write to the result holds for the process, and a crash cannot be remembered. `rife_checks` and `device.describe` return what is known.

If the best level is wrong and the model file has `rife.check_stages`, the maps on the way to it are read back and compared: the first one under 25 dB is where to look. Right kernels have 33 to 73 dB there (Quadro RTX 6000, Mesa's
Vulkan). The lowest PSNR across the tested levels decides. Levels with the same network size and last block at 640 x 360 share a picture. Models without `rife.check_levels` check only the best level. Run `python tools/check.py MODEL.gguf` to add the other pictures. The check uses 8-bit YUV and the model’s default arithmetic.

Cost with one test picture on a Quadro RTX 6000, 1080p, from `rife_open` until the best level is ready, mean of three: 728 ms with an empty cache without the check, 1077 with it; 444 instead of 220 ms where the kernels are there and only the result is
new; nothing afterwards. `rife_open` itself takes 775 instead of 80 ms that once. Matrix kernels that are wrong, then plain ones: 1.7 s, start of the program included.

Known reports about matrix units, of other programs:

- Intel: they hang the GPU on [Arrow Lake](https://gitlab.freedesktop.org/mesa/mesa/-/issues/17587) (open, December 2026) and [Meteor Lake](https://gitlab.freedesktop.org/mesa/mesa/-/issues/10376) (2024) with Mesa. For Windows
  llama.cpp leaves those of Arc A off, [because its tests fail](https://github.com/ggml-org/llama.cpp/blob/master/ggml/src/ggml-vulkan/ggml-vulkan.cpp).
- RDNA 4: AMD's compiler for Windows [ends the program](https://github.com/ggml-org/llama.cpp/issues/32447) with some shaders of llama.cpp, repaired in [Adrenalin 26.12.1](https://github.com/ggml-org/llama.cpp/pull/35074). A
  [timeout of the GPU](https://gitlab.freedesktop.org/mesa/mesa/-/issues/15389) was in a release candidate of Mesa 26.1.

A GPU that hangs is reset by the system: Windows does so after [2 seconds](https://learn.microsoft.com/windows-hardware/drivers/display/timeout-detection-and-recovery), Linux
[for AMD too](https://docs.kernel.org/gpu/amdgpu/module-parameters.html). Vulkan then returns `VK_ERROR_DEVICE_LOST`, an error like any other. Other programs may lose their work on the GPU.

## The first start

The driver compiles 40 to 100 kernels when the GPU, the driver or the kind of video is new. The pipeline cache reduces the cost of later starts.

- **Order** (`src/engine/vulkan/compiler.h`). A launch gets its layouts at once and waits for its pipeline only when it is recorded. The kernels of the level that is asked for are compiled side by side, those of the faster
  ones, to which a preset may fall back, behind them on one thread of low priority. Levels that nobody asks for are not compiled; whatever a frame waits for moves to the front. Playback goes on with its own frames until its level is ready (`rife_pick_level` says -1).
- **Threads**: half of the processors, at most 4. On a Quadro RTX 6000 the 41 kernels of two levels take 3.8, 2.5, 1.7 and 1.7 s with 1, 2, 4 and 8 threads, without matrix steps 4.9, 2.3, 1.4 and 1.3 s.
- **One cache for all threads.** Threads create pipelines in parallel. Reading or merging the same cache waits for exclusive access.
  [Intel's Windows driver can crash](https://www.intel.com/content/www/us/en/support/articles/000103625/graphics.html) if `vkGetPipelineCacheData` overlaps `vkCreateComputePipelines`.
  The compiler saves the cache between batches and every 5 s, including what another program has saved meanwhile. File I/O leaves other threads free to compile.
- **Push constants: 128 bytes at most, forced by drivers.** Vulkan guarantees no more. A convolution once took 192, and drivers that stop at 128, such as Samsung's, refused the engine. CUDA has a limit of the same kind
  ([cuda.md](cuda.md#how-it-is-built)).
- **Coefficient images.** The pipeline file also holds the two layout choices. The loader removes this footer before handing the bytes to Vulkan.
  A change of device UUID, pipeline cache UUID or driver version invalidates the choices. A cache without a footer can still supply the kernels.
  With no writable cache the process keeps the measurements in memory.
- **How far it is.** `rife_level_kernels` counts the kernels of a level that are done, `rife_level_kernels(NULL, ...)` those of the test picture. RIFE Kit shows them on its page "This device".
- **Closing.** Nothing stops a driver that compiles. `rife_close` returns at once, and the exit of the process waits for the kernels in work: a driver whose libraries are unloaded under its threads crashes.

First new frame of a film with an empty cache, best level, from `rife_open` on; driver 550.120 with its own cache off (`__GL_SHADER_DISK_CACHE=0`):

| Quadro RTX 6000 | first new frame | all levels ready |
|---|---|---|
| 1920x1080, 5 levels | 0.9 s | 2.7 s |
| 3840x2160, 3 levels | 0.8 s | 1.7 s |

While the first level is compiled the process uses 3.2 processors, afterwards 1.1. Mesa's driver for the processor compiles a kernel only when it first runs: 30 s (640x360, 4 threads), without matrix steps 35. After the speed test of RIFE Kit a first film needs 0.25 to 0.55 s, whatever its shape; one with 10 bits has a few kernels of its own.

### On an Adreno

OnePlus 15 (Adreno 840), 1080p, a program in the shell, from the start of the library to the first new frame with an empty cache, 2026-12-29: 2.3 s; with `realtime` a level is
ready after 2.1 s. Later starts take 0.2 s. Without the first three of these points it is 24 s, nearly all of it for the kernels with matrix steps; each of the others takes 7 to 180 ms.

- **Memory.** Android gives memory that a program frees back to the system at once, unless the program is an app. Qualcomm's compiler frees and allocates without end: 6.6 million page faults and 8.2 s for one kernel, 0.9 s when the
  allocator keeps freed memory for a while (`mallopt(M_DECAY_TIME, 1)`, what every app has). The library sets it when it opens a GPU, for programs in the shell and those that an app starts.
  On Android 9 and later, once the network and model have been destroyed, `rife_close` asks the process allocator to release unused pages with `M_PURGE` on Android 9–13 and `M_PURGE_ALL` from Android 14. The latter also scans free pages skipped by a normal purge.
  The driver and allocator can keep some memory across opens.
- **Fewer steps in the code.** The compiler needs 0.3 s for each matrix step that stands in a kernel, so a loop over pairs of steps has no second loop for the odd one (`conv.slang`).
- **No kernel twice.** A constant that `conv_partial` does not read made three pipelines of one. `test_a_first_start_compiles_few_kernels` counts them.
- **More threads** do not help with these kernels: eight of them took 2.7, 2.2, 2.2 and 2.9 s on 1, 2, 3 and 4 threads. `VK_PIPELINE_CREATE_DISABLE_OPTIMIZATION_BIT` changes nothing.
- **Tried and dropped**: the first frame from partial sums, with one simple kernel for all layers, while the usual kernels are compiled behind it. The first new frame came after 1.0 s, but a level for playback only after
  2.8 to 3.5 s, and it took 80 more lines.

## Why Vulkan, and what the hardware does

`probe` at 1200 MHz; OpenCL on this driver (0842.21) has no matrix extension, nor the loads into constant registers of newer drivers.

| | measured | |
|---|---|---|
| fp16 / fp32 multiply-add | 7.2 / 3.7 TFLOPS | groups of one 64-lane wave get half of that: waves run in pairs |
| 64 x 64 x 16 matrix step | 5.3-6.2 TFLOPS on registers, 4.3-4.9 with loads | compiled to packed multiply-adds on the ordinary units, there is no matrix hardware |
| memory | read 102 GB/s, write 69, copy 77 | 1 MB cache: read 520-860 GB/s |
| on-chip memory, 14.9 MB | read 446 GB/s, write 200 | reading it as an image is slower than an image in DRAM |
| bilinear samples | 103 G/s RGBA8, 70 G/s RGBA16F | a warp in one instruction |
| Catmull-Rom samples | 29 G/s | `VK_EXT_filter_cubic`: 0.14 ms for both warps of a 1080p output |
| launch and barrier | 0.8 us | 86 to 295 launches per frame at 720p |

- **Constant registers decide the small convolutions.** 24 channels fill a third of a matrix step. Plain arithmetic with the filter in the constant registers
  reaches 4.2 TFLOPS and wastes nothing. About 450 vec4 fit, so a layer is split into launches of 8 output channels.
- **Images in the driver's tiling are read from memory in large blocks**: a sample every 8 texels costs as much as every texel. The block inputs do that, so features and
  flow maps are linear images: block 1 and 2 inputs take 0.36 instead of 0.69 ms at 720p, and 0.29 with the four samples of an image in a row.
- **Few waves.** Block 0 has 60 pixels at 720p, 3 waves for 12 compute units. Its matrix steps are split over 48 waves and added up in a second launch: 0.20 instead of
  0.75 ms for the eight ResConvs. Shorter fp16 sums also gain 1 dB.
- On-chip memory pays for maps that are written once and exceed the cache: conv maps of block 3, the partial sums, flow and mask of block 4.

## What differs from the 780M kernels

- Every warp is a sampler instruction; no tap is loaded by hand.
- Block 4 input: a lane owns 2 x 2 frame pixels and computes what they add to the four outputs that see them; three partial sums go through group memory. Computing the nine
  taps per output pixel instead takes 2.4 ms, this 0.87.
- Conv maps have zero margins, so 64 consecutive pixels are one matrix load for every tap; stride-2 inputs are split by the parity of row and column.
- Launches that read the same map go strip by strip, without barriers between them.

Tried and dropped: Winograd F(2x2, 3x3) for 16 and 24 channels (1.6-2.2 times slower: 16 inputs per lane leave registers for one or two waves), the same on matrix steps
(the compiler runs out of registers), maps of the full-resolution block on chip as images, swapping pixels between lanes for denser samples.

Driver traps: matrix kernels that went through `spirv-opt` crash its compiler, matrix loads across a loop iteration fail, fp16 members of uniform buffers are read wrongly
without an error, on-chip images need the size and alignment of `VkTileMemoryRequirementsQCOM`. On NVIDIA's Ada (L40S) and Hopper (H100), driver 580.196.11,
an image over the memory of a buffer must not be cleared as an image ("Images over the memory of a buffer"), and needs `VK_IMAGE_USAGE_STORAGE_BIT` even if it is only sampled, else the samples are wrong.

Kernels are compiled with `-O0`, for all GPUs. Slang's `-O2` (which runs `spirv-opt`) changes the time of a frame by less than 1% on a Quadro RTX 6000 and at 720 lines on a Radeon 780M, and that of compiling by less than 5%.
The kernels would be a quarter smaller. 2026-12-27.

They lie in the library compressed together, by CMake with xz (`cmake/pack_kernels.cmake`), as most of them are variants of a few: 4.7 MB become 0.5, and a kernel more costs 1 to 6 KB. So there is no option to leave some out: without all
those that only GPUs of AMD, Intel and NVIDIA run, and the ones for 8 bits, a library for phones would be 0.3 MB smaller. `unpack.cpp` reads them
when a GPU is opened, on a thread beside the start of the driver: 50 to 75 ms on a Xeon Gold 5218, once per process, and 4.5 MB of memory. The first new frame comes as early as before (0.39 s from the start of the library on a Quadro
RTX 6000 with compiled kernels, 10 starts of each in turn). 2026-12-29.

## Under permanent load

A OnePlus 15 on the charger, the whole network at 1080p without a pause, takes 1.4 times as long after two minutes:

- After 30 s the GPU itself is at 104 C and its clock falls; then OxygenOS caps the clock by the temperature of the shell, 824 MHz at about 43 C, 725 at 47. The caps
  hold until the shell is below about 41 C, one and a half minutes after the load in this case; then it is 1200 MHz again.
- On the first evening the phone was at 23 C and still capped at 725 MHz, after 11 days without a restart. A restart removed it. `bench` prints the clock with every
  measurement for this reason (the shell may not read the kernel's counter).
- The modes of `phone.sh` change none of this: neither OxygenOS' high performance mode nor Android's fixed performance mode with the thermal status held at 0.

## Networks that move less memory

A new frame waits for memory more than for arithmetic, so the bundled model has features with half the width and height of the picture, and its block 4 computes on a quarter of it (`rife.feature_stride` 2, `rife.block.image_stem`, `rife.block.output_stride` 4 in
[model_file.md](model_file.md)). At 1080p 100 MB go through memory for one new frame at 720-4, 181 at 720-5 and 348 at 1080-5 (`bench/budget.py` for the 780M's cache). With features of full size it would be 123, 250 and 503, and at 720-5 a fifth more time.

A network with `rife.area_inputs` reads means over the pixels of a block's grid. `average.slang` makes them once per new frame, for all grids at once, in one launch for the luma
and one for the features, and they stay with the frame: 0.8 bytes per pixel of the network's picture. A block then takes one sample of each map instead of four (`input.slang`, `AREA`). It also stores the
enlarged flow that it has read; the next block and the output add the block's own flow to that, so no convolution had to change, and they sample two maps instead of up to four.

- Up to a fifth less memory gives only 1 to 2.5% less time on a Quadro RTX 6000 (2026-12-24, the same weights both ways): this card uses 13 to 19% of its memory bandwidth and 3 to 13% of its matrix arithmetic for a frame.
- The means come behind the encoder. Beside it, without a barrier, the launch for the luma makes the encoder 22 to 27% slower.
- In plain arithmetic the sums of `encoder.1` have fp32 for these networks: with fp16 a 4K film came to 59.3 dB.

## Between the memory of the computer and the GPU

The times of the Python package are in [numbers.md](numbers.md#in-use-ms). What a call takes beside the engine, on a Quadro RTX 6000 (PCIe 3.0 x16) beside a Xeon Gold 5218, for a 1080p picture of 24.9 MB in floating point or 6.2 MB in bytes, ms.
All of it runs through the processor: beside other work on half of its threads the same calls took up to five times as long.

| | float32 | 8 bits | limit |
|---|---:|---:|---|
| the caller's picture into memory from which the GPU takes it | 0.6 | 0.1 | memory of the computer, 8 threads, awake |
| over PCIe, in each direction | 1.0 | 0.5 | 12 to 13 GB/s |
| the new frame into the caller's memory | 0.6 | 0.1 | as above |
| the commands of a call | 0.5 | 0.5 | about 80 launches, one thread |
| memory new to the process | 2 | | page faults of the system, and as much again when it is given back |

- `rife_prepare` (in Python `Interpolator.picture`) copies a frame once, into the memory from which it goes to the GPU, which starts on it at once; the caller waits for the copy alone.
- NVIDIA's cards have queues that only copy. The way in, the way out and the network then run at the same time, and with several calls at a time only the longest of the three counts.
- One thread copies 5 GB/s: 4.6 ms for a picture in floating point. `src/engine/copies.h` shares the rows among up to 8 threads; more gain nothing.
- Floating point goes over PCIe as the 16 bits that the engine computes with, half as much. The processor converts while it copies. Samples are the nearest of the 65536 codes on every GPU. NVIDIA's
  takes the one below for 3% of random samples when it writes them into an image, which changes a noisy picture by up to 0.0012 of the range, as the network amplifies a change of one code.
- Huge pages (`madvise`) for the output save a third of the page faults where memory is free, and take over a second per picture where it is not. Not used.

On a Radeon 780M, whose memory is that of the processor, copies matter less than its clock. With pauses the same GPU takes longer for the same work: at 720-4 a new frame takes 5.2 ms of it flat out, at 2.6 GHz, and
10.1 with 30 calls per second. Unpacking, packing and copies are 0.8 and 1.1 of that. The kernels that calculate most take three times as long, those that wait for memory 1.0 to 1.4 times, so it is the core clock, which falls in the pauses. A Quadro RTX 6000
does the same: 2.1 and 5.4 ms.

## Beside other engines on one card

The table is in [numbers.md](numbers.md#beside-other-engines-ms).

- The models for ncnn, ONNX Runtime and TensorRT are our own conversions: steps that belong together are merged, and pictures are sampled only where a block looks. ncnn has no Vulkan layer that samples pictures, so it got one of ours.
- PyTorch runs the released code in the way of its option `--fp16`. That and TensorRT's own choice of fp16 round the positions of the samples: 45 dB to fp32. With positions in fp32, 75 dB and more, they take 23.3 and 7.67 ms.
  TensorRT 11.5 needs 10.2 ms here. The others: ncnn 70 dB, ONNX Runtime 79, rife.cpp 65 and more.
- ncnn takes 19.2 ms with its default settings and 14.0 without Winograd's convolutions: with them it submits pieces of the work and waits whenever enough is pending, and 18 of the 19 ms pass before the last submission.
- rife.cpp runs the original weights with `--off all` and the bilinear filter, as the original samples. It gets 8 bits per sample and converts them, the others get fp16.
- The driver runs the memory at 6.5 GHz for programs with CUDA and at 7 GHz for those with Vulkan.

## Images over the memory of a buffer

The maps that kernels write through a buffer and read as an image over the same memory (`Vulkan::images`) are zeroed through the buffer, never with `vkCmdClearColorImage`. After such a clear an L40S shows the image as
cleared, whatever is written through the buffer: nearly every map is zero when it is read, and the picture plain grey. On an H100 most such images differ from their buffers too, in half to three quarters of
the texels (driver 580.196.11). On both, leaving out the clear cures it, and barriers, another queue or an allocation of its own do not.

On Adreno 730, a compute memory barrier after every dispatch passed the fixed-input benchmark with uploads and downloads in separate submissions.
The library also copies the planes in the command buffer that computes the frame. With the same compute barriers, some 720-line outputs were damaged,
including a frame on the GPU after the DSP stopped. On non-discrete GPUs the plain path now orders all memory accesses across dispatches and copies,
including the setup of images. A replacement engine records its own commands with the same dependencies.
Matrix kernels and discrete GPUs keep the overlap between independent dispatches. Timestamps group independent launches together in both cases.

## Without a matrix unit

Older NVIDIA and AMD GPUs, Intel, later browsers and Metal: `plain.slang`. Tesla V100 (Volta, 2017, driver 580.196.11), 1080p, `bench --levels` with the half-size features of above, 1200 frames per level, ms:

| one new frame | mean | P90 | P95 | P99 | max | memory | arithmetic |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 360-4 | 0.90 | 0.91 | 0.91 | 0.92 | 0.92 |  |  |
| 480-4 | 1.00 | 1.00 | 1.01 | 1.01 | 1.04 | 9% | 18% |
| 720-4 | 1.19 | 1.21 | 1.21 | 1.22 | 1.22 | 10% | 32% |
| 720-5 | 1.65 | 1.70 | 1.70 | 1.71 | 1.72 | 10% | 46% |
| 1080-5 | 2.74 | 2.80 | 2.80 | 2.81 | 2.82 | 15% | 63% |

Shares: of 900 GB/s and of the 28.3 TFLOPS that its 80 processors have in fp16. With its matrix steps left out (`bench --plain`), 720-4 / 720-5: Adreno 840 5.5 / 7.6 (with them 4.2 / 6.2), NVIDIA A40 0.94 / 1.32
(0.74 / 1.10), Quadro RTX 6000 1.08 / 1.52 (0.88 / 1.42).

- **Tiles of registers.** If a lane computed all outputs of one pixel, block 0 would have 60 lanes for a GPU that holds 160,000, each with 108 loads one after the other, and load every value of a filter for a single
  multiply-add. A lane computes 4 pixels times 8 channels, so a value of the map serves 8 sums and one of the filter 4 (the register tiles of [CLBlast](https://github.com/CNugteren/CLBlast)'s matrix
  product); up to 32 lanes share a sum and add up in group memory; and a load takes 16 bytes. That makes the ResConvs of block 0 eight times as fast, those of block 3 four times.
- **Pointers.** NVIDIA's driver checks the bounds of a bound buffer in the code of the kernel, ten instructions per load. Through buffer addresses there are none: 8% of a frame.
  Adreno and AMD keep bound buffers. On a Radeon 780M pointers make the ResConvs of blocks 0 to 2 up to 28% slower and layers of the encoder up to 19% faster, whole frames take the same time or up to 4% more. The images and
  constant registers of Adreno take 10 to 22% more there.
- **Arm: through the texture unit.** Per clock a core of a Mali loads 16 bytes of a buffer, for one lane, and several texels of 16 bytes. So `plain.slang` reads maps and filters there through images over the same buffers (`TEXELS`,
  `Device::texels`), a new frame takes a seventh to a twentieth of the time (docs/android.md). Its lanes share a sum only where a layer has too few of them for the cores: another wave computes while one waits. With 8 rows per lane each texel serves twice as many
  sums, but the registers do not suffice on the older cores (G57: 12 instead of 35 billion multiply-adds per second in the ResConvs of block 3).
  A linear image needs two rows: of one with a single row Arm's drivers give a wrong pitch. On a Quadro RTX 6000 images take 1.3 to 1.5 times as long as pointers.
- **A loop that AMD's compiler left.** In networks with means as inputs `encoder.1` has sums in fp32 (`plain_lrelu_wide`). If the driver is asked to unroll its loops it leaves one, and the kernel chooses the values of the map
  by comparing indices, with 1880 `v_cndmask_b16`: 2.99 instead of 0.43 ms at 720 lines. So Slang unrolls them (`CONSTANT_FILTER` in `kernels.txt`). The other plain kernels gain nothing from that.
- **How near it is.** Block 4 multiplies at 27 of 28.3 TFLOPS. The ResConvs of block 0 need 17 us each and would need 2 for the arithmetic: a launch with its barrier takes 1.6, the rest is waiting for loads and
  for the sums of others. Small kernels in CUDA on the same card end at 10. Reading the filter of the next layer ahead saves 2.5% of a frame, which is not in.

The plain kernels on a Radeon 780M, driver 26.12.1 on Windows, 2026-12-26, 1080p, 2.7 GHz, a network with means as inputs and 4 ResConvs in block 4, not the bundled one: one new frame, `bench --plain --levels`, 200 frames each, ms, mean / P90 / P95 / P99 / max:

| | |
| --- | ---: |
| 360-4 | 1.93 / 2.00 / 2.01 / 2.03 / 2.08 |
| 480-4 | 2.63 / 2.80 / 2.93 / 3.09 / 4.42 |
| 720-4 | 4.16 / 4.31 / 4.38 / 4.55 / 4.55 |
| 720-5 | 5.64 / 5.84 / 5.88 / 5.95 / 6.07 |
| 1080-5 | 11.07 / 11.47 / 11.64 / 11.84 / 11.90 |

The pictures are the same, 64.9 dB and more to PyTorch at 720 and all lines. With matrix steps 720-4 takes 3.0 ms and 720-5 4.3. On a Quadro RTX 6000 the plain kernels take 1.2 to 1.5 times as long as those with matrix steps (next table and "Matrix steps as NVIDIA's lanes hold them").

### On a Mac, through MoltenVK

How to use it, and its times beside Metal: [metal.md](metal.md#vulkan-on-a-mac). MoltenVK's translation leaves out that a loop should be unrolled, and Apple's compiler then keeps the arrays of a kernel in memory: the convolutions took 5 to 30 times as long until Slang wrote their loops out (`CONSTANT_FILTER`).
On a Radeon 780M that changes nothing. Tried and dropped: matrix steps of 8 x 8 x 8 with [MoltenVK's pull request 2753](https://github.com/KhronosGroup/MoltenVK/pull/2753), 1.3 to 2 times as long as the plain kernels.

### Without fp16 arithmetic

A driver without `shaderFloat16` gets the plain kernels compiled with `NO_FP16`, as browsers do (`ALSO_FP32` in `kernels.txt`): values stay fp16 in memory, registers and group memory hold fp32. Memory traffic is therefore the same.
A tile in group memory takes twice the bytes, so the ResConvs of block 4 have smaller tiles and compute 1.8 times as many products.

Quadro RTX 6000, driver 550.120, 2026-12-26, plain kernels, 1080p, one new frame, both in turn, 2 x 100 frames, ms, mean / P95 / P99:

| | fp16 | fp32 |
|---|---:|---:|
| 360-4 | 0.66 / 0.66 / 0.67 | 0.74 / 0.74 / 0.74 |
| 480-4 | 0.78 / 0.79 / 0.79 | 0.92 / 0.93 / 0.93 |
| 720-4 | 1.12 / 1.15 / 1.16 | 1.30 / 1.34 / 1.34 |
| 720-5 | 1.40 / 1.44 / 1.44 | 1.73 / 1.75 / 1.76 |
| 1080-5 | 2.66 / 2.73 / 2.74 | 3.24 / 3.32 / 3.33 |

At 720-5, a frame uses 11% of the memory's bandwidth and 7% of the arithmetic, with fp16 13% and 8%: as above, most of the time is waiting for loads and for the sums of others. Of the 0.32 ms more, the ResConvs of block 4
take 0.12. A Radeon 780M (driver 26.12.1, Windows) needs 6 to 11% more than with fp16: 2.07 instead of 1.93 ms at 360-4, 6.06 instead of 5.59 at 720-5.

Against PyTorch the fp32 kernels had 61.7 dB and more on the Quadro, 1080p and 4K, 8 and 10 bits, with fp16 60.0 and more. `RIFE_LACKS=shaderFloat16` hides the feature in a build with `-DCMAKE_CXX_FLAGS=-DRIFE_FAULTS`; the names of
other features and of extensions work too, and `RIFE_VULKAN=1.1` makes the driver one of that version.

## Two other methods beside the network

To compare the network with, on the same frames. `RIFE_OPPONENTS` builds them, `rife_interpolate_beside` runs them
(`opponents.cpp`, `shaders/opponents`). They read the pictures, the pyramid and the B-spline coefficients that the engine has anyway, and only the wanted part and 128 pixels around it are computed.

- **DIS**: optical flow of [Kroeger et al. 2016](https://arxiv.org/abs/1603.03590) in both directions with the patches of OpenCV's preset "medium" (8 x 8, one every 3 pixels, finest at half size), followed back
  from the pixel of the new frame, blended by how well both flows agree. OpenCV walks through the patches, each takes the vector of the one before; here all patches take a step at once and look at neighbours
  4, 2 and 1 patches away. Three long steps of the descent instead of twice 12 short ones. The variational refinement runs in tiles of 40 x 40 pixels with 4 around them, inside a group's memory, 3 x 3
  sweeps instead of 5 x 5.
- **MEMC**: motion compensation in blocks of 8 x 8 as papers and patents about TV chips describe it; the kernels name them. Every vector is tried at 1 / 8 of the size, then a recursive search at 1 / 4 and
  1 / 2 whose blocks take their steps at once; covered blocks get the background; overlapping blocks, median against mistakes. No TV maker's product.

LPIPS (AlexNet), lower is better, beside the same methods on the processor (DIS: OpenCV; MEMC: our own program), which need 550 to 700 ms per new frame at 1080p:

| | 432 pairs of films, 1080p | 852 pairs of 24 to 60 fps |
|---|---:|---:|
| DIS here / OpenCV | 0.0722 / 0.0757 | 0.0430 / 0.0439 |
| MEMC here / processor | 0.0936 / 0.0972 | 0.0511 / 0.0514 |

The vectors that land on a block of the new frame arrive in another order every time, so `memc_land.slang` keeps them sorted: unsorted, blocks of the picture change from run to run, by up to 168 grey levels in a film. The sorted lists cost 0.03 ms on the Quadro.

The vectors are not the same as there: half of those of DIS lie within a pixel of OpenCV's.

Time between two frames of a 24 fps film at 1080p, for two new frames at 60 fps, right half, 1000 intervals (`bench --beside`), ms:

| Quadro RTX 6000 | mean | P90 | P95 | P99 | max |
|---|---:|---:|---:|---:|---:|
| DIS | 1.31 | 1.32 | 1.32 | 1.32 | 1.32 |
| MEMC | 1.79 | 1.81 | 1.82 | 1.83 | 1.83 |

Counted by hand, roughly, for DIS / MEMC: 30 / 25 MB through memory and 2.0 / 1.5 GFLOP with 75 / 150 M samples, so 4 / 2% of the bandwidth that `probe` reaches
and 10 / 6% of the arithmetic of the Quadro. What limits them is waiting: samples and group memory inside a kernel, and the many short launches one after the other at the coarse sizes, a quarter of the time of DIS.

## How small layers fill a large GPU

A wave loads for a step, waits, and multiplies. Blocks 0 to 3 have 60 to 4000 tiles where an A40 has room for 2688 waves, so most of the card waits with them. Three things make the work of
a tile shorter: up to 8 waves of a group share its steps and add up in group memory; each takes every 8th step, so that they load different parts of the map at the same moment; a wave
issues the loads of two steps together. How many waves share a tile follows from the steps and tiles of a layer and the size of the GPU (`Network::conv`); `rife device.tune` looks for better ones on the GPU itself ("Tuning").

On an A40 this takes 7 to 23% off a frame, most at 360 lines. A Quadro RTX 6000 (Turing) gains 5% at 360 lines, 1% at 480 and nothing above: there, layers that already have 1.25 waves per `Device::busy` get slower when waves share tiles, so
only smaller ones share on GPUs of that size. The 64-wide kernels of Adreno are not concerned.

### Large layers on NVIDIA: through group memory

On a Quadro RTX 6000 the ResConvs of blocks 2 and 3 used 78 to 95% of what its cache delivers and 9 to 13% of its matrix arithmetic: every wave loaded its part of the map again for every tap, and 256 bytes of filter for 16 pixels only.
In `conv_shared.slang` a group copies the window that its two or four rows of 16 pixels see into its own memory, which delivers 8.4 TB/s instead of 2.3, and each part of the filter serves up to four rows. The idea is NeonRIFE's (NOTICE).
With pictures in RGB, the group computes that window itself for the first convolution of a block, the warped pictures and features: at full resolution, where that convolution then uses matrix steps instead of plain arithmetic, and in the blocks above it, where no input map is written and read again (`CELLS`, the taps of `taps.slang`). All tiles of output channels belong to one group, else the window is computed once for each of them (block 1 took 138 instead of 69 us with two).

The three blocks above full resolution, Quadro RTX 6000, 2026-12-31, input and first convolution as two kernels and as one, us: block 1 77 -> 69, block 2 157 -> 128, block 3 283 -> 188 (CUDA: 76 -> 76, 184 -> 145, 304 -> 202).

| us, Vulkan, 2026-12-30 | Quadro RTX 6000, `conv.slang` | `conv_shared.slang` | A40, `conv.slang` | `conv_shared.slang` |
|---|---:|---:|---:|---:|
| 8 ResConvs, 96 channels, 68 x 120 | 363 | 229 | 317 | 200 |
| 8 ResConvs, 64 channels, 136 x 240 | 545 | 372 | 530 | 257 |
| 8 ResConvs, 24 channels, 272 x 480 | 378 | 322 | 322 | 256 |
| `last` of 64 channels, 136 x 240 | 164 | 97 | 173 | 72 |
| `last` of 24 channels, 272 x 480 | 212 | 76 | 218 | 65 |
| input and first convolution, 1088 x 1920, RGB | 554 | 340 | 401 | 230 |

Whole frames at 1080p in 4:2:0 on an A40 take 23% less with the original weights and 11% less with 1080-5, on an L40S 21 and 13%. At 360 lines nothing changes, and no level got slower.

- A frame at 720-5 used 55% of the cache's bandwidth and now 25%, that of all lines 68 and 30%; memory (21 and 31%) and arithmetic (13 and 17%) stay as they were.
- Smaller layers stay with `conv.slang`: below two to five tiles of 16 pixels and 8 channels per `Device::busy`, by the number of channels (ten for a `last`), this way takes up to 2.2 times as long, because too few groups are left for the card.
- What NVIDIA's compiler needs: the copy loads everything before it stores the first value (58 -> 47 us for one ResConv), no load stands behind a condition, and the lanes fill the matrices themselves, as the driver takes them from group memory value by value.
- For steps of 16 x 8 on 32 lanes, which are NVIDIA's. The GPU says which places of the filter and of the inputs its lanes hold (`places.slang`), and the filter lies in that order: Turing and Ampere differ there.
  If the places are none that the kernel knows, the layers stay with `conv.slang`. A Radeon 780M has steps of 64 x 64 x 16 on 64 lanes and stays there too.

### Why the GPU does not choose by a measurement at every start

A new GPU could time the candidates by itself and keep the fastest, instead of following rules and the number of its vendor. Tried on 2026-12-25 with whole frames in one process: 1080p and 4K, 11 levels, every candidate in turn,
6 times 4 frames, the median; 20 repeats. Another candidate replaces the present choice only if it is 3% faster, as two copies of the same program can differ by almost as much in every repeat.

| | Quadro RTX 6000, 550.120 | A40, 580.196.11 | L40S, 580.196.11 |
|---|---|---|---|
| rules for waves and tiles: gain of the best other one, over all levels | 0 to 1.1% | 0 to 1.4% | 0 to 2.4% |
| loss with the worst one, 2160-5 at 4K | 33% | 34% | 10% |
| plain kernels with bound buffers instead of pointers | 1.8% faster to 4.6% slower | 2 to 6% slower | 2 to 9% slower |
| leaves the present choice, quiet GPU (matrix and plain kernels) | 0 of 440 | 0 of 440 | 0 of 440 |
| the same right after a pause of the GPU, matrix kernels | 39 of 60 | 3 of 30 | 29 of 30 |

- So it finds what the rules say, and errs when the clock is still rising, by up to 4.8% of a frame. One repeat takes 0.06 to 1.5 s; the kernels of four other rules 2.3 s more on the Quadro with an empty cache.
- The driver reports buffer addresses and the shader cores. The engine also asks how the lanes hold a matrix (`filter_rows`).
- **Arithmetic** can be asked with exact values instead of times. On the Quadro 1018 of 1024 sums of fp16 pairs were wrong and 64 of 64 values cut off, as the vendor's number says. With 580.196.11 all are right, at the speed of
  fp32: nothing to gain from a kernel more at every start.
- The best cut for every layer by itself, timed inside of frames, gains more, but compiles 140 to 240 more kernels and errs beside other programs. So a person starts that, once: next section.

FFTW and CLBlast measure too, [FFTW](https://www.fftw.org/doc/Words-of-Wisdom_002dSaving-Plans.html) when a program asks for it, [CLBlast](https://github.com/CNugteren/CLBlast/blob/master/doc/tuning.md) in a tuner run by hand.

### Tuning

`rife device.tune` (`rife_tune`, `src/engine/vulkan/tune.cpp`) looks for the best cut of every layer on the GPU itself, for all levels at 1080p and 4K:

First the tuner times the launches that share a map together, including the first writer and last reader. An encoder can win with images and the last block with buffers.
A GPU with 64 × 64 steps uses plain convolutions for the buffer version of these small layers. The tuner then tries the cuts of the individual convolutions with the chosen maps.
Both passes use the same file and measurements.

1. New frames until the clock has settled. Then every way in turn, there and back, two frames each, 12 to 40 rounds, with a timestamp behind every launch. The present cut is timed twice per round.
2. A layer takes another way only if the first half of the rounds picks it and the second half confirms it: 1% faster in the median, and faster in three of four rounds.
3. Whole frames of both kinds in turn, 1 2 2 1. Where a level is slower, or its picture differs by less than 60 dB, its cuts go and everything is compared again. If no level gains 1%, all stays as it was.
4. If a fifth of the frames of the present kind are more than 5% off their middle, other programs use the GPU: `RIFE_BUSY`, nothing is kept. A program that loads the GPU evenly slows both kinds alike and is not noticed.

The result is `tuned-<UUID of the GPU>.txt` beside the checks. Its header begins with `blocks`, followed by the driver, version and kernels. Older files stored a block index in place of a count and are ignored in full.
`rife_open` reads the cut of every layer by kind, channels and size of its map. The file also records what the levels gain. A film of
another shape takes the cut of the map that is closest in size, up to a quarter larger or smaller, else the rules. Kernels that lose are not saved; those that win are compiled into the cache at the end. The CUDA engine is only
tuned by `bench_cuda --tune`, which keeps nothing.

Work of the GPU per new frame, default and tuned in turn, 500 frames of a film each; five runs gave gains within 0.8 points of each other, or none in all five:

| | 1080p, all levels | 4K, all levels | the tuning takes | dB between both |
|---|---|---|---|---|
| A40 | 1.4 to 8.0% | 1.9 to 4.6% | 26 s | 68 to 74 |
| A40, plain kernels | 0.7 to 13.7% | 0.7 to 5.6% | 29 s | 65 to 72 |
| L40S | 0 to 5.9% | 0 to 7.9% | 24 s | 68 to 74 |
| L40S, plain kernels | 0 to 4.2% | 0 to 4.0% | 29 s | 64 to 74 |
| Quadro RTX 6000 | nothing found | nothing found | 29 s | the same |
| Quadro RTX 6000, plain kernels | 3.3 to 7.5% | 2.2 to 7.1% | 33 to 39 s | 63 to 71 |

The choice is made once for a GPU, its driver and this version, and kept until one of them changes or somebody tunes again. Another cut adds up in fp16 in another order, so the pictures before and after are not the same bytes: the dB
above, and on the Quadro with the plain kernels single samples up to 13 of 255 apart. With the same choice they are the same bytes.

P95 and P99 fall with the mean. A film starts as fast as before, and the cache grows from 2.0 to 2.6 MB on the A40.

## Matrix steps as NVIDIA's lanes hold them

How a step and its filter lie decides how fast a convolution is. One ResConv of block 4
(24 channels, 192 x 336 pixels) alone in a kernel on a Quadro RTX 6000, us, 1000 runs each:

| | us |
|---|---:|
| step 16 x 16 x 16, map in chunks of 16 channels, filter [output][input] | 41.8 |
| all channels of a pixel side by side in the map | 41.6 |
| filter [input][output] | 36.0 |
| and the step 16 x 8 x 16 | 30.2 |
| and 16 x 8 x 8 | 25.0 |
| and residual and output in pairs of fp16 | 23.2 |
| the engine for CUDA, in a frame | 22 |

- **The place of the channels in the map does not matter**, a load of 16 bytes is one piece either way.
- **The order of the filter does.** A lane holds a few values of each matrix, and which ones is the driver's choice (`places.slang` asks). On Turing it holds neighbouring outputs of one input, and a filter
  stored by outputs made it collect them one by one. On A40, L40S and Blackwell it holds neighbouring inputs of one output, and the filter stays as it was: `FILTER_ROWS` in `matrix.slang`.
- **24 channels do not fill 32.** With 16 x 16 x 16 a layer from 24 to 24 channels computes 32 to 32. Smaller steps compute what is asked for, 9 / 16 of it. All these cards gain from that; the next
  section has the rule.
- **The encoder** on Turing fills the registers of its lanes itself, from pairs in group memory, which saves a sixth. Elements of a matrix can be written one by one, so this extension allows it too. On A40 and L40S that is
  12% slower than the driver's loads, so they keep the old kernel.
- The number of waves per tile and of tiles per wave (`Network::conv`) was measured again inside of frames, on Turing and on the later cards, which want others. Repeating a layer
  from the cache picks cuts that are not the best in a frame.

Whole frames with Vulkan and with CUDA, and what limits them, are in [cuda.md](cuda.md#speed).

What it means for other GPUs:

- **AMD, RDNA 3.** A lane holds one output for 16 inputs, and [one input channel of 16 pixels](https://gpuopen.com/learn/wmma_on_rdna3/). So the filter lies as it should; `probe` on a Radeon 780M loses 5% of its
  12.7 TFLOPS by loading filters, and half by loading maps too. For the map a plane per channel would fit, but a tap moves it by one pixel and the extension wants loads at multiples of 16 bytes. The instruction
  itself is 16 x 16 x 16, so 24 channels stay 32.
- **Adreno 8xx.** A lane holds all channels of one pixel (step 64 x 64 x 16), which lie side by side already, and block 4 does without matrix steps.

## Channels cut into matrix steps

A new network may have any number of channels, and drivers list different steps. One rule decides, from the list of the driver (`choose` and `MatrixSteps::cut` in
`src/engine/vulkan/steps.h`):

- **Input channels: the largest steps first, smaller ones for the rest**, and only the last of the smallest steps is padded. 40 = 16 + 16 + 8.
- **Output channels: the smallest step only.** 40 = 5 x 8.
- Where a driver has one size, that is all there is: 16 on RDNA 3, 64 outputs and 16 inputs on Adreno, and the rest is padded.

One 3 x 3 ResConv alone in a kernel, us, 500 to 1000 runs, for each cut the best of the ways to share the work between waves:

| | channels | picture | inputs 16 + .. + 8, outputs 8 | inputs 8, outputs 8 | inputs padded to 16, outputs 8 | inputs padded, outputs 16 + .. + 8 | both padded to 16 |
|---|---:|---:|---:|---:|---:|---:|---:|
| Quadro RTX 6000 | 24 | 192 x 336 | 28.6 | 26.9 | 32.0 | 35.0 | 44.3 |
|  | 40 | 192 x 336 | 69.4 | 73.4 | 83.0 | 96.7 | 109.8 |
|  | 56 | 192 x 336 | 139.6 | 172.0 | 188.2 | 187.1 | 208.7 |
|  | 64 | 48 x 84 | 20.1 | 23.2 |  |  | 24.8 |
|  | 96 | 24 x 42 | 13.2 | 14.7 |  |  | 14.7 |
|  | 128 | 12 x 21 | 9.5 | 10.0 |  |  | 9.7 |
|  | 192 | 6 x 11 | 8.5 | 11.4 |  |  | 8.8 |
| A40 | 24 | 192 x 336 | 19.9 | 19.8 | 24.0 |  |  |
|  | 40 | 192 x 336 | 45.9 | 45.1 | 53.4 |  |  |
|  | 56 | 192 x 336 | 87.5 | 86.0 | 98.0 |  |  |
|  | 64 | 48 x 84 | 17.2 | 15.4 |  |  |  |
|  | 96 | 24 x 42 | 13.1 | 15.0 |  |  |  |
|  | 128 | 12 x 21 | 10.2 | 11.6 |  |  |  |
|  | 192 | 6 x 11 | 8.8 | 13.2 |  |  |  |
| L40S | 24 | 192 x 336 | 12.6 | 12.4 | 14.3 |  |  |
|  | 40 | 192 x 336 | 24.6 | 25.1 | 28.1 |  |  |
|  | 56 | 192 x 336 | 43.2 | 44.4 | 47.9 |  |  |
|  | 64 | 48 x 84 | 9.2 | 10.9 |  |  |  |
|  | 96 | 24 x 42 | 8.2 | 12.0 |  |  |  |
|  | 128 | 12 x 21 | 6.1 | 9.0 |  |  |  |
|  | 192 | 6 x 11 | 6.6 | 10.2 |  |  |  |

- **Large steps help the inputs**: fewer loads and multiplications in a row, each of which waits for the one before. For 24 channels 16 + 8 and 3 x 8 take turns at being the faster one; at 192 channels steps of 8 take a third to a half longer. Only on the A40,
  with 64 channels, were eight steps of 8 faster than four of 16, by 10% of this kernel.
- **They do not help the outputs.** A step with 16 outputs does the work of two with 8 and is not faster, and NVIDIA lists no step with 8 inputs and 16 outputs: the rest of the inputs would have to be padded.
- `VK_NV_cooperative_matrix2` allows any multiple of 16 on A40 and L40S, not 8. The compiler makes steps of 32 and 64 out of those of 16, and they were
  slower: 64 channels with inputs 32 + 32 took 22.0 instead of 17.1 us on the A40 and 14.6 instead of 12.8 on the L40S, with one of 64 inputs 31.8 and 18.6
  (this test left the sums where the driver put them, so it is about the time only).
- The kernels take the number of steps of 16 and whether one of 8 follows as constants, so that one kernel per kind of layer does every width.
- **Tiles of 8 outputs per wave** are as many as the size of the layer wants (`Network::conv`), rounded so that the waves share them evenly: 5 for 40 channels, 7 for 56. On Turing 8 at a time made layers with 64 channels at 1080 lines
  11% faster, 1.5% of the frame.

## While other programs draw

The engine computes on a queue of its own, for GPUs that have one, so nothing waits for a whole frame of it. But both share the processors, and nothing gives the picture of a player or of the desktop the
first turn. `rife_set_gap` makes room: the work goes to the GPU in pieces of 1.5 ms, each when the one before is done and a pause is over, `gap` times as long as the piece. Radeon 780M on Windows, a
film of 4K and 10 bit from 24 to 60 fps at 720-4. Beside it another program draws a 4K picture with tone mapping (3.7 ms when it is alone) or a panel of 1200 x 800 (0.6 ms), one of them
every 8 ms; ms from its call to the end, mean / P95 / P99 / largest of two rounds:

| | 4K picture | panel | new frames of an interval of 41.7 ms, mean / P95 |
|---|---:|---:|---:|
| no gap | 8.0 / 18.4 / 19.3 / 20.9 | 2.2 / 6.9 / 8.3 / 11.0 | 31.0 / 37.9 |
| pieces, gap 0.001 | 6.0 / 11.2 / 13.5 / 17.2 | 1.3 / 3.9 / 5.5 / 7.9 | 33.9 / 38.4 |
| gap 0.4 | 4.4 / 6.9 / 8.0 / 9.6 | 1.0 / 2.7 / 3.8 / 5.0 | 43.9 / 49.1 |
| engine on the queue that draws, full load | 12.3 / 13.0 / 13.2 / 13.2 | 11.3 / 11.8 / 12.1 / 13.9 | |

- Pieces alone cost 9% at the pace of a film and 16% under full load, a gap of 0.4 costs 42% and 137%. So it is for the moments when something else needs the GPU, a window that is resized for example.
- On a Quadro RTX 6000 with Linux there is less to win. At 2160-5, a 4K picture that takes 2.8 ms alone: 3.8 / 5.1 / 5.3 / 5.4 ms without a gap, 3.4 / 4.4 / 5.0 / 5.2 with 0.4, and new frames
  take 34% longer.
- Tried without effect: `VK_KHR_global_priority` with LOW, which the driver accepts; pieces that are submitted one behind the other without waiting. The driver tells Windows that it can stop computing at
  the end of a submission only.

## How busy the Quadro RTX 6000 is

`bench --kernels` and `bench/budget.py --cache 6` compare every kernel with what `probe` reaches on this card: memory 639 GB/s
read and 612 written, 2.33 TB/s from the cache, 167 TFLOPS of matrix steps on registers and 15.7 of plain arithmetic, 466 and 251 billion samples per second (up to 4 bytes, 8 bytes).
Shares of whole frames are in [cuda.md](cuda.md#speed).

- **Large convolutions wait for their operands.** Every matrix step loads 512 bytes of filter, and 512 of the map per two steps, from the cache: with both loaded this card does 18.5 of its 167 TFLOPS.
  A loaded tile of the map serves two steps, one of the filter a single one.
- **Small convolutions wait for themselves.** With one wave per tile, block 0 at 480 lines has 24 waves for 72 processors with room for 2304, and each loads 27 times, one load after the other; so up to eight waves share a tile ("How small layers fill a large GPU"). A launch with its barrier alone
  takes 1.0 us of the 12 that such a layer takes.
- **The planes of the output frame take turns**, 64 rows at a time, so that the second one finds flow and mask in the cache: 20 instead of 25 MB with four blocks, 30 instead of 45 with five, by the count
  of `budget.py`. The kernel is up to 5% faster here, whole frames on a Radeon 780M 0.3 to 2.1%.
- The encoder for RGB on Turing has 8 waves in a group (352 -> 303 us on the Quadro RTX 6000, 2026-12-31); for luma 4 and 8 take the same there (125 and 123 us).
- Tried without gain: 16 waves in a group of the encoder (40% slower); the coefficients of the output's filter in strips beside the small convolutions, which leave most
  of the card idle (at most 0.7% of a frame, on the 780M nothing).
