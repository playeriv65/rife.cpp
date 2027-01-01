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

`android/` ([README](../android/README.md)) packs one library for Kotlin and Java, `librife_jni.so`, made by `cmake/android.cmake`, for arm64-v8a, armeabi-v7a and x86_64, with two engines: Vulkan and the processor
([cpu.md](cpu.md)). The DSP of a Snapdragon is not part of it.

**Which computes.** A GPU from Android 12 on whose driver has what the engine needs and whose test picture comes out right; else the processor, from Android 7 on. A driver that computes on the processor itself (an emulator)
is not taken for a GPU. `Rife.bestDevice` and `rife.device` say which, and `Rife.open(..., device)` chooses. Frames in buffers, so also Media3, need the GPU. The library is built for API 24: what Android has had since 8
or 12 is only reached from there on, and its symbols are weak. Before Android 12 Vulkan is not even loaded. What the engine needs of Vulkan is in [vulkan.md](vulkan.md); Vulkan 1.1 begins with Android 10, and drivers
before 12 have not been tried.

On x86 the processor needs AVX2 with FMA, which Android does not ask of a device (its x86_64 ends at SSE4.2): without it the library loads and `isSupported` is false unless the GPU serves. Google's emulator for x86_64 does not show AVX2 unless it is started with `-qemu -cpu android64,+xsave,+avx,+avx2,+fma,+f16c`. On ARM with 32 bits it needs
NEON with VFPv4, which Cortex-A8 and A9 lack; `src/engine/cpu/neon32.h` makes what else the loops use of the instructions of 64 bits, and the pictures are the same to the bit.

What it adds to a small app with R8 that has `kotlinx-coroutines-core` already, in KB (2026-12-31). Android's build tools store libraries uncompressed unless `useLegacyPackaging` is set; a shop compresses them for the download all the same.
The engine for the processor is 160 to 200 KB of it, compressed:

| | arm64-v8a | armeabi-v7a | x86_64 | all three |
|---|---:|---:|---:|---:|
| APK with compressed libraries | 869 | 804 | 878 | 2524 |
| the same without the engine for the processor | 680 | 632 | 679 | 1963 |
| APK with uncompressed libraries | 1362 | 1063 | 1416 | 3808 |
| the same without the engine for the processor | 909 | 752 | 934 | 2573 |

An app bundle and an APK for one processor hold only their own column.

**On the processor** of the OnePlus 15 (Snapdragon 8 Elite Gen 5), one new picture between two bitmaps of 1024 x 576, 2026-12-31: `SMOOTH` (`360-4`) 22 ms, `BALANCED` (`720-4`, the default there) 34 ms, `QUALITY`
(`720-5`) 58 ms ([numbers.md](numbers.md)). Phones with 32 bits have not been timed.

Tried on 2026-12-31 with `gradle connectedDebugAndroidTest` (`DeviceTest.kt`): the right picture between two bitmaps, two buffers in RGBA and two in 4:2:0.

| device | process | GPU: bitmaps | GPU: buffers | processor |
|---|---|---|---|---|
| OnePlus 15, Android 16, Adreno 840 | arm64-v8a | right | right | right |
| Galaxy S23 Ultra, Android 14, Adreno | arm64-v8a | right | refused | not tried |
| Galaxy A13, Android 14, Mali-G52 | armeabi-v7a | right | refused | not tried |
| Galaxy A26 5G, Android 16, Mali-G68 | armeabi-v7a | right | refused | not tried |
| virtual, Android 16, pages of 16 KB | arm64-v8a | right, llvmpipe | right | not tried |
| virtual, Android 8 | arm64-v8a | not asked | | right |
| emulator, Android 7 | x86_64 | not asked | | right, the bits of arm64 |
| emulator, Android 16, pages of 16 KB | x86_64 | right, llvmpipe | right | right, the bits of arm64 |
| qemu 6.2 on a computer, the engine for the processor alone | arm with 32 bits | | | the bits of arm64 and x86-64 |

- **Buffers for new pictures** (`HardwareBuffer`, so also Media3) need the usage `GPU_DATA_BUFFER`, which Android refuses for pictures on devices with an older memory allocator ("not supported prior to gralloc 4.1"), with 32 bits and with 64.
  Bitmaps work there.
- **On Android's emulator** a picture that OpenGL has drawn into an RGBA buffer reaches Vulkan black; one that the processor has written arrives.
- **Pages of 16 KB**: `python3 tools/package.py pages <aar or apk>` checks the libraries and their place in an APK; the release does it for the package and for the app of the test.

What makes it small, bytes in an APK for arm64 on 2026-12-29, before the engine for the processor was added:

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

