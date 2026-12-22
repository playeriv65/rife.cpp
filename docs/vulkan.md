# The Vulkan engine

`src/engine/shaders` has the kernels (Slang) and `args.h` the data layout, `src/engine/vulkan` the host side: `vulkan` is a thin layer over the API that owns what it makes,
`weights` packs the layers in the order of the kernels, `network` prepares the launches, `engine` moves frames in and out. `bench` measures all of it (bench/README.md).

- The network sees the luma of a frame, resized to multiples of 128 with a triangle filter (`reduce.slang`); width and height may be scaled a little differently.
- The planes of the output are sampled from the planes of the frames, with flow and mask enlarged from the maps of the blocks to the pixels of each plane (`output.slang`, `flow.slang`); chroma planes keep
  their place relative to the luma. The model file names the filter. For the cubic B-spline `coefficients.slang` prepares every new frame, and four bilinear samples make one of its 16 taps.
- Before that `correct.slang` makes the flow fit the two frames better, on their full-size luma: steps of least squares at 1/2 and 1/1 resolution, from 1/4 on if the frame has 1.8 times the
  lines of the network's picture or the flow comes from three blocks only. At times other than 0.5 only if that picture has fewer pixels than the frame.
- For a picture of up to 512 lines all outputs between two frames come from one run of the network and the correction, in the middle (`Network::time_of_run`); `output.slang` moves flow and mask to
  the time of the output. The engine keeps the last run, so 24 frames per second shown at 60 need one run per frame, not two. LPIPS is that of two runs, FloLPIPS 5% higher (656 frames).
- Launches are prepared once per slot, pair of slots and exit. A new time changes 4 bytes of the arguments.
- Needed: Vulkan 1.3, fp16 in arithmetic and storage buffers, scalar block layout, extended formats of storage images. Used where the driver has them: `VK_KHR_cooperative_matrix` with a fp16 step of
  16 x 16 x 16 or 64 x 64 x 16, the cubic filter and the on-chip memory of Qualcomm. Without the matrix step, and on Intel, `plain.slang` and `planes.slang` compute the convolutions.
- Intel's matrix steps (8 x 8 x 16 on Arc A, 8 x 16 x 16 on Xe2 and Xe3) have kernels too, tested in emulation only. `RIFE_MATRIX=1` in the environment turns them on.

# Measured

## OnePlus 15 (2026-12-22)

Snapdragon 8 Elite Gen 5 (SM8850), Adreno 840, Android 16, driver build 114a4db556. Luma + Catmull-Rom baseline weights (epoch 100), DAVIS `bear`, one new
frame (its encoder) + one output frame, ms on the GPU, the exits measured in turn:

| | 720p | 1080p | 720p budget: bound / expected | ncnn, 720p / 1080p | PSNR to the fp32 network, 720p / 1080p |
|---|---:|---:|---:|---:|---:|
| B4 | 6.63 | 14.2 | 4.0 / 5.3 | 71.6 / - | 61.2 / 62.0 dB |
| B3 | 3.72 | 7.48 | 2.7 / 3.5 | 38.1 / - | 61.2 / 62.0 dB |
| B2 | 2.57 | 5.04 | 1.7 / 2.2 | 27.9 / 57.6 | 61.0 / 61.6 dB |

- These are times at 1200 MHz, the phone's normal maximum (`phone.sh mode fixed`; `default` gives the same). Under permanent load it settles at 725 to 824 MHz (below). Submitting and waiting adds 0.4 ms.
- ncnn: Vulkan, released lite, new encoding + interpolation, 2026-12-15. With fused warps, 720p B3
  had come down to 28.8 ms. The GPU clock of those runs was not recorded; if the 725 MHz cap described below was already active, they are up to 1.65 times too
  slow. The Radeon 780M at 1.4 GHz takes 16.9 / 7.9 / 5.5 ms at 1080p (HIP kernels of the research repository).
- Frames were RGBA8 images in GPU memory before and after, and the network's picture had their size; decoding and display are not included.

## Right numbers

