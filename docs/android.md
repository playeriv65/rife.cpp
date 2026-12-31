# Android

Build: `bench/README.md`; with the DSP of a Snapdragon: `docs/hexagon.md`. Measured on the OnePlus 15 (SM8850, Adreno 840, Android 16) on 2026-12-22.

## Frames in buffers of the system

`rife_frame.buffer` takes the `AHardwareBuffer` that a video decoder has filled, `rife_output.buffer` one to show or to draw from. No copy passes through the CPU. `src/engine/vulkan/android.cpp`.

- **In**: any 4:2:0 format that the GPU can sample, 8 or 10 bits, the decoder's own compressed ones too; matrix and range come with every buffer, so an engine can go from one film to the next, also when another decoder with another layout of its buffers made that one. `full_range` is for a
  buffer that does not name its range. The buffer may be larger than the frames that are given (`rife_video`), decoders
  round its size up; the frame lies in its top left corner;
  if those that come back are smaller, it is scaled down first. That is how a 4K film should play on a phone: its screen has 1272 lines, so frames of 2160 lines cost 1.8 W more and nobody sees them.
- **Out**: by the matrix and the range of the first of the two frames, `R8G8B8A8_UNORM`, or `R10G10B10A2_UNORM` for more than 8 bits, with the usage `GPU_DATA_BUFFER`. This phone gives nothing with two planes that a kernel can write to. If width and height are
  exchanged, the frame is turned by 90 degrees clockwise: held sideways, the screen can show it as it is. If it is not, the display controller cannot turn it and the system draws every picture with the GPU:
  0.2 W more, and the GPU's clock goes up.
  A kernel writes whole blocks of 16 x 16 pixels of that buffer: the GPU keeps it compressed, and with blocks that two groups share the turned output of 1272 lines took 1.3 ms at 1200 MHz instead of 0.3.
- **RGBA** (`rife_video.order`, up to 16 bits): in and out are `R8G8B8A8` with the bytes of the samples, two texels for a pixel of more than 8 bits (`R10G10B10A2` would end at 10). They are copied, not
  sampled: 0.8 ms for a new frame of 1280 x 718 with 8 bits on the OnePlus 15, 0.9 with 10, 0.6 for 4:2:0 (at time 1/2 and near it, so with a shared run of the network).
- Checked by `bench/buffers.cpp`, and with frames of a 1080p and a 4K film on all levels, turned or not: against the way through the CPU, converted to RGB, no value is off by a whole code.

## The library for apps

`android/` ([README](../android/README.md)) packs one library for Kotlin and Java, `librife_jni.so`, made by `cmake/android.cmake`. arm64 only, as the engine has not been built for phones with 32 bits; `Rife.isSupported` is false where the library is missing.
An emulator or a Chromebook with x86-64 would need another 0.6 MB; add `x86_64` to `abiFilters` for it. What makes it small, bytes in an APK on 2026-12-29:

| | bytes | what it costs |
|---|---:|---|
| `librife.so` of the release with its kernels compressed | 1,090,629 | |
| the engine and its functions for Kotlin in one file; without the network on the processor, CUDA, tuning and measuring; without the kernels for the matrix units of AMD, NVIDIA and Intel, 8 bits, NVIDIA's pointers and the DSP | 777,597 | nothing: no phone and no function of the package reaches them |
| `-Oz` | 714,148 | the processor only copies pictures |
| files without the streams of C++, and no names of C++ in the message of a crash | 600,524 | `_ZN7Failure` in place of `Failure` |
| `-flto`, equal functions once | 566,284 | the link takes a minute |

The kernels are 325 KB of that. Exceptions stay: the engine reports every error by them, their tables are 60 KB.

