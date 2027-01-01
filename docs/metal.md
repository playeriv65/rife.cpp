# The engine for Metal

The same network with the same model files, levels and options as [the one for Vulkan](vulkan.md), for the GPUs of Apple. On a Mac the library and the program are built with it; the program and Python wheel also ship [Vulkan](#vulkan-on-a-mac). For Vulkan with the C library, copy `librife-vulkan.dylib` from the program of the same version into `lib/` beside `librife.dylib`.

| | |
|---|---|
| ask for it | nothing to do: on Apple's systems it is the default. By name: `rife_options.backend = "metal"`, `backend=metal`, `rife.Interpolator(backend='metal')` |
| needed | a GPU from Apple7 on (M1, A14), macOS 13 |
| size | `librife.dylib` 1.4 MB, 0.48 MB of it kernels (0.13 MB of them for networks that see RGB); the program `rife` 2.9 MB. They need nothing but the system |
| not there | models with the arithmetic `int8`, `rife_measure_gpu`, `rife_interpolate_beside`, the plugin for VapourSynth and players |

The right pictures were tried on the virtual Macs of GitHub (an M1, macOS 26), 2026-12-27: all of `tests/test_engine.py`, and the default model at 1080p and 480 lines, 67.5 dB from PyTorch in fp32, no value more than one step of 255 away.
The program turns a folder of pictures into twice as many there, and Metal's own validation finds no access outside of a buffer or of the memory of a group.
Times of a virtual GPU say nothing about a device; they only compare Metal with Vulkan below.

## Vulkan on a Mac

| | |
|---|---|
| ask for it | C: `rife_options.backend = "vulkan"`; program: `backend=vulkan`; Python: `rife.Interpolator(backend='vulkan')` |
| needed | Vulkan's loader and a driver that works on top of Metal. macOS 26 on an Apple processor: KosmicKrisp, `brew install vulkan-loader mesa`, which Khronos [recommends there](https://www.khronos.org/blog/from-portability-to-conformance-a-new-chapter-for-layered-vulkan-on-apple). Everything else: MoltenVK, `brew install vulkan-loader molten-vk` |
| file | `librife-vulkan.dylib` beside the library or the program, opened when somebody asks for it. `-DRIFE_VULKAN=OFF` leaves it out |

Metal is the default because it needs nothing beside the system. Without a driver, or where it does not work, opening fails and says what to install; it never goes over to Metal by itself.
To compare the two on a Mac:

```
rife device.benchmark
rife device.benchmark backend=vulkan
```

`rife device.list backend=vulkan` lists a GPU once for each driver, with its name; `device=1` takes the second one. `VK_DRIVER_FILES` with the path of a driver's JSON file leaves only that one, as in every program for Vulkan.

One new frame in ms, mean / P99, on a virtual Mac of GitHub (M1, macOS 26, 2026-12-30), from [numbers.md](numbers.md#metal-and-vulkan-on-a-mac-ms):

| 1080p | `1080-5` | `720-5` | `720-4` | `480-4` | `360-4` |
|---|---:|---:|---:|---:|---:|
| Metal | 27.7 / 28.6 | 14.8 / 15.6 | 10.5 / 11.6 | 8.8 / 10.3 | 7.4 / 11.7 |
| Vulkan, MoltenVK 1.4.2 | 30.3 / 31.2 | 15.2 / 16.3 | 10.2 / 13.6 | 6.4 / 8.3 | 5.3 / 6.9 |

The passes of one engine differ by up to a quarter there. Vulkan was measured with MoltenVK. Its pictures: the cases of `tests/cases.py` against PyTorch, and 67.4 dB from PyTorch for the default model at 1080p and 480 lines, no value more than one step of 255 away.

- MoltenVK has no matrix steps, so the plain kernels run ([vulkan.md](vulkan.md#without-a-matrix-unit)).
- The network writes its maps through buffers and reads them through images over the same memory. MoltenVK without its heaps gives such an image a memory of its own if the processor does not see that of the buffer, reports nothing, and every picture is wrong. So on a Mac maps lie where the processor sees them,
  and each time a network is opened the GPU first has to show in an image what was written through its buffer (`Vulkan::try_images`). If it does not, opening fails.
- MoltenVK may give the begin and the end of a submission the same time. Then the time of a frame is taken by the clock of the processor, waiting included.
- Not there: `device.tune` and the rates of `device.benchmark`, which are of the library's own engine only.

## How it is built

- The C++ of the Vulkan engine (`engine.cpp`, `network.cpp`, `tune.cpp`, `weights.cpp` in `src/engine/vulkan`) is compiled with another body of its class `Vulkan`: `src/engine/metal/metal.mm`, on Apple's framework. The headers of Vulkan are needed
  for the names of types, nothing of Vulkan is linked.
- 39 kernels are the Slang files of the other engines, translated by `slangc` (`kernels.txt`, `build.py`): inputs, pyramids, corrections, output, conversion of frames and the first convolution of block 4. What Vulkan calls specialization
  constants are Metal's function constants, with the same numbers.
- Two are written for Apple's GPUs, on `simdgroup_matrix` of 8 x 8: the convolutions (`conv.metal`) and the encoder (`encoder.metal`). Slang has no such type. A map has all channels of a pixel side by side, a SIMD-group computes up to 32 pixels and 32 channels at a time
  and loads every matrix once for all of them. In a small map several SIMD-groups share a tile, or most cores would have nothing to do. Layers are fused as in the other engines.
- Each pipeline must fit both its thread limit and the device's threadgroup memory, including static and dynamic allocations.
  The encoder uses 29,696 bytes for 12 × 22 pixels or 13,824 for 6 × 14. The first convolution of block 4 can use 8 rows instead of 16.
  Other convolutions can give each group fewer pixels or split the sum among fewer SIMD-groups. The grid changes with the group.
- The sums are in fp32. On the virtual M1 they took as long as sums in fp16 (`SUM` in `matrix.h`), and are more exact.
- Maps, weights and frames are in memory that processor and GPU share. A frame is still copied in and out once.
- Xcode compiles all kernels into one library for macOS 13 or iOS 16, which is a part of the binary. When a video is opened the system makes pipelines of them, 32 for the default model in about a second on the virtual Mac.
- Whether a GPU has the matrix step is read from its family. A virtual one does not name its family, so a kernel is compiled there to find out.

Building: `cmake -S . -B build && cmake --build build` with Xcode; versions from 26 on may ask for `xcodebuild -downloadComponent MetalToolchain` first. For iOS add `-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 -DRIFE_CLI=OFF`.
`.github/workflows/metal.yml` builds and tests on a Mac of GitHub. It compares with a reference whose sampler is that of Apple: places between texels in 1/256, as on NVIDIA, but weights that are multiplied exactly (`tests/sampler.py`).

## What a real device has to tell

`bench` as an app for iPhones measures the first, second and fourth of these, and tries other kernels from a text without a new build (`bench/README.md`).

- Times, and with them the shape of the convolutions: `Network::tensor` in `layers.cpp` chooses the cut by the number of cores, from published figures and not from measurements. `rife device.tune` is to find the best one of a device, and the rule should become what it finds. On the virtual Mac it ends with `device_busy`, because the times there do not settle.
- Sums in fp16 against fp32, above all on the A14.
- Power, heat, and the clock under a steady load.
- The time until the pipelines are ready, the first time and later. If it is long, `MTLBinaryArchive` can keep them.

## Later

- A `CVPixelBuffer`, `IOSurface` or `MTLTexture` as a frame, without a copy: `Vulkan::on_gpu`, `copy_in` and `copy_out` in `metal.mm` are the place, as CUDA uses them for tensors.
- Metal 4 tensors on the neural accelerators in the GPU of M5 and A19 (family Apple10): another file beside `conv.metal`, chosen in `Network::tensor`.
