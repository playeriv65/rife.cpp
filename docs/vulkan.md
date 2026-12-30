# The Vulkan engine

`src/engine/shaders` has the kernels (Slang) and `args.h` the data layout, `src/engine/vulkan` the host side: `vulkan` is a thin layer over the API that owns what it makes,
`weights` packs the layers in the order of the kernels, `network` prepares the launches, `engine` moves frames in and out. `bench` measures all of it (bench/README.md). The engine for CUDA shares the host side: [cuda.md](cuda.md).

- The network sees the luma of a frame, resized to multiples of 128 with a triangle filter (`reduce.slang`), whose width the model file may change (`rife.reduction_width`); width and height may be scaled a little differently.
- A network of a model file with `rife.input` "rgb" ([model_file.md](model_file.md), "Colours") sees the colours instead, in a picture of four fp16 values per pixel. The kernels that read it into the network have a second form,
  `rgb_` in `kernels.txt`: `reduce`, the encoder's first layer, the inputs of the blocks. Their maps have the luma's place for red and green and blue of both pictures behind all other channels (`weights.cpp` puts the filters into that order):
  15 inputs fit into the 16 channels of the first block, 28 take 32 instead of 24. All convolutions are the same. 21 kernels, 52 KB of the library.
- The planes of the output are sampled from the planes of the frames, with flow and mask enlarged from the maps of the blocks to the pixels of each plane (`output.slang`, `flow.slang`); chroma planes keep
  their place relative to the luma. The model file names the filter. For the cubic B-spline `coefficients.slang` prepares every new frame, and four bilinear samples make one of its 16 taps.
- Before that `correct.slang` makes the flow fit the two frames better, on their full-size luma: steps of least squares at 1/2 and 1/1 resolution, from 1/4 on if the frame has 1.8 times the
  lines of the network's picture. At times other than 0.5 only for such frames. The step at 1/2 also says how much difference it leaves; the step at 1/1 looks only at places of 60 x 28 pixels where
  that is more than 2 of 255. That is 35% of the picture (115 pairs; P95 75%), and costs 0.5% LPIPS.
- The outputs between two frames come from one run of the network and the correction, in the middle; `output.slang` moves flow and mask to the time of the output. The engine keeps the last run.
  24 frames per second shown at 60 then need one run per frame, not two. It costs LPIPS in fast motion only, so from a mean motion of 64 pixels (at 1080 lines) on every output has a run for its
  own time, as has one that is alone in its interval (50 to 60). `motion.slang` measures it with every run, `src/core/intervals.h` decides. Files decide by the interval itself and throw a run away in fast motion. Playback decides
  by the interval before, and shares after a cut: on the 90 videos of DAVIS (24 frames per second, 6118 intervals, 8% fast) that is wrong for 2%, half of them fast ones that share a run, with 73 pixels
  in the median.
- Launches are prepared once per slot, pair of slots and exit. A new time changes 4 bytes of the arguments.
- Needed: Vulkan 1.1 (the kernels are SPIR-V 1.3) with `storageBuffer16BitAccess`, `scalarBlockLayout` (core in 1.2, before that `VK_EXT_scalar_block_layout`) and `shaderStorageImageExtendedFormats`. The engine asks for features,
  not for a version, and takes each from the core or from its extension (`Features` in `vulkan.cpp`). Without `shaderFloat16` the kernels compute in fp32 ("Without fp16 arithmetic" below). Matrix steps need
  a driver with Vulkan 1.3, because Slang writes their kernels only as SPIR-V 1.6, and `vulkanMemoryModel`, `vulkanMemoryModelDeviceScope`, `subgroupSizeControl`, `computeFullSubgroups`. Used where the driver has them: `VK_KHR_cooperative_matrix` with a fp16 step of
  16 x 16 x 16 (on NVIDIA 16 x 8 x 16 and 16 x 8 x 8 for all but the encoder) or 64 x 64 x 16, the cubic filter and the on-chip memory of Qualcomm. Without the matrix step, and on Intel, `plain.slang` computes the convolutions. On Adreno, with
  it or without, the encoder and the full-resolution block are in `planes.slang`.
- Matrix steps are used at once on architectures where somebody has seen right pictures: NVIDIA, AMD's RDNA 3 and Adreno 8xx (`tested` in `vulkan.cpp`, by the numbers of the devices). Every other GPU starts with the plain kernels,
  until its matrix ones have computed a right picture in a process of their own ("An untried GPU" below). Intel's steps (8 x 8 x 16 on Arc A, 8 x 16 x 16 on Xe2 and Xe3) have kernels too, tested in emulation only.

# Measured

## OnePlus 15 (2026-12-22)

Snapdragon 8 Elite Gen 5 (SM8850), Adreno 840, Android 16, driver build 114a4db556. Luma + Catmull-Rom baseline weights (epoch 100), DAVIS `bear`, one new
frame (its encoder) + one output frame, ms on the GPU, the exits measured in turn:

| | 720p | 1080p | 720p budget: bound / expected | ncnn, 720p / 1080p | PSNR to the fp32 network, 720p / 1080p |
|---|---:|---:|---:|---:|---:|
| B4 | 6.63 | 14.2 | 4.0 / 5.3 | 71.6 / - | 61.2 / 62.0 dB |
| B3 | 3.72 | 7.48 | 2.7 / 3.5 | 38.1 / - | 61.2 / 62.0 dB |

- These are times at 1200 MHz, the phone's normal maximum (`phone.sh mode fixed`; `default` gives the same). Under permanent load it settles at 725 to 824 MHz (below). Submitting and waiting adds 0.4 ms.
- ncnn: Vulkan, released lite, new encoding + interpolation, 2026-12-15. With fused warps, 720p B3
  had come down to 28.8 ms. The GPU clock of those runs was not recorded; if the 725 MHz cap described below was already active, they are up to 1.65 times too
  slow. The Radeon 780M at 1.4 GHz takes 16.9 / 7.9 ms at 1080p (HIP kernels of the research repository).
- Frames were RGBA8 images in GPU memory before and after, and the network's picture had their size; decoding and display are not included.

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

A driver that computes wrongly reports nothing. So `rife_open` computes the test picture of the model file (640 x 360, best level) when a model is new to a GPU, its driver or this version of the library (`src/checked.cpp`):

1. With the matrix kernels if the GPU has such, 50 dB or more: right, and remembered. Wrong, or an error of the driver: the same with the plain kernels. Before both, where there is one, together with the DSP ([hexagon.md](hexagon.md)).
2. Those wrong too: `RIFE_WRONG_PICTURE`, now and at every later start, until driver, library or model change. If nobody has named this GPU, the program, the plugin for VapourSynth and the Python package take the processor instead and say so ([cpu.md](cpu.md)). Else the program says `wrong_picture`; in playback the plugin returns the film as it is, and so does our mpv.
3. Before each check a line says that it has begun. Where the next start finds it without an end, and no program that still computes, the driver or the program has crashed: no matrix kernels any more, for any model. The plain
   ones get a second try, as a person may have ended the program, and then `RIFE_WRONG_PICTURE`. A program that exits in the ordinary way takes its line back.
4. Errors with every kind of kernels, such as no memory left, are reported and not remembered.

The library owns the file, `checks-<UUID of the GPU>.txt` beside the compiled kernels (`rife_options.cache`), so that all programs of a user share it; delete it to check again. Lines are only added. Without a folder to
write to the result holds for the process, and a crash cannot be remembered. `rife_checks` and `device.describe` return what is known.

If a picture is wrong and the model file has `rife.check_stages`, the maps on the way to it are read back and compared: the first one under 25 dB is where to look. Right kernels have 33 to 73 dB there (Quadro RTX 6000, Mesa's
Vulkan). Not checked: other levels than the best one, RGB, more than 8 bits, `arithmetic=int8`.

Cost on a Quadro RTX 6000, 1080p, from `rife_open` until the best level is ready, mean of three: 728 ms with an empty cache without the check, 1077 with it; 444 instead of 220 ms where the kernels are there and only the result is
new; nothing afterwards. `rife_open` itself takes 775 instead of 80 ms that once. Matrix kernels that are wrong, then plain ones: 1.7 s, start of the program included.

### An untried GPU