An ordinary app may use both the DSP and the limit for the GPU's clock: tried with `bench` as an app (`bench/app`, target 36, no permission) on 2026-12-22. 1080p, 720-5, 24 to 60: 9.5 ms per source
frame, of 41.7, 15.9 at 700 MHz, the same pictures as from the shell. SELinux refuses it the device files of the DSP (`/dev/fastrpc-cdsp`); Qualcomm's library then gets them from a service of the system,
`vendor.qti.hardware.dsp.IDspService`. On a phone without that service, or whose `/vendor/etc/public.libraries.txt` lacks `libcdsprpc.so`, the GPU works alone. The app needs

- `<uses-native-library android:name="libcdsprpc.so" android:required="false" />` in its manifest,
- its libraries unpacked (`extractNativeLibs`), because the DSP's program is read from a file, with all the `librife_dsp_v*.so` files beside the library.

The Android program package ships v68, v69, v73, v75, v79 and v81. The engine tries the matching program automatically and checks its matrix products, memory and test picture.
If the DSP fails during interpolation, the GPU retries that picture and completes the film. See [Hexagon](hexagon.md) for diagnostics.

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
- **Then it asks for its own clock**: `KGSL_PROP_PWR_CONSTRAINT` takes a share of the highest clock in percent, as the lowest one for a context. The engine reads the highest frequency from
  `/sys/class/kgsl/kgsl-3d0/gpu_available_frequencies` or `devfreq/available_frequencies` in the same directory. If both are hidden, the Adreno 840 keeps its tested playback setting:
  divide the requested MHz by 1200 to get the fraction, so 700 asks for 58%. This calibration is used only for the floor. Other GPUs with neither table get only the process limit in MHz.
  On the OnePlus 15, 58% gives 726 MHz where the limit does not hold. Without this the clock falls to 380 MHz between frames,
  and a new frame takes 19 ms instead of 14. After another program the clock comes back by itself in 1 to 3 s
  when the work comes every 17 to 36 ms, as in a film; with one piece of 8 ms every 40 or 50 ms it stayed at 967 MHz or above in the shell, and why is not known.