- `tests/test_engine.py` runs the kernels on lavapipe (Mesa's Vulkan on the CPU) with the matrix step and the filters written out. No phone or GPU.
- Other clips on the phone, output frame at B4 / B3 / B2 in dB: parkour 1080p 57.9 / 58.4 / 55.9, frame step 4 48.2 / 48.4 / 47.6, bmx-bumps step 4 48.6 / 47.4 /
  47.0, 720p t = 0.2 61.1 / 61.0 / 60.8, E1 with random weights 55.2 / 57.6 / 57.8. The CUDA and HIP kernels lose the same 10 dB on the clips with large motion.
- What remains are fp16 sums (this matrix step has no fp32 ones) and the 8-bit weights of the sampler: computed samples (define `EXACT`) give 63-66 dB.
- The first start compiles for 40 s, 3 s per matrix kernel; the cache of pipelines makes later ones immediate.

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
without an error, on-chip images need the size and alignment of `VkTileMemoryRequirementsQCOM`.

## Where the time goes, ms at 720p / 1080p

| | encoder | block inputs | coarse convolutions | block 4 input + entry.0 | block 4 ResConvs | last | output frame |
|---|---:|---:|---:|---:|---:|---:|---:|
| B2 | 0.95 / 2.13 | 0.32 / 0.67 | 1.23 / 2.04 | | | | 0.11 / 0.25 |
| B3 | 0.95 / 2.13 | 0.56 / 1.20 | 2.14 / 3.96 | | | | 0.12 / 0.26 |
| B4 | 0.96 / 2.13 | 0.56 / 1.20 | 2.13 / 3.95 | 1.06 / 2.33 | 1.53 / 3.63 | 0.29 / 0.69 | 0.17 / 0.39 |

What limits it: the encoder and block 4 the arithmetic rate (they run at 65-75% of it), the block inputs memory bandwidth, block 0 and 1 the start and end of short launches.

## Under permanent load

1080p, 200 s per exit, one after the other (B4, B3, B2, then the same in the other mode), phone on the charger, battery at 31 C at the start:

| | GPU ms per frame | clock | GPU / shell / battery at the end |
|---|---|---|---|
| `default`: B4 | 14.2 for 30 s, 18-19 after 60 s, 19.9 from 120 s on | 1200, then 824 MHz | 87 / 43 / 35 C |
| `default`: B3, B2 | 10.4, 6.94 from the start | 824 | 84 / 46 / 40 C |
| `fixed`: B4 | 20.0, 22.0 after 140 s | 824, then 725 | 81 / 47 / 41 C |
| `fixed`: B3, B2 | 11.4, 7.54 | 725 | 73 / 46 / 42 C |

- After 30 s the GPU itself is at 104 C and its clock falls; then OxygenOS caps the clock by the temperature of the shell, 824 MHz at about 43 C, 725 at 47. The caps
  hold until the shell is below about 41 C, one and a half minutes after the load in this case; then it is 1200 MHz again.
- On the first evening the phone was at 23 C and still capped at 725 MHz, after 11 days without a restart. A restart removed it. `bench` prints the clock with every
  measurement for this reason (the shell may not read the kernel's counter).
- The modes of `phone.sh` change none of this: neither OxygenOS' high performance mode nor Android's fixed performance mode with the thermal status held at 0.
- Playback, 30 to 60 fps at 720p: B4 takes 12.1 ms of every 33.3 (B3 7.1, B2 4.1), at a lower clock that the phone chooses, and the phone cools down meanwhile.

Next steps, in the order of expected gain (estimates from the budget, not measured):
1. E1 weights (4 instead of 8 ResConvs in blocks 0-3): B4 6.05, B3 3.11, B2 2.17 ms at 720p, measured with random weights.
2. Block 4 input: its filter does not fit the constant registers; a variant that does was 0.27 ms faster at 720p (wrong numbers, only a timing).

## The network's picture smaller than the frame, 1080p frames, ms at B4 / B3 / B2 (2026-12-22)

| lines of the picture | Radeon 780M | OnePlus 15 |
|---:|---:|---:|
| 1080 | 17.1 / 8.7 / 6.2 | 14.1 / 7.3 / 4.9 |
| 720 | 8.7 / 4.7 / 3.5 | |
| 480 | 4.9 / 3.0 / 2.4 | 4.0 / 2.5 / 1.8 |

RTX PRO 6000 Blackwell (Server), one new frame and one output frame, 1080 lines, on a card that also trained: 1080p 8 bit 1.5 / 0.8 / 0.6 ms, 4K 10 bit 1.8 / 1.2 / 0.75 ms.