- **Two packages**: `rife-android`, and `rife-media3` with the effect for Media3, which uses the public functions of the first one only.
- **Who has it as a dependency** gets no permission, no network, no Google service and no code but this, `kotlinx-coroutines-core`, `androidx.annotation` and the library of Kotlin. The model is not in it.
- **F-Droid** accepts packages with compiled code of a free license from Maven Central and JitPack, but no `.aar` or `.so` among the sources of an app ([inclusion policy](https://f-droid.org/docs/Inclusion_Policy/), `allowed_repos` in its
  [scanner](https://gitlab.com/fdroid/fdroidserver/-/blob/master/fdroidserver/scanner.py)). The library is the same, byte for byte, when it is built in another folder: it has no build id and no path. From source it needs the NDK and
  the compiler Slang, a program of the Khronos Group under Apache-2.0 with LLVM exceptions, which CMake downloads and checks.
- `LICENSE` and `NOTICE` lie in the package.

Measured on the OnePlus 15 on 2026-12-29, level `QUALITY`, the phone not cooled:

| | |
|---|---:|
| in the arm64 APK of an app with other native libraries, R8 on: both packages together | 572 KB |
| `Rife.warmUp`, once for a model and a driver | 2.4 to 3.1 s |
| first new picture of a process, 1024 x 576: after `warmUp`; without its cache | 0.18 s; 0.6 s |
| a new picture between two bitmaps of 1024 x 576: mean, P95, P99, max | 4.3, 5.0, 18, 29 ms |
| 50 bitmaps of 1024 x 576 to 99 by `frames`, which also looks for cuts; by single calls | 0.34 s; 0.28 s |
| memory of the process, of which 26 MB graphics | 170 to 200 MB |
| Media3, 10 s of 1080p from 30 to 60: export without the effect; with it | 2.1 s; 5.1 s |

- With RGB networks and shared memory, which came after that table, `librife_jni.so` takes 666 KB compressed (0.2.3).
- **Slow motion** through Media3: at a quarter of the speed every one of 1139 frames came 16.7 ms after the one before.
- **HDR** through Media3 (PQ, and HLG from an AV1 file): in flat patches a new frame is at most 1.1 of 1023 away from its neighbours, 0.1 on average, a ramp has no larger steps than in the given frames, and the
  file keeps its curve, BT.2020 and the data of the mastering display. An HDR frame is computed as RGB of 16 bits.
- HLG in HEVC cannot be edited with Media3 on this phone, with or without the effect: the phone puts a tone mapper of its own behind the decoder, whose output Media3 cannot draw.

## In an app

An ordinary app may use both the DSP and the limit for the GPU's clock: tried with `bench` as an app (`bench/app`, target 36, no permission) on 2026-12-22. 1080p, 720 lines, block 4, 24 to 60: 9.5 ms per source
frame, of 41.7, 15.9 at 700 MHz, the same pictures as from the shell. SELinux refuses it the device files of the DSP (`/dev/fastrpc-cdsp`); Qualcomm's library then gets them from a service of the system,
`vendor.qti.hardware.dsp.IDspService`. On a phone without that service, or whose `/vendor/etc/public.libraries.txt` lacks `libcdsprpc.so`, the GPU works alone. The app needs

- `<uses-native-library android:name="libcdsprpc.so" android:required="false" />` in its manifest,
- its libraries unpacked (`extractNativeLibs`), because the DSP's program is read from a file, with `librife_dsp_v81.so` among them.

A program that the app starts from the folder of its libraries, as RIFE Kit does with `rife`, gets the DSP too. The linker does not count it to the app: a file below `/data` follows the rules of the system's programs
(`/linkerconfig/ld.config.txt`), where `dlopen("libcdsprpc.so")` finds nothing. The library then asks `android_load_sphal_library` of the system's `libvndksupport.so`. Without that the speed test timed the GPU alone.

For players: `rife_compare_on_gpu` tells cuts and repeated pictures from frames in buffers, `rife_pass` puts out a frame as it is in the size and format of the new ones. A decoder has few buffers: give a frame's buffer
back soon and show the copy of `rife_pass`, else the decoder stops when the player is paused.

## Power

A player has 41.7 ms per source frame of a film, so the GPU need not run at 1200 MHz. But Qualcomm's Vulkan driver asks for the highest clock whenever it computes (seen in the kernel's trace events), and
Android's performance hints do not change that: a session with a target of 31 ms that prefers efficiency took 3.66 W, without it 3.64 W. What works is a profile that a process may register with the kernel
driver, without root, and a way to keep the Vulkan driver from asking: `rife_options.gpu_megahertz`, next section.

### The clock

What `Vulkan::ask_for_clock` (`src/engine/vulkan/android.cpp`) does, once for each engine, and why. Read in the kernel driver that OnePlus publishes for this phone
([graphics-kernel](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8850/tree/oneplus/sm8850_b_16.0.0_oneplus_15/vendor/qcom/opensource/graphics-kernel)) and tried on it on 2026-12-28 and 29:

- **A limit for the process** (`KGSL_PROP_DCVS_PROFILE`, 700 MHz gives 646). `adreno_set_dcvs_profile` takes one per process, and `EINVAL` answers every later request. While the GPU sleeps it answers 0 and forgets it, so the engine asks
  when the GPU has just worked.
- **The limit is dropped as soon as another program uses the GPU**, and stays dropped after that program has ended, until the GPU has slept for about 80 ms. During a film it never does, so the film ran at 1200 MHz to its end. Half a second of work by
  a second process did it in 14 of 15 films, opening the notifications in some. The app cannot ask again (`EINVAL`), and a new context of the app does not bring the limit back.
- **The Vulkan driver asks for the highest clock** with every submission in which a kernel runs (`KGSL_PROP_PWR_CONSTRAINT`), whatever the queue, its priority, the size of the work or the kind of command buffer. It stops for good
  when the queue has drawn once: a render pass with an attachment that it clears; an empty one, a copy or a blit does not count. So the engine draws 16 x 16 pixels at the start, in the queue that can do both.
- **Then it asks for its own clock**: `KGSL_PROP_PWR_CONSTRAINT` takes a share of the highest clock in percent, as the lowest one for a context. 58% gives 726 MHz where the limit does not hold. Without this the clock falls to 380 MHz between frames,
  and a new frame takes 19 ms instead of 14. After another program the clock comes back by itself in 1 to 3 s
  when the work comes every 17 to 36 ms, as in a film; with one piece of 8 ms every 40 or 50 ms it stayed at 967 MHz or above in the shell, and why is not known.
- GPUs whose clock the kernel sets, not the GPU's own controller, take no percentage. There the engine leaves the driver as it is.
- `VK_QCOM_queue_perf_hint` is made for this; the driver of this phone (0842.21) does not have it.

`bench/clock` checks it with a second process. The clock can be read without root: `kgsl_buslevel` and `kgsl_pwrlevel` in `/sys/kernel/tracing/events/kgsl` carry the
level, 0 for 1200 MHz, 5 for 726 and 6 for 646.

In RIFE Kit on 2026-12-29, 1080p from 24 to 60 with 720 lines and block 4 on GPU and DSP, a second program working for half a second at the start of each of 12 films: none ran at 1200 MHz, 14.1 ms per source frame of 41.7 (P95 22.8, P99 33.3, max 51),
3 of 2407 late, 2.53 W for the whole phone (2.38 to 2.99, six films). With the limit alone every one of them ran at 1200 MHz, at 3.24 W. Ten minutes of playback: battery 30.9 to 31.3 C, glass 32 C, no sample above 726 MHz.

RIFE Kit's browser takes the limit for the process with 700 MHz as the lowest and the highest clock (`WebPages.hold`), because WebGPU is late when a page draws and the clock falls. Another program ends that too, until the GPU has slept. If the app's
player has shown a film before, its limit without a lowest clock stays.

### Measured

The limit of 700 MHz takes a quarter to a third off the power of the whole phone, 2.1 instead of 2.8 W at 1080p with 720 lines and block 4, and no frame is late: a frame of the film then takes 1.6 times as long, of the 41.7 ms that there are
(`bench/screen`, 2026-12-23). What playback takes in RIFE Kit is in [its docs](https://github.com/playeriv65/rife-kit/blob/main/docs/android.md#power).

Below 700 MHz little is left to save (500 MHz: 0 to 0.1 W). What the screen can add: all white it takes the phone to 0.7 W at 96 nits and to 1.6 W at 465 nits.

Tried without gain: sleeping instead of waiting for the DSP with a stopped core takes 0.1 s of CPU time per second instead of 0.2 to 0.3, but no less power, and P99 gets 2 ms longer.

What RIFE Kit takes with this engine: [its docs](https://github.com/playeriv65/rife-kit/blob/main/docs/android.md#what-the-app-adds-to-the-engine).

## An Adreno without matrix instructions

Adreno 732 (Snapdragon 7+ Gen 3), driver 762.36, measured on a Xiaomi Pad 7 on 2026-12-23. It has no `VK_KHR_cooperative_matrix`, so `plain.slang` computes the
convolutions of blocks 0 to 3, `planes.slang` the others. Nobody has run the present `plain.slang` on this GPU.

- The kernels with more than 8 KB of filter in a uniform buffer wrote nothing there, without an error: the ResConvs of block 4, whose picture was wrong (34.5 dB), and with fp32 filters also the
  encoder's. So these layers take launches of 8 or 16 output channels, as with matrix instructions. A small kernel that reads 16 KB computes rightly, so the size alone is not the cause.
- Two things that an Adreno 840 computes wrongly and NVIDIA, AMD and lavapipe rightly: arguments (push constants) indexed with a number that differs between the lanes of a wave, which Vulkan does not allow;
  and an array in group memory whose length is computed from specialization constants, for which the driver reserves too little. Its length has to be a constant of its own.
- **fp16 is the slow arithmetic**: `fma` on fp16 reaches 0.31 TFLOPS, on fp32 1.45. An Adreno 840 has it the other way round, 7.2 and 3.7. The ResConvs run at 0.24 TFLOPS and the encoder at 0.23, close to
  that limit.

Maps and filters lie in buffers there: maps as images gain 3% at most, filters as images or in constant registers make a frame 1.3 to 3 times as long (2026-12-23). Next: multiply and add apart instead of `fma`, which may be what the driver has to imitate in fp16, and sums in fp32. On an Adreno 840 without its matrix instructions
the first changes nothing, and the second takes 5% longer.

## Phones and tablets of a device farm

`bench/lab` on 2026-12-28 and 29, 1080p with 8 bits, the plain kernels. Pictures against PyTorch: every level right (64 dB and more, a wrong one is below 55). Times in ms per new frame, from the submission to the end of the wait for the
GPU, mean / P99. 24 to 60 frames per second leave 20.8 ms for a new frame:

| device | GPU, driver | | 720/4 | 720/3 | 360/3 |
|---|---|---|---:|---:|---:|
| Galaxy Tab S10+ (MT6989) | Mali-G720-Immortalis MC12, r44p1 | | 13.7 / 15.1 | 9.3 / 10.5 | 5.7 / 6.4 |
| Lenovo Tab P12 (MT6877) | Mali-G68 MC4, r49p1 | | 89.7 / 91.6 | 56.3 / 57.5 | 26.7 / 27.4 |
| Galaxy A15 5G | Mali-G57 MC2, r38p1 | the search | 402.5 / 405.6 | | 69.0 / 70.1 |
| Pixel 10 (Tensor G5) | PowerVR DXT-48-1536, 25.1@6794074 | | 57.5 / 60.5 | 39.3 / 41.4 | 18.6 / 21.1 |

- **Mali: maps and filters through the texture unit** ("Without a matrix unit" in docs/vulkan.md). On the G68 large maps as images with filters in uniform buffers, as on Adreno, take 219.5 ms at 720/4 instead of 89.7. The A15 ran the kernels
  that a search of 20 minutes found; those of the engine have been changed after that run.
- **PowerVR: large maps as images**, filters in uniform buffers, as on Adreno (timed with `bench --as registers`).
- **Xclipse 940 (Galaxy S24, Exynos 2400): waves of 32.** The driver computes in waves of 64 lanes unless it is asked for others, which takes more than twice as long. With 32 the GPU takes 213 ms at 720/4 and 150 at 720/3 (`bench --as lanes=32`), and the engine asks for them.
  Images make no difference there. The WebView has no WebGPU adapter.
- **Under permanent load** the Tab S10+ at 720/4 takes 14.6 / 16.3 ms in the first minute and 16.0 / 17.3 in the seventh, from 21 C on; the Tab P12 keeps its times.
- **How far from the limit.** For 256 multiply-adds a lane loads 12 texels of 16 bytes. `probe` gets 41 billion of those per second on the G720, which is 870 billion multiply-adds: its large layers reach 700 to 900, the small ones of
  blocks 0 to 2 160 to 370, and all 7.1 billion of a frame at 720/4 would take 8.1 of the 13.7 ms. The G68 has 110 billion multiply-adds per second in `probe`; its layers reach 45 to 65, and at 360/3 the network
  alone needs 9.3 of the 26.7 ms. A search of 10 minutes for every layer makes whole frames 3 to 4% faster on both, so the engine does not search.
- Mali, r44p1: no memory is both coherent and cached. And the driver refused `plain.slang` as long as a function in it got an array and changed it; Arm's offline compiler (2026.5) crashed at the same kernels for the G57, G68, G77 and G78.
  It takes a kernel as SPIR-V with its constants (`malioc --vulkan --compute --spirv -c Mali-G68 -S 0=2 ...`), so kernels can be tried for every Mali without one.
- PowerVR: after `bench --tune` the driver crashed whenever it read its own cache of compiled kernels; the engine drops the file after such a start. Its time stamps belong to whole submissions, so times of single kernels mean nothing there.
  A video with rows of 1916 pixels is refused ("whole groups of four texels per row"): not solved.