- The public SM8350 [KGSL interface](https://github.com/LineageOS/android_kernel_oneplus_sm8350/blob/lineage-22.2/include/uapi/linux/msm_kgsl.h#L1209-L1216)
  specifies minimum and maximum only. The driver [applies a constraint on flagged work](https://github.com/LineageOS/android_kernel_oneplus_sm8350/blob/lineage-22.2/drivers/gpu/msm/adreno_ringbuffer.c#L738-L752)
  and [expires it after an idle interval](https://github.com/LineageOS/android_kernel_oneplus_sm8350/blob/lineage-22.2/drivers/gpu/msm/kgsl_pwrctrl.c#L249-L290).
  The percentage request can be rejected. An MHz argument is a request, and a reading after the last fence can already reflect idle time.
- `VK_QCOM_queue_perf_hint` is made for this; the driver of this phone (0842.21) does not have it.

[Android](https://android.googlesource.com/platform/system/sepolicy/+/refs/heads/main/private/app.te#393) lets ordinary non-isolated apps issue ioctls on `gpu_device` and read files of type `sysfs_gpu`.
The public SM8850 policy labels [the device](https://github.com/OnePlus-SM8850-Development/android_device_qcom_sepolicy_vndr/blob/db60f9a4dae1819f54ad802cb71d5c2c45536b98/generic/vendor/common/file_contexts#L69)
`gpu_device`, but [the frequency table](https://github.com/OnePlus-SM8850-Development/android_device_qcom_sepolicy_vndr/blob/db60f9a4dae1819f54ad802cb71d5c2c45536b98/generic/vendor/common/genfs_contexts#L170)
`vendor_sysfs_kgsl`. Access from the shell says nothing about access from an app. Neither the [KGSL properties](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8850/blob/oneplus/sm8850_b_16.0.0_oneplus_15/vendor/qcom/opensource/graphics-kernel/include/uapi/linux/msm_kgsl.h#L326-L364)
nor [Vulkan's queue hint](https://docs.vulkan.org/refpages/latest/refpages/source/VkPhysicalDeviceQueuePerfHintPropertiesQCOM.html) give the maximum in MHz.

`bench/clock` checks it with a second process. The clock can be read without root: `kgsl_buslevel` and `kgsl_pwrlevel` in `/sys/kernel/tracing/events/kgsl` carry the
level, 0 for 1200 MHz, 5 for 726 and 6 for 646.

With `--wall`, `bench` samples the clock after submission and retains the reading only if its fence is still pending. Other modes can read after the last frame. KGSL's `gpuclk` and `devfreq/cur_freq` under
`/sys/class/kgsl/kgsl-3d0/` give Hz. The Galaxy S23 Ultra exposes `/sys/kernel/gpu/gpu_clock` in MHz. If no clock is available, `mhz` is null and
where reported, `probe_tflops` gives the throughput of a separate multiply-add kernel ([bench/README.md](../bench/README.md)). A rate measured on one GPU cannot calibrate another.

In RIFE Kit on 2026-12-29, 1080p from 24 to 60 with 720-5 on GPU and DSP, a second program working for half a second at the start of each of 12 films: none ran at 1200 MHz, 14.1 ms per source frame of 41.7 (P95 22.8, P99 33.3, max 51),
3 of 2407 late, 2.53 W for the whole phone (2.38 to 2.99, six films). With the limit alone every one of them ran at 1200 MHz, at 3.24 W. Ten minutes of playback: battery 30.9 to 31.3 C, glass 32 C, no sample above 726 MHz.

RIFE Kit's browser takes the limit for the process with 700 MHz as the lowest and the highest clock (`WebPages.hold`), because WebGPU is late when a page draws and the clock falls. Another program ends that too, until the GPU has slept. If the app's
player has shown a film before, its limit without a lowest clock stays.

### Measured

The limit of 700 MHz takes a quarter to a third off the power of the whole phone, 2.1 instead of 2.8 W at 1080p with 720-5, and no frame is late: a frame of the film then takes 1.6 times as long, of the 41.7 ms that there are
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

| device | GPU, driver | | 720-5 | 720-4 | 360-4 |
|---|---|---|---:|---:|---:|
| Galaxy Tab S10+ (MT6989) | Mali-G720-Immortalis MC12, r44p1 | | 13.7 / 15.1 | 9.3 / 10.5 | 5.7 / 6.4 |
| Lenovo Tab P12 (MT6877) | Mali-G68 MC4, r49p1 | | 89.7 / 91.6 | 56.3 / 57.5 | 26.7 / 27.4 |
| Galaxy A15 5G | Mali-G57 MC2, r38p1 | the search | 402.5 / 405.6 | | 69.0 / 70.1 |
| Pixel 10 (Tensor G5) | PowerVR DXT-48-1536, 25.1@6794074 | | 57.5 / 60.5 | 39.3 / 41.4 | 18.6 / 21.1 |

- **Mali: maps and filters through the texture unit** ("Without a matrix unit" in docs/vulkan.md). On the G68 large maps as images with filters in uniform buffers, as on Adreno, take 219.5 ms at 720-5 instead of 89.7. The A15 ran the kernels
  that a search of 20 minutes found; those of the engine have been changed after that run.
- **PowerVR: large maps as images**, filters in uniform buffers, as on Adreno (timed with `bench --as registers`).
- **Xclipse 940 (Galaxy S24, Exynos 2400): waves of 32.** The driver computes in waves of 64 lanes unless it is asked for others, which takes more than twice as long. With 32 the GPU takes 213 ms at 720-5 and 150 at 720-4 (`bench --as lanes=32`), and the engine asks for them.
  Images make no difference there. The WebView has no WebGPU adapter.
- **Under permanent load** the Tab S10+ at 720-5 takes 14.6 / 16.3 ms in the first minute and 16.0 / 17.3 in the seventh, from 21 C on; the Tab P12 keeps its times.
- **How far from the limit.** For 256 multiply-adds a lane loads 12 texels of 16 bytes. `probe` gets 41 billion of those per second on the G720, which is 870 billion multiply-adds: its large layers reach 700 to 900, the small ones of
  blocks 0 to 2 160 to 370, and all 7.1 billion of a frame at 720-5 would take 8.1 of the 13.7 ms. The G68 has 110 billion multiply-adds per second in `probe`; its layers reach 45 to 65, and at 360-4 the network
  alone needs 9.3 of the 26.7 ms. A search of 10 minutes for every layer makes whole frames 3 to 4% faster on both, so the engine does not search.
- Mali, r44p1: no memory is both coherent and cached. And the driver refused `plain.slang` as long as a function in it got an array and changed it; Arm's offline compiler (2026.5) crashed at the same kernels for the G57, G68, G77 and G78.
  It takes a kernel as SPIR-V with its constants (`malioc --vulkan --compute --spirv -c Mali-G68 -S 0=2 ...`), so kernels can be tried for every Mali without one.
- PowerVR: after `bench --tune` the driver crashed whenever it read its own cache of compiled kernels; the engine drops the file after such a start. Its time stamps belong to whole submissions, so times of single kernels mean nothing there.
  A video with rows of 1916 pixels is refused ("whole groups of four texels per row"): not solved.