Where the driver lists steps that the kernels are written for and `tested` does not have the GPU, a crash must not take a player down. `rife device.try` (`rife_try_kernels`) computes the test picture in a process of its
own, which ends after 120 s whatever the driver does: with the plain kernels, so that a film opened meanwhile waits for nothing, then with the matrix ones. RIFE Kit starts it when it opens and finds `untried` in
`device.describe`. A right picture is remembered as above, and from the next `rife_open` on every program takes the matrix kernels, also for other models, after the usual check. Wrong, an error, a crash or the end of the
time: the plain ones, until driver or library change. A library in a player without that program never tries: it computes with the plain ones.

What the time limit is good for:

- A compiler of the driver that never returns, and a wait that never ends: the process goes, the player has not noticed.
- Not for freeing the GPU, that is the system's work. Windows resets it when a piece of work does not end within
  [2 seconds](https://learn.microsoft.com/windows-hardware/drivers/display/timeout-detection-and-recovery), if possible only the unit in question, else the whole GPU, and then other programs lose their work too; the sixth
  reset within a minute stops the computer. So there is one try, before a film and not beside it. On Linux [the kernel's driver](https://docs.kernel.org/gpu/drm-uapi.html#device-reset) finds the hang and resets, and Vulkan
  returns `VK_ERROR_DEVICE_LOST`, here an error like any other; on AMD after
  [2 seconds](https://docs.kernel.org/gpu/amdgpu/module-parameters.html) (`lockup_timeout`), for computing in [older kernels](https://docs.kernel.org/5.17/gpu/amdgpu/module-parameters.html) after a minute, less than the limit.

## The first start

The driver compiles 40 to 100 kernels when the GPU, the driver or the kind of video is new. The cache of pipelines makes later starts immediate.

- **Order** (`src/engine/vulkan/compiler.h`). A launch gets its layouts at once and waits for its pipeline only when it is recorded. The kernels of the level that is asked for are compiled side by side, those of the faster
  ones, to which a preset may fall back, behind them on one thread of low priority. Levels that nobody asks for are not compiled; whatever a frame waits for moves to the front. Playback goes on with its own frames until its level is ready (`rife_pick_level` says -1).
- **Threads**: half of the processors, at most 4. On a Quadro RTX 6000 the 41 kernels of two levels take 3.8, 2.5, 1.7 and 1.7 s with 1, 2, 4 and 8 threads, without matrix steps 4.9, 2.3, 1.4 and 1.3 s.
- **One cache for all threads.** `vkCreateComputePipelines` synchronises the use of a cache by itself unless it was made with `VK_PIPELINE_CACHE_CREATE_EXTERNALLY_SYNCHRONIZED_BIT`; a lock of our own would only undo the threads.
  It is saved when a part is done and every 5 s, and takes over what another program has saved meanwhile.
- **How far it is.** `rife_level_kernels` counts the kernels of a level that are done, `rife_level_kernels(NULL, ...)` those of the test picture. RIFE Kit shows them on its page "This device".
- **Closing.** Nothing stops a driver that compiles. `rife_close` returns at once, and the exit of the process waits for the kernels in work: a driver whose libraries are unloaded under its threads crashes.

First new frame of a film with an empty cache, best level, from `rife_open` on; driver 550.120 with its own cache off (`__GL_SHADER_DISK_CACHE=0`):

| Quadro RTX 6000 | all levels one after the other | now | all levels ready |
|---|---|---|---|
| 1920x1080, 5 levels | 4.6 s | 0.9 s | 2.7 s |
| 3840x2160, 3 levels | 2.9 s | 0.8 s | 1.7 s |

While the first level is compiled the process uses 3.2 processors instead of 0.9, afterwards 1.1; its memory grows by 155 MB instead of 147 at 1080p. Mesa's driver for the processor (640x360, 4 threads), which compiles a
kernel only when it first runs: 30 instead of 100 s, without matrix steps 35 instead of 119 s. After the speed test of RIFE Kit a first film needs 0.25 to 0.55 s, whatever its shape; one with 10 bits has a few kernels of its own.

### On an Adreno

OnePlus 15 (Adreno 840), 1080p, a program in the shell, from the start of the library to the first new frame with an empty cache, 2026-12-29: 24.4 s before, 2.3 now, with the same picture, bit for bit; with `realtime` a level is
ready after 2.1 s instead of 25. Later starts take 0.2 s and a new frame 12.3 ms (`all/4`), as before. What took so long were the kernels with matrix steps; each of the others takes 7 to 180 ms.

- **Memory.** Android gives memory that a program frees back to the system at once, unless the program is an app. Qualcomm's compiler frees and allocates without end: 6.6 million page faults and 8.2 s for one kernel, 0.9 s when the
  allocator keeps freed memory for a while (`mallopt(M_DECAY_TIME, 1)`, what every app has). The library sets it when it opens a GPU, for programs in the shell and those that an app starts.
- **Fewer steps in the code.** The compiler needs 0.3 s for each matrix step that stands in a kernel, so a loop over pairs of steps has no second loop for the odd one (`conv.slang`).
- **No kernel twice.** A constant that `conv_partial` does not read made three pipelines of one. `test_a_first_start_compiles_few_kernels` counts them.
- **More threads** do not help with these kernels: eight of them took 2.7, 2.2, 2.2 and 2.9 s on 1, 2, 3 and 4 threads. `VK_PIPELINE_CREATE_DISABLE_OPTIMIZATION_BIT` changes nothing.
- **Tried and dropped**: the first frame from partial sums, with one simple kernel for all layers, while the usual kernels are compiled behind it. The first new frame came after 1.0 s instead of 2.3, a level for playback was ready after
  2.8 to 3.5 s instead of 2.1, and it took 80 more lines.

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
an image over the memory of a buffer must not be cleared as an image ("Data-centre cards"), and needs `VK_IMAGE_USAGE_STORAGE_BIT` even if it is only sampled, else the samples are wrong.

Kernels are compiled with `-O0`, for all GPUs. With Slang's `-O2` (which runs `spirv-opt`) a new frame at 1080p took 1.083 instead of 1.080 ms with 720 lines and block 4 on a Quadro RTX 6000 and 5.33 instead of 5.33 on a Radeon 780M,
and 0.544 instead of 0.543 and 1.76 instead of 1.80 at 360 lines (the Radeon's clock was 3 to 6% higher in the faster runs). From an empty cache the drivers compile 720 lines in 2.13 instead of 2.23 s and in 1.49 instead of 1.48 s.
The kernels would be a quarter smaller. 2026-12-27.

They lie in the library compressed together, by CMake with xz (`cmake/pack_kernels.cmake`), as most of them are variants of a few: 4.7 MB become 0.5, and a kernel more costs 1 to 6 KB. So there is no option to leave some out: without all
those that only GPUs of AMD, Intel and NVIDIA run, and the ones for 8 bits, a library for phones would be 0.3 MB smaller. `librife.so` for Android (arm64, stripped) went from 6.0 to 1.8 MB, and from 1.8 to 1.1 as a part of an APK. `unpack.cpp` reads them
when a GPU is opened, on a thread beside the start of the driver: 50 to 75 ms on a Xeon Gold 5218, once per process, and 4.5 MB of memory. The first new frame comes as early as before (0.39 s from the start of the library on a Quadro
RTX 6000 with compiled kernels, 10 starts of each in turn). 2026-12-29.

## Where the time goes, ms at 720p / 1080p

| | encoder | block inputs | coarse convolutions | block 4 input + entry.0 | block 4 ResConvs | last | output frame |
|---|---:|---:|---:|---:|---:|---:|---:|
| B3 | 0.95 / 2.13 | 0.56 / 1.20 | 2.14 / 3.96 | | | | 0.12 / 0.26 |
| B4 | 0.96 / 2.13 | 0.56 / 1.20 | 2.13 / 3.95 | 1.06 / 2.33 | 1.53 / 3.63 | 0.29 / 0.69 | 0.17 / 0.39 |

What limits it: the encoder and block 4 the arithmetic rate (they run at 65-75% of it), the block inputs memory bandwidth, block 0 and 1 the start and end of short launches.

## Under permanent load

1080p, 200 s per exit, one after the other (B4, B3, then the same in the other mode), phone on the charger, battery at 31 C at the start:

| | GPU ms per frame | clock | GPU / shell / battery at the end |
|---|---|---|---|
| `default`: B4 | 14.2 for 30 s, 18-19 after 60 s, 19.9 from 120 s on | 1200, then 824 MHz | 87 / 43 / 35 C |
| `default`: B3 | 10.4 from the start | 824 | 84 / 46 / 40 C |
| `fixed`: B4 | 20.0, 22.0 after 140 s | 824, then 725 | 81 / 47 / 41 C |
| `fixed`: B3 | 11.4 | 725 | 73 / 46 / 42 C |

- After 30 s the GPU itself is at 104 C and its clock falls; then OxygenOS caps the clock by the temperature of the shell, 824 MHz at about 43 C, 725 at 47. The caps
  hold until the shell is below about 41 C, one and a half minutes after the load in this case; then it is 1200 MHz again.
- On the first evening the phone was at 23 C and still capped at 725 MHz, after 11 days without a restart. A restart removed it. `bench` prints the clock with every
  measurement for this reason (the shell may not read the kernel's counter).
- The modes of `phone.sh` change none of this: neither OxygenOS' high performance mode nor Android's fixed performance mode with the thermal status held at 0.
- Playback, 30 to 60 fps at 720p: B4 takes 12.1 ms of every 33.3 (B3 7.1), at a lower clock that the phone chooses, and the phone cools down meanwhile.

Next steps, in the order of expected gain (estimates from the budget, not measured):
1. E1 weights (4 instead of 8 ResConvs in blocks 0-3): B4 6.05, B3 3.11 ms at 720p, measured with random weights.
2. Block 4 input: its filter does not fit the constant registers; a variant that does was 0.27 ms faster at 720p (wrong numbers, only a timing).

## The levels, 1080p frames, ms (2026-12-22)

The network of 2026-12-22, whose features had the full size; the bundled model is in the next table. One new frame / the two between two source frames, 24 to 60 fps. Quadro and 780M: `bench --levels`, mean of 100 and of 200 frames, P95
at most 5% above; the clip needs the last step of the correction in half of the picture. The phone's numbers are of the kernels before the local correction, on its GPU alone.

| level | Quadro RTX 6000 | Radeon 780M, 1.4 to 1.5 GHz | OnePlus 15, 1.2 GHz |
|---|---:|---:|---:|
| 360 lines, block 3 | 0.62 / 0.75 | 2.5 / 3.4 | |
| 480 lines, block 3 | 0.71 / 0.84 | 3.2 / 4.2 | 3.1 |
| 720 lines, block 3 | 0.94 / 1.08 | 4.9 / 6.0 | 4.6 |
| 720 lines, block 4 | 1.76 / 2.01 | 9.2 / 10.6 | |
| all lines, block 4 | 3.36 | 18.2 | 17.5 |

4K frames on the 780M, one new frame: 7.4 ms at 480 lines and block 3, 9.1 at 720, 12.9 at 1080, 69 for the whole network at all lines, all at 1.4 to 1.5 GHz. The two between two source frames, 24 to 60 fps, take 11.4 ms together at 720 lines and block 3.

The original network of RIFE 4.25 lite on the same laptop, in our own conversions, end to end, 2026-12-05: 105.5 ms with ncnn, 77.4 with ONNX Runtime and DirectML.

### With features at half resolution

A network whose features have half the width and height of the picture and whose block 4 computes on a quarter of it (`rife.feature_stride` 2, `rife.block.image_stem`, `rife.block.output_stride` 4 in
[model_file.md](model_file.md)) moves less memory. `bench --levels` on both structures in turn, 2026-12-23, ms with P95 in brackets, old -> new. MB: through memory for one new frame, from `bench/budget.py`
for the 780M's cache.

| level | MB | Quadro RTX 6000, one new frame | 24 to 60 | Radeon 780M, one new frame | 24 to 60 |
|---|---:|---:|---:|---:|---:|
| 360 lines, block 3 | 78 -> 71 | 0.59 (0.60) -> 0.58 (0.58) | 0.73 -> 0.72 | 2.4 (2.6) -> 2.4 (3.1) | 3.4 -> 3.4 |
| 480 lines, block 3 | 91 -> 80 | 0.68 (0.69) -> 0.66 (0.67) | 0.82 -> 0.80 | 3.2 (3.4) -> 3.0 (3.7) | 4.1 -> 4.0 |
| 720 lines, block 3 | 123 -> 100 | 0.90 (0.91) -> 0.86 (0.87) | 1.05 -> 1.01 | 4.8 (5.2) -> 4.6 (4.9) | 5.8 -> 5.5 |
| 720 lines, block 4 | 250 -> 181 | 1.68 (1.69) -> 1.38 (1.40) | 1.94 -> 1.53 | 9.0 (9.6) -> 7.4 (8.7) | 10.0 -> 8.4 |
| all lines, block 4 | 503 -> 348 | 3.19 (3.24) -> 2.50 (2.57) | | 18.2 (18.8) -> 14.4 (14.9) | |

The 780M ran at 1.4 to 1.5 GHz there. At 2.7 GHz the bundled model takes for one new frame (2026-12-26, 2 x 100 frames, mean / P95 / P99):
1.7 / 1.8 / 1.8 ms at 360 lines, 2.1 / 2.1 / 2.1 at 480, 3.1 / 3.2 / 3.3 at 720 lines and block 3, 5.1 / 5.4 / 5.5 with block 4, 10.0 / 10.2 / 10.9 at all lines and block 4.

With 4 instead of 8 ResConvs in block 4, 720 lines take 1.19 ms on the Quadro and 6.4 on the 780M (157 MB), all lines 2.07 and 11.8 (294 MB).

### With means as inputs

A network with `rife.area_inputs` ([model_file.md](model_file.md)) reads means over the pixels of a block's grid. `average.slang` makes them once per new frame, for all grids at once, in one launch for the luma
and one for the features, and they stay with the frame: 0.8 bytes per pixel of the network's picture. A block then takes one sample of each map instead of four (`input.slang`, `AREA`). It also stores the
enlarged flow that it has read; the next block and the output add the block's own flow to that, so no convolution had to change, and they sample two maps instead of up to four.

`bench --levels` on both structures in turn (old, new, new, old; 100 frames each), Quadro RTX 6000, 2026-12-24, half-resolution features and 4 ResConvs in block 4, the same weights in both, ms with P95 in brackets, old -> new.
MB: through memory for one new frame with 6 MB of cache, `bench/budget.py`.

| frames | level | MB | one new frame | 24 to 60 |
|---|---|---:|---:|---:|
| 1080p | 360 lines, block 3 | 68 -> 65 | 0.575 (0.578) -> 0.565 (0.568) | 0.715 -> 0.708 |
| | 480 lines, block 3 | 75 -> 68 | 0.673 (0.677) -> 0.656 (0.660) | 0.817 -> 0.800 |
| | 720 lines, block 3 | 93 -> 76 | 0.878 (0.883) -> 0.856 (0.861) | 1.026 -> 1.008 |
| | 720 lines, block 4 | 132 -> 116 | 1.206 (1.222) -> 1.180 (1.197) | 1.358 -> 1.329 |
| | all lines, block 4 | 272 -> 247 | 2.128 (2.181) -> 2.092 (2.124) | |
| 4K | 480 lines, block 3 | 230 -> 223 | 1.217 (1.233) -> 1.191 (1.208) | 1.837 -> 1.813 |
| | 720 lines, block 3 | 250 -> 234 | 1.453 (1.478) -> 1.418 (1.444) | 2.075 -> 2.042 |
| | 1080 lines, block 3 | 299 -> 274 | 2.007 (2.045) -> 1.961 (1.989) | |
| | all lines, block 4 | 1088 -> 1002 | 7.445 (7.616) -> 7.305 (7.492) | |

- Up to a fifth less memory gives only 1 to 2.5% less time: this card uses 13 to 19% of its memory bandwidth and 3 to 13% of its matrix arithmetic for a frame (1080p, 8 ResConvs). The four block inputs take 26 instead of 53 us at
  720 lines, the means 7.
- The means come behind the encoder. Beside it, without a barrier, the launch for the luma made the encoder 22 to 27% slower, and the whole frame slower than with the old inputs.
- Right pictures: 62.8 dB and more to PyTorch in fp32 on a Quadro RTX 6000, 61.8 without matrix steps, 62.1 on Mesa's Vulkan for the CPU, on two trained networks, 1080p from 360 lines to all and 4K from 720 lines to all, 8 and 10 bits. In plain arithmetic the
  sums of `encoder.1` have fp32 for these networks: with fp16 a 4K film came to 59.3 dB.

## One new frame, end to end (2026-12-28)

What the README and the front page of the site give: ms from the submission of one new frame to the end of the wait for the GPU, 1080p, at the time 0.5, one frame after the other at full load after warming up. As in a video, what was computed for the older frame is
kept. The frames are in the memory of the GPU before and after and have three full planes (YUV 4:4:4, 8 bits), as much as the RGB that the other engines of the next section get, so that one card has one number everywhere.
Reading and writing the video and copies between main memory and the GPU are not in it. `bench --end-to-end` with the bundled model, `rife-4.25-lite-enhanced`:

| device | level | mean | P90 | P95 | P99 | largest |
|---|---|---:|---:|---:|---:|---:|
| Radeon 780M | `all/4` | 11.1 | 11.4 | 11.5 | 12.7 | 15.8 |
| Radeon 780M | `720/4` | 6.2 | 6.4 | 6.6 | 8.0 | 22.7 |
| Radeon 780M | `720/3` | 3.9 | 4.1 | 4.2 | 5.2 | 12.4 |
| Radeon 780M | `480/3` | 2.9 | 3.0 | 3.0 | 3.2 | 4.3 |
| Radeon 780M | `360/3` | 2.6 | 3.0 | 3.6 | 5.0 | 12.4 |
| Quadro RTX 6000 | `all/4` | 2.15 | 2.22 | 2.24 | 2.27 | 2.48 |
| Quadro RTX 6000 | `720/4` | 1.41 | 1.48 | 1.51 | 1.54 | 1.82 |
| Quadro RTX 6000 | `720/3` | 1.02 | 1.03 | 1.04 | 1.08 | 1.24 |
| Quadro RTX 6000 | `480/3` | 0.85 | 0.87 | 0.89 | 0.93 | 1.43 |
| Quadro RTX 6000 | `360/3` | 0.73 | 0.75 | 0.75 | 0.79 | 1.32 |
| Tesla V100 | `all/4` | 3.01 | 3.02 | 3.02 | 3.03 | 3.12 |
| Tesla V100 | `720/4` | 1.92 | 1.93 | 1.93 | 1.94 | 3.06 |
| Tesla V100 | `720/3` | 1.46 | 1.47 | 1.47 | 1.48 | 3.02 |
| Tesla V100 | `480/3` | 1.28 | 1.29 | 1.29 | 1.30 | 3.27 |
| Tesla V100 | `360/3` | 1.08 | 1.08 | 1.09 | 1.09 | 1.94 |
| L40S | `all/4` | 0.98 | 0.99 | 0.99 | 0.99 | 1.95 |
| L40S | `720/4` | 0.65 | 0.65 | 0.65 | 0.65 | 1.96 |
| L40S | `720/3` | 0.49 | 0.49 | 0.49 | 0.49 | 1.97 |
| L40S | `480/3` | 0.43 | 0.43 | 0.43 | 0.43 | 1.97 |
| L40S | `360/3` | 0.39 | 0.39 | 0.39 | 0.40 | 1.97 |
| Snapdragon 8 Elite Gen 5 | `all/4` | 14.6 | 17.1 | 17.3 | 17.6 | 17.8 |
| Snapdragon 8 Elite Gen 5 | `720/4` | 8.3 | 10.8 | 11.1 | 11.5 | 12.1 |
| Snapdragon 8 Elite Gen 5 | `720/3` | 6.0 | 8.4 | 8.8 | 9.1 | 9.6 |
| Snapdragon 8 Elite Gen 5 | `480/3` | 4.6 | 6.9 | 7.5 | 8.0 | 8.2 |
| Snapdragon 8 Elite Gen 5 | `360/3` | 3.8 | 4.2 | 6.6 | 7.1 | 7.2 |

- 300 frames each on the Radeon and the phone, 1000 on the V100 and the L40S. The Quadro has the numbers of the next section (2026-12-26, 4000 frames), but for `360/3` (2000 frames); the other four took 4 to 10% less when they were repeated on 2026-12-28.
- The Radeon (laptop, Windows, driver 26.12.1) ran at 2.7 GHz. On other days the same laptop ran at 1.4 to 1.5 GHz; by the GPU's timestamps `720/4` in 4:2:0 took 7.4 instead of 5.1 ms there ("With features at half resolution").
- The phone (OnePlus 15, GPU alone at its normal 1.2 GHz) needs 0.9 to 1.8 ms of its time for submitting and waking up, the Radeon 0.2 to 0.4, the Quadro 0.1 to 0.2, the V100 0.04 to 0.15, the L40S 0.03.
- With 4:2:0, as in most videos, `720/3` takes 3.4 ms on the Radeon, 0.89 on the Quadro, 1.35 on the V100, 0.42 on the L40S and 5.2 on the phone.

4K on the Radeon 780M, `720/3`, 4:4:4: 9.4 ms, P90 9.7, P95 9.8, P99 11.5, largest 24.8. With 4:2:0 6.7, 6.8, 7.3, 9.1 and 32.4 ms.

The other tables of levels on this page, but for the next one, show the time of the GPU alone, by its timestamps.

## Between the memory of the computer and the GPU (2026-12-29)

1080p RGB, level `quality` (720/4), ms per new frame, one new picture in and one out, through the Python package. Quadro RTX 6000 (PCIe 3.0 x16) beside a Xeon Gold 5218, 0.2.0 and 0.2.1 in turn. The engine alone takes 1.4.

| | | float32 | 8 bits |
|---|---|---:|---:|
| three calls at a time, memory for the output used before | 0.2.0 | 10.0 | 3.6 |
| | 0.2.1 | 3.6 | 2.1 |
| the same, output memory new to the process | 0.2.0 | 17.9 | |
| | 0.2.1 | 9.5 | |
| one call after the other | 0.2.0 | 20.4 | 7.7 |
| | 0.2.1 | 5.9 | 3.8 |

The wheels of the two releases, in turn on the same computer beside other work, two runs each: float32 9.0 -> 4.5, with new memory 16.3 -> 10.3, one after the other 16.2 -> 6.1; 8 bits 3.3 -> 2.1 and 6.2 -> 3.8.

The first two rows also copy the older picture into the output, as a program does that makes a video. What is left beside the engine, for a picture of 24.9 MB in floating point or 6.2 MB in bytes:

| | float32 | 8 bits | limit |
|---|---:|---:|---|
| the caller's picture into memory from which the GPU takes it | 0.6 | 0.1 | memory of the computer, 8 threads, awake |
| over PCIe, in each direction | 1.0 | 0.5 | 12 to 13 GB/s |
| the new frame into the caller's memory | 0.6 | 0.1 | as above |
| the commands of a call | 0.5 | 0.5 | about 80 launches, one thread |
| memory new to the process | 2 | | page faults of the system, and as much again when it is given back |

- `rife_prepare` (in Python `Interpolator.picture`) copies a frame once, into the memory from which it goes to the GPU, which starts on it at once; the caller waits for the copy alone. A picture used to be copied by Python first and then again by the call that needed it.
- NVIDIA's cards have queues that only copy. The way in, the way out and the network then run at the same time, and with several calls at a time only the longest of the three counts.
- One thread copies 5 GB/s: 4.6 ms for a picture in floating point. `src/engine/copies.h` shares the rows among up to 8 threads; more gain nothing.
- Floating point goes over PCIe as the 16 bits that the engine computes with, half as much. The processor converts while it copies. Samples are the nearest of the 65536 codes on every GPU now; NVIDIA's took the one below for 3% of random samples
  when it wrote them into an image. Floating point made from 8 or 16 bits gives the same bits as before; other pictures differ by up to 0.0012 of the range where they are noisy, as the network amplifies a change of one code.
- Huge pages (`madvise`) for the output save a third of the page faults where memory is free, and take over a second per picture where it is not. Not used.

Radeon 780M, whose memory is that of the processor, `quality`, three calls at a time: float32 13.0 -> 11.2, 8 bits 8.2 -> 8.2. With pauses the same GPU takes longer for the same work: at 720/3 a new frame takes 5.2 ms of it flat out, at 2.6 GHz, and
10.1 with 30 calls per second. Unpacking, packing and copies are 0.8 and 1.1 of that. The kernels that calculate most take three times as long, those that wait for memory 1.0 to 1.4 times, so it is the core clock, which falls in the pauses. A Quadro RTX 6000
does the same: 2.1 and 5.4 ms.

## Beside other engines on one card (2026-12-26)

Quadro RTX 6000 (Turing, 2018), Linux, driver 550.120, one after the other within 25 minutes. One new 1080p frame at the time 0.5, pictures on the GPU before and after, ms from the submission to the end of the wait for the GPU, after 3 s of warming up.
As in a video, the features of the older frame are there already; in the last column both frames' features are computed.

| | version | frames | mean | P90 | P95 | P99 | largest | both frames |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| **the original RIFE 4.25 lite, fp16** | | | | | | | | |
| ncnn, Vulkan | 20261020 | 300 | 19.7 | 20.8 | 21.6 | 22.8 | 27.4 | 21.3 |
| PyTorch, eager | 2.13 | 300 | 16.6 | 16.6 | 16.6 | 16.6 | 16.9 | 18.4 |
| ONNX Runtime, CUDA | 1.29 | 300 | 15.1 | 15.2 | 15.2 | 15.2 | 15.3 | 16.8 |
| TensorRT, its own API | 10.13 | 1000 | 6.40 | 6.42 | 6.43 | 6.44 | 6.75 | 7.19 |
| rife.cpp, Vulkan, `all/4` | this one | 2000 | 2.60 | 2.66 | 2.68 | 2.71 | 2.83 | 2.97 |
| **the bundled model, RIFE 4.25 lite enhanced** | | | | | | | | |
| rife.cpp, Vulkan, `all/4` | this one | 4000 | 2.15 | 2.22 | 2.24 | 2.27 | 2.48 | 2.54 |
| rife.cpp, Vulkan, `720/4` | this one | 4000 | 1.41 | 1.48 | 1.51 | 1.54 | 1.82 | 1.64 |
| rife.cpp, Vulkan, `720/3` | this one | 4000 | 1.02 | 1.03 | 1.04 | 1.08 | 1.24 | 1.33 |
| rife.cpp, Vulkan, `480/3` | this one | 4000 | 0.85 | 0.87 | 0.89 | 0.93 | 1.43 | 1.01 |

- The models for ncnn, ONNX Runtime and TensorRT are our own conversions: steps that belong together are merged, and pictures are sampled only where a block looks. ncnn has no Vulkan layer that samples pictures, so it got one of ours.
- PyTorch runs the released code in the way of its option `--fp16`. That and TensorRT's own choice of fp16 round the positions of the samples: 45 dB to fp32. With positions in fp32, 75 dB and more, they take 23.3 and 7.67 ms.
  TensorRT 11.5 needs 10.2 ms here. The others: ncnn 70 dB, ONNX Runtime 79, rife.cpp 65 and more.
- rife.cpp got three full planes (YUV 4:4:4, 8 bits), as much as the RGB of the others in fp16. Its network sees the luma only: for the original network the filters of the three colours are added up. That run is with `--off all` and the bilinear filter,
  as the original samples. With 4:2:0, as in most videos, the five lines are 2.57, 2.03, 1.28, 0.89 and 0.73 ms.
- By the timestamps of the GPU 4:4:4 takes 2.36, 1.93, 1.19, 0.91 and 0.73 ms; the rest is submitting and waking up.
- With CUDA (`backend=cuda`) and 4:2:0 the five are 2.48, 1.85, 1.07, 0.78 and 0.64 ms.
- The driver runs the memory at 6.5 GHz for programs with CUDA and at 7 GHz for those with Vulkan.

## Data-centre cards (2026-12-23)

V100, A40, A100, H100 and L40S, driver 580.196.11, `bench --levels`, 1200 frames per level. The build is from before small layers shared tiles among up to 8 waves and before the present
`plain.slang` (both above), so A40 and V100 are faster today.

**The pictures on the H100 and the L40S were wrong** in that build (13.6 to 31 dB to the fp32 network; no RTX 40 card was tried). Since 2026-12-24 both are right: 64.5 dB and more at 1080p, 68.1 at 4K,
with and without matrix steps. The images that kernels write through a buffer over the same memory (`Vulkan::images`) were zeroed with `vkCmdClearColorImage`. From then on the L40S shows such an image as
cleared, whatever is written through the buffer: nearly every map was zero when it was read, and the picture plain grey. On the H100 most such images differed from their buffers too, in half to three quarters of
the texels. On both, leaving out the clear cures it, and barriers, another queue or an allocation of its own do not. Now the images are zeroed through the buffer.
The validation layer (synchronisation, GPU-assisted; on Blackwell) reports only the strips of the output frame, which write different rows of one buffer at once.

One new frame, ms, mean / P95 / P99 / largest (V100 has no matrix steps):

| 1080p | 480 lines, block 3 | 720 lines, block 3 | 720 lines, block 4 |
|---|---:|---:|---:|
| V100 | 4.08 / 4.09 / 4.09 / 4.10 | 4.73 / 4.74 / 4.75 / 4.76 | 5.58 / 5.59 / 5.71 / 5.73 |
| A40 | 0.77 / 0.77 / 0.77 / 0.78 | 0.88 / 0.89 / 0.89 / 0.89 | 1.26 / 1.26 / 1.26 / 1.27 |
| A100 | 1.12 / 1.13 / 1.13 / 1.13 | 1.15 / 1.16 / 1.16 / 1.16 | 1.48 / 1.50 / 1.51 / 1.51 |
| H100, repaired, present kernels | 0.50 / 0.50 / 0.50 / 0.52 | 0.56 / 0.56 / 0.56 / 0.57 | 0.76 / 0.76 / 0.77 / 0.77 |
| L40S, repaired, present kernels | 0.33 / 0.34 / 0.34 / 0.35 | 0.40 / 0.40 / 0.40 / 0.42 | 0.59 / 0.59 / 0.60 / 0.61 |

| 4K | 480 lines, block 3 | 720 lines, block 3 | 720 lines, block 4 |
|---|---:|---:|---:|
| V100 | 4.58 / 4.59 / 4.59 / 4.60 | 5.24 / 5.26 / 5.27 / 5.27 | 6.11 / 6.12 / 6.24 / 6.26 |
| A40 | 1.13 / 1.13 / 1.13 / 1.14 | 1.26 / 1.26 / 1.26 / 1.27 | 1.64 / 1.64 / 1.64 / 1.64 |
| A100 | 1.46 / 1.47 / 1.47 / 1.49 | 1.49 / 1.50 / 1.50 / 1.50 | 1.83 / 1.85 / 1.86 / 1.86 |
| H100, repaired, present kernels | 0.69 / 0.69 / 0.69 / 0.70 | 0.75 / 0.76 / 0.76 / 0.76 | 0.95 / 0.95 / 0.95 / 0.96 |
| L40S, repaired, present kernels | 0.59 / 0.60 / 0.60 / 0.61 | 0.68 / 0.68 / 0.69 / 0.70 | 0.88 / 0.89 / 0.89 / 0.90 |

Share of the time that the memory and the arithmetic would need at the rates of `probe` (`bench --kernels`, `bench/budget.py`; memory / arithmetic, 1080p but for the last column). `--plain` was
measured at 720 lines (V100: the column of its only kernels).

| | 480 lines, block 3 | 720 lines, block 3 | 720 lines, block 4 | `--plain`, 720 lines, block 3 / 4: ms in kernels | memory / arithmetic | 4K, 720 lines, block 3 |
|---|---:|---:|---:|---:|---:|---:|
| V100 | 2 / 7% | 3 / 13% | 3 / 22% | 4.51 / 5.39 | 3 / 13%, 3 / 22% | 6 / 12% |
| A40 | 16 / 4% | 17 / 8% | 17 / 12% | 2.36 / 2.95 | 7 / 3%, 8 / 5% | 33 / 6% |
| A100 | 5 / 2% | 6 / 5% | 6 / 8% | 4.38 / 5.05 | 2 / 1%, 2 / 3% | 12 / 4% |
| H100 | 5 / 3% | 6 / 6% | 6 / 9% | 3.32 / 3.85 | 1 / 1%, 2 / 2% | 12 / 5% |
| L40S | - / 4% | - / 8% | - / 12% | 1.68 / 1.95 | - / 2%, - / 4% | 8 / 6% |

(`budget.py` had 6 MB of cache for A100 and H100; the 96 MB of the L40S hold everything at 1080p, so its count of memory there is zero. The shares of the H100 and the L40S, and the times of kernels below, are of the first build, with the wrong pictures.)

- **The A100 is slow for its size**: behind the A40, and 480 lines take almost as long as 720 (1.12 and 1.15 ms). The ResConvs of blocks 0 to 3 take 248, 203, 144 and 174 us at 480 lines and
  227, 203, 147 and 173 at 720, about two thirds of the kernels, with a bound of 7 us for those of block 0. So the time of these layers does not depend on their work: they wait. Most likely it is
  the few waves per layer (above, "How small layers fill a large GPU"); the change for that came after this build and has not run on an A100. The H100 shows the same: 148 us for block 0 at
  both sizes.
- **The forecast for the L40S held.** From the A40's kernels, made before the L40S ran, the sum of the kernels was to be 0.33-0.66 (480 lines, block 3), 0.37-0.70 (720, block 3),
  0.53-0.88 (720, block 4) and 0.98-1.34 ms (all lines, block 4); it is 0.43, 0.49, 0.69 and 1.02, measured with the wrong pictures.

## Without a matrix unit

Older NVIDIA and AMD GPUs, Intel, later browsers and Metal: `plain.slang`. Tesla V100 (Volta, 2017, driver 580.196.11), 1080p, `bench --levels` with the half-size features of above, 1200 frames per level, ms:

| one new frame | before | mean | P90 | P95 | P99 | max | memory | arithmetic |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 360 lines, block 3 | 3.84 | 0.90 | 0.91 | 0.91 | 0.92 | 0.92 | | |
| 480 lines, block 3 | 4.06 | 1.00 | 1.00 | 1.01 | 1.01 | 1.04 | 9% | 18% |
| 720 lines, block 3 | 4.71 | 1.19 | 1.21 | 1.21 | 1.22 | 1.22 | 10% | 32% |
| 720 lines, block 4 | 5.55 | 1.65 | 1.70 | 1.70 | 1.71 | 1.72 | 10% | 46% |
| all lines, block 4 | 8.50 | 2.74 | 2.80 | 2.80 | 2.81 | 2.82 | 15% | 63% |

Shares: of 900 GB/s and of the 28.3 TFLOPS that its 80 processors have in fp16. With its matrix steps left out (`bench --plain`), 720 lines, block 3 / 4: Radeon 780M 6.4 / 8.7 -> 5.9 / 8.4 (with them 4.5 / 7.4),
Adreno 840 12.5 / 14.5 -> 5.5 / 7.6 (4.2 / 6.2), NVIDIA A40 2.48 / 3.05 -> 0.94 / 1.32
(0.74 / 1.10),
Quadro RTX 6000 3.58 / 4.36 -> 1.08 / 1.52 (0.88 / 1.42).

- **What was slow.** A lane computed all outputs of one pixel: block 0 had 60 lanes for a GPU that holds 160,000, each with 108 loads one after the other, and every value of a filter was loaded for a single
  multiply-add. Now a lane computes 4 pixels times 8 channels, so a value of the map serves 8 sums and one of the filter 4 (the register tiles of [CLBlast](https://github.com/CNugteren/CLBlast)'s matrix
  product); up to 32 lanes share a sum and add up in group memory; and a load takes 16 bytes. The ResConvs of block 0 take 135 instead of 1140 us at 720 lines, those of block 3 180 instead of 811.
- **Pointers.** NVIDIA's driver checks the bounds of a bound buffer in the code of the kernel, ten instructions per load. Through buffer addresses there are none: 8% of a frame.
  Adreno and AMD keep bound buffers. On a Radeon 780M pointers make the ResConvs of blocks 0 to 2 up to 28% slower and layers of the encoder up to 19% faster, whole frames take the same time or up to 4% more. The images and
  constant registers of Adreno take 10 to 22% more there.
- **Arm: through the texture unit.** Per clock a core of a Mali loads 16 bytes of a buffer, for one lane, and several texels of 16 bytes. So `plain.slang` reads maps and filters there through images over the same buffers (`TEXELS`,
  `Device::texels`), a new frame takes a seventh to a twentieth of the time (docs/android.md). Its lanes share a sum only where a layer has too few of them for the cores: another wave computes while one waits. With 8 rows per lane each texel serves twice as many
  sums, but the registers do not suffice on the older cores (G57: 12 instead of 35 billion multiply-adds per second in the ResConvs of block 3).
  A linear image needs two rows: of one with a single row Arm's drivers give a wrong pitch. On a Quadro RTX 6000 images take 1.3 to 1.5 times as long as pointers.
- **A loop that AMD's compiler left.** In networks with means as inputs `encoder.1` has sums in fp32 (`plain_lrelu_wide`). The driver was asked to unroll its loops, left one, and the kernel chose the values of the map
  by comparing indices, with 1880 `v_cndmask_b16`: 2.99 instead of 0.43 ms at 720 lines. Now Slang unrolls them (`CONSTANT_FILTER` in `kernels.txt`). The other plain kernels gain nothing from that.
- **How near it is.** Block 4 multiplies at 27 of 28.3 TFLOPS. The ResConvs of block 0 need 17 us each and would need 2 for the arithmetic: a launch with its barrier takes 1.6, the rest is waiting for loads and
  for the sums of others. Small kernels in CUDA on the same card end at 10. Reading the filter of the next layer ahead saves 2.5% of a frame, which is not in.

That loop on a Radeon 780M, driver 26.12.1 on Windows, 2026-12-26, 1080p, 2.7 GHz, a network with means as inputs and 4 ResConvs in block 4, not the bundled one: one new frame, `bench --plain --levels`, old and new in turn, 200 frames each (all lines, before: 100), ms, mean / P90 / P95 / P99 / max:

| | before | now |
|---|---:|---:|
| 360 lines, block 3 | 2.63 / 2.71 / 2.72 / 2.75 / 2.76 | 1.93 / 2.00 / 2.01 / 2.03 / 2.08 |
| 480 lines, block 3 | 3.84 / 3.94 / 4.00 / 4.26 / 4.37 | 2.63 / 2.80 / 2.93 / 3.09 / 4.42 |
| 720 lines, block 3 | 6.69 / 6.79 / 6.83 / 6.90 / 7.00 | 4.16 / 4.31 / 4.38 / 4.55 / 4.55 |
| 720 lines, block 4 | 8.16 / 8.26 / 8.32 / 8.41 / 8.44 | 5.64 / 5.84 / 5.88 / 5.95 / 6.07 |
| all lines, block 4 | 16.67 / 16.86 / 16.91 / 17.21 / 17.31 | 11.07 / 11.47 / 11.64 / 11.84 / 11.90 |

The pictures are the same, 64.9 dB and more to PyTorch at 720 and all lines. With matrix steps 720 lines take 3.0 ms with block 3 and 4.3 with block 4. On a Quadro RTX 6000 the plain kernels take 1.2 to 1.5 times as long as those with matrix steps (next table and "Matrix steps as NVIDIA's lanes hold them").

### Without fp16 arithmetic

A driver without `shaderFloat16` gets the plain kernels compiled with `NO_FP16`, as browsers do (`ALSO_FP32` in `kernels.txt`): values stay fp16 in memory, registers and group memory hold fp32. Memory traffic is therefore the same.
A tile in group memory takes twice the bytes, so the ResConvs of block 4 have smaller tiles and compute 1.8 times as many products.

Quadro RTX 6000, driver 550.120, 2026-12-26, plain kernels, 1080p, one new frame, both in turn, 2 x 100 frames, ms, mean / P95 / P99:

| | fp16 | fp32 |
|---|---:|---:|
| 360 lines, block 3 | 0.66 / 0.66 / 0.67 | 0.74 / 0.74 / 0.74 |
| 480 lines, block 3 | 0.78 / 0.79 / 0.79 | 0.92 / 0.93 / 0.93 |
| 720 lines, block 3 | 1.12 / 1.15 / 1.16 | 1.30 / 1.34 / 1.34 |
| 720 lines, block 4 | 1.40 / 1.44 / 1.44 | 1.73 / 1.75 / 1.76 |
| all lines, block 4 | 2.66 / 2.73 / 2.74 | 3.24 / 3.32 / 3.33 |

At 720 lines, block 4, a frame uses 11% of the memory's bandwidth and 7% of the arithmetic, with fp16 13% and 8%: as above, most of the time is waiting for loads and for the sums of others. Of the 0.32 ms more, the ResConvs of block 4
take 0.12. A Radeon 780M (driver 26.12.1, Windows) needs 6 to 11% more than with fp16: 2.07 instead of 1.93 ms at 360 lines, block 3, 6.06 instead of 5.59 at 720 lines, block 4.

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

The vectors that land on a block of the new frame arrive in another order every time, so `memc_land.slang` keeps them sorted: until 2026-12-24 the choice depended on the order, and now and then a match that had
not been measured yet was read from the frame before. Blocks of the picture changed from run to run, by up to 168 grey levels in a film. The sorted lists cost 0.03 ms on the Quadro, and the distance to the true frames is
the same (26.88 and 26.86 dB, 41 frames of a film).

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

NVIDIA A40, 1080p, one new frame and one output frame, 1200 frames each, ms:

| level | before | mean | P90 | P95 | P99 | max |
|---|---:|---:|---:|---:|---:|---:|
| 360 lines, block 3 | 0.71 | 0.55 | 0.55 | 0.56 | 0.56 | 0.56 |
| 480 lines, block 3 | 0.77 | 0.61 | 0.62 | 0.62 | 0.62 | 0.62 |
| 720 lines, block 3 | 0.88 | 0.74 | 0.75 | 0.75 | 0.75 | 0.76 |
| 720 lines, block 4 | 1.26 | 1.10 | 1.10 | 1.10 | 1.11 | 1.11 |
| all lines, block 4 | 2.00 | 1.85 | 1.86 | 1.86 | 1.87 | 1.87 |

A Quadro RTX 6000 (Turing) gains 5% at 360 lines, 1% at 480 and nothing above: there, layers that already have 1.25 waves per `Device::busy` get slower when waves share tiles, so
only smaller ones share on GPUs of that size. The 64-wide kernels of Adreno are not concerned.

### Why the GPU does not choose by a measurement at every start

A new GPU could time the candidates by itself and keep the fastest, instead of following rules and the number of its vendor. Tried on 2026-12-25 with whole frames in one process: 1080p and 4K, 11 levels, every candidate in turn,
6 times 4 frames, the median; 20 repeats. Another candidate replaces the present choice only if it is 3% faster, as two copies of the same program can differ by almost as much in every repeat.

| | Quadro RTX 6000, 550.120 | A40, 580.196.11 | L40S, 580.196.11 |
|---|---|---|---|
| rules for waves and tiles: gain of the best other one, over all levels | 0 to 1.1% | 0 to 1.4% | 0 to 2.4% |
| loss with the worst one, all lines of 4K, block 4 | 33% | 34% | 10% |
| plain kernels with bound buffers instead of pointers | 1.8% faster to 4.6% slower | 2 to 6% slower | 2 to 9% slower |
| leaves the present choice, quiet GPU (matrix and plain kernels) | 0 of 440 | 0 of 440 | 0 of 440 |
| the same right after a pause of the GPU, matrix kernels | 39 of 60 | 3 of 30 | 29 of 30 |

- So it finds what the rules say, and errs when the clock is still rising, by up to 4.8% of a frame. One repeat takes 0.06 to 1.5 s; the kernels of four other rules 2.3 s more on the Quadro with an empty cache.
- The number of the vendor would go in one condition (`addresses`), for more code than that. How NVIDIA's lanes hold a matrix (`filter_rows`) is asked from the GPU already.
- **Arithmetic** can be asked with exact values instead of times. On the Quadro 1018 of 1024 sums of fp16 pairs were wrong and 64 of 64 values cut off, as the vendor's number says. With 580.196.11 all are right, at the speed of
  fp32: nothing to gain from a kernel more at every start.
- The best cut for every layer by itself, timed inside of frames, gains more, but compiles 140 to 240 more kernels and errs beside other programs. So a person starts that, once: next section.

FFTW and CLBlast measure too, [FFTW](https://www.fftw.org/doc/Words-of-Wisdom_002dSaving-Plans.html) when a program asks for it, [CLBlast](https://github.com/CNugteren/CLBlast/blob/master/doc/tuning.md) in a tuner run by hand.

### Tuning

`rife device.tune` (`rife_tune`, `src/engine/vulkan/tune.cpp`) looks for the best cut of every layer on the GPU itself, for all levels at 1080p and 4K:

1. New frames until the clock has settled. Then every way in turn, there and back, two frames each, 12 to 40 rounds, with a timestamp behind every launch. The present cut is timed twice per round.
2. A layer takes another way only if the first half of the rounds picks it and the second half confirms it: 1% faster in the median, and faster in three of four rounds.
3. Whole frames of both kinds in turn, 1 2 2 1. Where a level is slower, or its picture differs by less than 60 dB, its cuts go and everything is compared again. If no level gains 1%, all stays as it was.
4. If a fifth of the frames of the present kind are more than 5% off their middle, other programs use the GPU: `RIFE_BUSY`, nothing is kept. A program that loads the GPU evenly slows both kinds alike and is not noticed.

The result is `tuned-<UUID of the GPU>.txt` beside the checks: driver, version and kernels that it is for, the cut of every layer by kind, channels and size of its map, and what the levels gain. `rife_open` reads it. A film of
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

P95 and P99 fall with the mean. A film starts as fast as before, and the cache grows from 2.0 to 2.6 MB on the A40.

## Matrix steps as NVIDIA's lanes hold them

The engine for CUDA ([cuda.md](cuda.md)) needed 0.98 ms where this one took 1.36 (Quadro RTX 6000, 1080p, 720 lines, block 4), and its ResConvs of block 4 less than half the time. One such ResConv
(24 channels, 192 x 336 pixels) alone in a kernel, us, 1000 runs each:

| | us |
|---|---:|
| as it was: step 16 x 16 x 16, map in chunks of 16 channels, filter [output][input] | 41.8 |
| all channels of a pixel side by side in the map | 41.6 |
| filter [input][output] | 36.0 |
| and the step 16 x 8 x 16 | 30.2 |
| and 16 x 8 x 8 | 25.0 |
| and residual and output in pairs of fp16 | 23.2 |
| CUDA, in a frame | 22 |

- **The place of the channels in the map does not matter**, a load of 16 bytes is one piece either way.
- **The order of the filter does.** A lane holds a few values of each matrix, and which ones is the driver's choice (`places.slang` asks). On Turing it holds neighbouring outputs of one input, and a filter
  stored by outputs made it collect them one by one. On A40, L40S and Blackwell it holds neighbouring inputs of one output, and the filter stays as it was: `FILTER_ROWS` in `matrix.slang`.
- **24 channels do not fill 32.** With 16 x 16 x 16 a layer from 24 to 24 channels computes 32 to 32. Smaller steps compute what is asked for, 9 / 16 of it. All these cards gain from that; the next
  section has the rule.
- **The encoder** on Turing fills the registers of its lanes itself, from pairs in group memory: 150 -> 124 us. Elements of a matrix can be written one by one, so this extension allows it too. On A40 and L40S that is
  12% slower than the driver's loads, so they keep the old kernel.
- The number of waves per tile and of tiles per wave (`Network::conv`) was measured again inside of frames, on Turing and on the later cards, which want others. Repeating a layer
  from the cache picks cuts that are not the best in a frame.

A new frame and one output frame at 1080p, `bench` before and after and `bench_cuda` in turn, forwards and backwards, 1,700 to 17,000 frames per value, 2026-12-25, ms, mean / P95 / P99. Shares
of what `probe` reaches on the card:

| | | MB | before | now | CUDA | now: memory, cache, sums |
|---|---|---:|---:|---:|---:|---:|
| Quadro RTX 6000 | 360 lines, block 3 | 69 | 0.573 / 0.577 / 0.579 | 0.533 / 0.538 / 0.540 | 0.502 / 0.507 / 0.513 | 21%, 18%, 3% |
| | 480 lines, block 3 | 75 | 0.678 / 0.685 / 0.706 | 0.615 / 0.621 / 0.624 | 0.594 / 0.598 / 0.617 | 19%, 25%, 5% |
| | 720 lines, block 3 | 94 | 0.904 / 0.913 / 0.915 | 0.794 / 0.805 / 0.807 | 0.753 / 0.760 / 0.764 | 19%, 34%, 9% |
| | 720 lines, block 4 | 172 | 1.423 / 1.434 / 1.438 | 1.076 / 1.087 / 1.097 | 1.013 / 1.024 / 1.028 | 26%, 53%, 12% |
| | all lines, block 4 | 326 | 2.611 / 2.655 / 2.663 | 1.829 / 1.839 / 1.847 | 1.718 / 1.742 / 1.753 | 28%, 66%, 15% |
| A40 | 360 lines, block 3 | 68 | 0.553 / 0.557 / 0.560 | 0.514 / 0.518 / 0.521 | 0.484 / 0.486 / 0.487 | 23%, 15%, 4% |
| | 480 lines, block 3 | 75 | 0.613 / 0.617 / 0.620 | 0.584 / 0.588 / 0.590 | 0.552 / 0.554 / 0.556 | 22%, 19%, 6% |
| | 720 lines, block 3 | 93 | 0.740 / 0.745 / 0.747 | 0.722 / 0.726 / 0.729 | 0.675 / 0.678 / 0.680 | 23%, 31%, 11% |
| | 720 lines, block 4 | 132 | 1.095 / 1.101 / 1.103 | 0.965 / 0.971 / 0.974 | 0.887 / 0.890 / 0.892 | 24%, 48%, 13% |
| | all lines, block 4 | 325 | 1.874 / 1.888 / 1.894 | 1.633 / 1.646 / 1.653 | 1.493 / 1.504 / 1.510 | 35%, 62%, 18% |
| L40S | 360 lines, block 3 | - | 0.305 / 0.307 / 0.308 | 0.284 / 0.286 / 0.287 | 0.273 / 0.274 / 0.275 | in the cache, 13%, 3% |
| | 480 lines, block 3 | - | 0.330 / 0.332 / 0.333 | 0.321 / 0.323 / 0.324 | 0.302 / 0.304 / 0.304 | in the cache, 20%, 6% |
| | 720 lines, block 3 | - | 0.392 / 0.394 / 0.394 | 0.381 / 0.383 / 0.384 | 0.358 / 0.359 / 0.360 | in the cache, 29%, 10% |
| | 720 lines, block 4 | - | 0.574 / 0.578 / 0.579 | 0.519 / 0.521 / 0.522 | 0.471 / 0.473 / 0.473 | in the cache, 43%, 12% |
| | all lines, block 4 | 156 | 0.942 / 0.948 / 0.951 | 0.849 / 0.854 / 0.857 | 0.740 / 0.749 / 0.754 | 5%, 55%, 17% |

The L40S keeps the maps in its cache of 96 MB. The memory traffic is the same as before and so are the pictures, 64.5 to 65.1 dB.

What it means for other GPUs, whose kernels are unchanged:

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
film of 4K and 10 bit from 24 to 60 fps at 720 lines, block 3. Beside it another program draws a 4K picture with tone mapping (3.7 ms when it is alone) or a panel of 1200 x 800 (0.6 ms), one of them
every 8 ms; ms from its call to the end, mean / P95 / P99 / largest of two rounds:

| | 4K picture | panel | new frames of an interval of 41.7 ms, mean / P95 |
|---|---:|---:|---:|
| no gap | 8.0 / 18.4 / 19.3 / 20.9 | 2.2 / 6.9 / 8.3 / 11.0 | 31.0 / 37.9 |
| pieces, gap 0.001 | 6.0 / 11.2 / 13.5 / 17.2 | 1.3 / 3.9 / 5.5 / 7.9 | 33.9 / 38.4 |
| gap 0.4 | 4.4 / 6.9 / 8.0 / 9.6 | 1.0 / 2.7 / 3.8 / 5.0 | 43.9 / 49.1 |
| engine on the queue that draws, full load | 12.3 / 13.0 / 13.2 / 13.2 | 11.3 / 11.8 / 12.1 / 13.9 | |

- Pieces alone cost 9% at the pace of a film and 16% under full load, a gap of 0.4 costs 42% and 137%. So it is for the moments when something else needs the GPU, a window that is resized for example.
- On a Quadro RTX 6000 with Linux there is less to win. All lines and block 4, a 4K picture that takes 2.8 ms alone: 3.8 / 5.1 / 5.3 / 5.4 ms without a gap, 3.4 / 4.4 / 5.0 / 5.2 with 0.4, and new frames
  take 34% longer.
- Tried without effect: `VK_KHR_global_priority` with LOW, which the driver accepts; pieces that are submitted one behind the other without waiting. The driver tells Windows that it can stop computing at
  the end of a submission only.

## How busy the Quadro RTX 6000 is

Kernels of one new frame and one output frame, from `bench --kernels` and `bench/budget.py --cache 6`. Shares of what `probe` reached on this card at the same clock: memory 639 GB/s
read and 612 written, 2.33 TB/s from the cache, 167 TFLOPS of matrix steps on registers and 15.7 of plain arithmetic, 466 and 251 billion samples per second (up to 4 bytes, 8 bytes).
Limit: the longest of the four, summed over the kernels.
Measured before the small layers shared their tiles among three waves, which takes 0.05 ms off the first frame and off the second, before the local correction, and before the
planes of the output frame took turns.

| | 480 lines, block 3: us | memory | cache | sums | sampler | limit | all lines, block 4: us | memory | cache | sums | sampler | limit |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| lumas, coefficients | 50 | 37% | | | 24% | 20 | 58 | 37% | | | 14% | 22 |
| encoder | 84 | 4% | | 21% | 5% | 17 | 346 | 10% | | 24% | 6% | 83 |
| inputs of blocks 0-3 | 50 | 58% | | | 8% | 29 | 148 | 99% | | | 12% | 146 |
| block 0, convolutions | 118 | 15% | 9% | 1% | | 17 | 133 | 11% | 36% | 4% | | 47 |
| block 1, convolutions | 97 | 5% | 18% | 2% | | 18 | 197 | 2% | 32% | 5% | | 64 |
| block 2, convolutions | 106 | 3% | 37% | 4% | | 40 | 238 | 2% | 64% | 9% | | 152 |
| block 3, convolutions | 135 | 2% | 41% | 6% | | 55 | 379 | 5% | 76% | 11% | | 289 |
| block 4, input + entry.0 | | | | | | | 401 | 28% | | 52% | 23% | 208 |
| block 4, other convolutions | | | | | | | 1185 | 21% | 89% | 14% | | 1052 |
| correction of the flow | 70 | 40% | | | 49% | 38 | 125 | 72% | | | 27% | 90 |
| output frame | 93 | 42% | | | 68% | 63 | 220 | 49% | | | 33% | 108 |
| **frame** | **745** | 19% | 17% | 4% | 16% | 298 | **3463** | 23% | 46% | 15% | 7% | 2260 |

- **Large convolutions wait for their operands.** Every matrix step loads 512 bytes of filter, and 512 of the map per two steps, from the cache: with both loaded this card does 18.5 of its 167 TFLOPS.
  A loaded tile of the map serves two steps, one of the filter a single one.
- **Small convolutions wait for themselves.** Block 0 at 480 lines had 24 waves for 72 processors with room for 2304, and each loaded 27 times, one load after the other; three waves per tile now
  load 9 times each, up to eight since then (below). A launch with its barrier alone
  takes 1.0 us of the 12 that such a layer takes.
- **The planes of the output frame take turns**, 64 rows at a time, so that the second one finds flow and mask in the cache: 20 instead of 25 MB with block 3, 30 instead of 45 with block 4, by the count
  of `budget.py`. Here the kernel then keeps the memory busy for 34 and 37% of its time instead of 42 and 52, and is as fast as before and 5% faster; on a Radeon 780M whole frames are 0.3 to 2.1% faster.
- Tried without gain: more waves in a group of the encoder (8 instead of 4: 7 to 9% slower, 16: 40%); the coefficients of the output's filter in strips beside the small convolutions, which leave most
  of the card idle (at most 0.7% of a frame, on the 780M nothing).
- If whole kernels could overlap, the frames would take 0.14 and 1.60 ms; if nothing overlapped, 0.42 and 3.18 ms.
