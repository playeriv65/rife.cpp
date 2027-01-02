# <img src="docs/images/icon.svg" width="32" alt=""> rife.cpp

[中文](README.zh.md)

A fast RIFE implementation in C++. Open source, no dependencies. Real-time 4K frame interpolation on integrated graphics.

Puts new frames between the frames of a video, computed on your GPU: 24 frames per second become 60, or a clip turns into slow motion.

rife.cpp runs the neural network [RIFE](https://github.com/hzwer/Practical-RIFE) with its own Vulkan kernels, on NVIDIA and AMD, integrated GPUs included. No Python, nothing to build for each video size, and CUDA only [if you like](docs/cuda.md).
It comes as a command line program, a C library, a Python package, a filter for mpv and a node for ComfyUI. With a window, a player and tools for videos: [RIFE Kit](https://github.com/playeriv65/rife-kit).

## Download

**[Latest release](https://github.com/playeriv65/rife.cpp/releases/latest)**, for Windows (x64, ARM64), Linux (x64, ARM64), Android (arm64) and [macOS](#macos) on Apple processors.

| file | |
|---|---|
| `rife.cpp-<version>-program-...` | desktop command line program `rife` with the model, for videos and folders of pictures |
| `rife.cpp-<version>-library-...` | C and C++ library for CMake and pkg-config, Vulkan (Metal on Macs), without the model |
| `rife-4.25-lite-enhanced-20261223.gguf` | default model for the library. Check its SHA-256 in `sha256sum.txt` and pass the file path in `rife_options.model` |
| `rife.cpp-<version>-cuda-...` | optional [CUDA engine](docs/cuda.md) for Windows and Linux x64. Copy the DLL or .so of the same version beside the program, shared library or filter |
| `rife_cpp-<version>-....whl` | Python package with the model and, on Windows and Linux x64, CUDA |
| `rife.cpp-<version>-mpv-...` | filter with the model for mpv with VapourSynth |
| `rife.cpp-<version>-comfyui.zip` | node for ComfyUI, needs the Python package |
| `rife.cpp-<version>-program-android-arm64.tar.gz` | program and C library for Android 12 and later, without the model |
| `rife.cpp-<version>-npm.tgz` | package for browsers, without the model |

It runs on GPUs with a current driver. Without one the processor computes, more slowly, if it has AVX2 or is one of ARM under Linux or Windows ([docs/cpu.md](docs/cpu.md)). The engine has no other dependencies; two things around it can be missing:

- **ffmpeg** is only needed for video files on the command line ([installation](#first-command)), not for pictures, and not for the library, the Python package or the filter.
- **The Vulkan loader** comes with the graphics driver on Windows, and with the packages of Mesa (AMD, Intel) on Linux. With NVIDIA's driver on Ubuntu, install `libvulkan1` if it is missing (Fedora: `vulkan-loader`).

## First command

Unpack the program and open a terminal in its folder. On Windows write `.\rife` in place of `./rife`.

```
./rife -0 a.png -1 b.png -o middle.png     the picture between two
./rife -i frames/ -o out/                  a folder of png, jpg or webp files, twice as many
./rife -i clip.mp4 -o out.mp4 -r 60        a video with 60 frames per second
```

Videos need [ffmpeg](https://ffmpeg.org/download.html), pictures do not. Windows: `winget install Gyan.FFmpeg`, then a new terminal. Debian and Ubuntu: `sudo apt install ffmpeg`. Or put `ffmpeg` and `ffprobe` beside `rife`.

The arguments are those of [rife-ncnn-vulkan](https://github.com/nihui/rife-ncnn-vulkan), so `rife` can stand in its place; existing files are replaced, and the few differences are in [docs/cli.md](docs/cli.md#short-form). `./rife --help` lists them. Pictures are written as RGB with 8 bits, without transparency.

There is a long form with more:

```
./rife device.list                                                     the GPUs
./rife device.benchmark                                                how fast each level is here, and whether the pictures are right
./rife video.slow_motion input=clip.mp4 slowdown=4
./rife video.interpolate input=clip.mov fps=23.976 format=editing      ProRes 422 HQ, for editing programs
```

## Speed

**FPS** counts new frames completed per second at full load, here at 1080p. The default level is `720-5`.

| `level` | Arc 140V | Quadro RTX 6000 | Quadro RTX 6000 CUDA | Snapdragon 8 Elite Gen 5 | Radeon 780M |
|---|---:|---:|---:|---:|---:|
| `1080-5` | 120 | 548 | 551 | 134 | 86 |
| `1080-4` | 183 | 833 | 900 | 197 | 146 |
| `720-5` | 226 | 931 | 978 | 224 | 152 |
| `720-4` | 313 | 1234 | 1339 | 293 | 233 |
| `480-4` | 421 | 1538 | 1607 | 391 | 303 |
| `360-4` | 502 | 1762 | 1864 | 458 | 346 |

**New frames needed per second** equal the output rate minus the originals shown each second. 30→60 needs 30, 24→60 needs 48, 25→50 needs 25 and 60→120 needs 60.

Two 8-bit 4:2:0 pictures, the format of most films, are already on the GPU (4:4:4 for the Radeon 780M). Each call makes one frame halfway between them and reuses the older frame’s features. We record the commands once before warm-up. After five seconds of warm-up we count at least 240 frames over at least five seconds. Timing includes gaps between calls and excludes video I/O, transfers and display. Snapdragon uses the GPU and NPU. The other columns use Vulkan unless marked CUDA. During playback we measure how many extra watts interpolation uses when all frames arrive on time. [4K, P99 and power](docs/numbers.md)

Programs that have their frames in the memory of the GPU already hand them to the Vulkan engine there, textures of a decoder and tensors as they are: [docs/shared_memory.md](docs/shared_memory.md).
A level is the most lines of the picture that the network sees, and how many of its blocks run; `1080-5` runs all five blocks on the whole 1080p picture. Its LPIPS, a measure of visible errors, is no better than that of `720-5`. By name there are three: `level=smooth` (360-4), `balanced` (720-4) and `quality` (720-5); in playback they follow the speed of the GPU. [docs/levels.md](docs/levels.md)

Beside other engines on a Quadro RTX 6000, timed in the same way. All but the last two run the original weights of RIFE 4.25 lite, the last two the bundled model: [versions and settings](docs/numbers.md#full-speed-fps).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/speed-dark.svg">
  <img alt="New 1080p frames per second on Quadro RTX 6000" src="docs/images/speed-light.svg">
</picture>

## What is approximate

The new frames are not bit for bit those of the original PyTorch code:

- the network's values are kept in 16-bit floating point;
- at 1080p every level but `1080-5` lets the network see a smaller picture, and the faster ones stop it earlier. The output always has the full size;
- frames are sampled with a cubic B-spline, the original samples bilinearly;
- the motion is corrected once more on the full frames, in the parts of the picture that need it;
- several new frames between the same two share one run of the network where the motion allows it.

`off=all output_filter=bilinear` turns off what was added. [docs/levels.md](docs/levels.md) has the measurements for each part.

## Tested on

[Devices](docs/devices.md): where rife.cpp has run, with which engine, and the limits.

| device | pictures compared with PyTorch | date |
|---|---|---|
| Quadro RTX 6000, Tesla V100, A40, L40S, RTX PRO 6000 (Blackwell), Linux | right | 2026-12-30 |
| H100, Linux | right | 2026-12-24 |
| Radeon 780M, Windows | right | 2026-12-26 |
| Snapdragon 8 Elite Gen 5, Android, its GPU alone and together with its NPU | right | 2026-12-30 |
| without a GPU: processors with AVX2, Linux; of ARM, Linux and Windows (virtual computers of GitHub) | right | 2026-12-31 |
| Mesa's Vulkan for the processor, Linux, x64 and ARM64 | right | 2026-12-29 |
| the same under Windows, x64 and ARM64: program and Python package | a simple test picture only: right | 2026-12-31 |

The first start on a GPU computes a test picture with the fast kernels for its matrix units. If it is wrong or the driver fails, slower kernels that need none take over by themselves ([docs/vulkan.md](docs/vulkan.md)).

[Tell us](https://github.com/playeriv65/rife.cpp/issues/new/choose) how it runs on other devices.

## Model

The default model is **RIFE 4.25 lite enhanced**: the weights of RIFE 4.25 lite, fine-tuned by us for 10 epochs so that the network is faster and can stop early. It is an experimental prototype. For PyTorch, ONNX and LiteRT: [RIFE-Next](https://github.com/playeriv65/RIFE-Next).

The original **RIFE 4.25 lite** by [hzwer](https://github.com/hzwer/Practical-RIFE) can be downloaded, from version 0.2.2 on. It gives the pictures of the original:

```
./rife model.list which=all
./rife model.download model=rife-4.25-lite
```

`tools/convert.py` in the source code makes a model file from the `flownet.pkl` of RIFE 4.25 lite. It gives the pictures of the original; with `--luma` the network sees only the brightness, which is faster.

## In programs and players

**C and C++**: [include/rife.h](include/rife.h) is the whole interface; CMake finds the library with `find_package(rifecpp)` as `rifecpp::rifecpp`, pkg-config as `rifecpp`. [An example](example). Or CMake fetches the source and builds it with your program:

```cmake
include(FetchContent)
FetchContent_Declare(rifecpp GIT_REPOSITORY https://github.com/playeriv65/rife.cpp GIT_TAG v0.2.4 GIT_SHALLOW TRUE)
FetchContent_MakeAvailable(rifecpp)
target_link_libraries(app PRIVATE rifecpp::rifecpp)
```

**Python**: install the wheel; `rife.Interpolator()(first, second)` takes and returns numpy arrays, without PyTorch. [python](python/README.md)

**Kotlin and Java on Android**: `rife.frames(pictures, fps = 60.0)` is a flow of pictures; Gradle gets the library by JitPack. [android](android/README.md)

**C on Android**: the library in `rife.cpp-<version>-program-android-arm64.tar.gz` also computes on the NPU of a Snapdragon 8 Elite Gen 5. `librife.so` fits memory pages of 16 KB. [docs/hexagon.md](docs/hexagon.md)

**Swift on macOS and iOS**: a package for Xcode. [swift](swift/README.md)

**Browsers**: new frames over a `<video>`, with WebGPU. [web/npm](web/npm/README.md)

**Dart and Flutter**: `Interpolator(model).frames(film, fps: 60)` is a stream of pictures, off the isolate of the window; the build fetches the library. [dart](dart/README.md)

**ComfyUI**: a node that gives a video more frames. [comfyui](comfyui/README.md)

**mpv** with [VapourSynth](https://www.vapoursynth.com): put `rifecpp.dll` or `rifecpp.so` and the folder `models` into VapourSynth's plugin folder ([where that is](vapoursynth/README.md)) and write a script `script.vpy`:

```python
from vapoursynth import core

core.rifecpp.RIFE(video_in, factor_num=2, realtime=0.7).set_output()
```

```
mpv --vf=vapoursynth=script.vpy video.mkv
```

With `realtime` a preset takes a faster level while the film plays when the GPU is too slow; if even the fastest one takes too long, some new frames are left out. A level that is named, `level="full-5"`, stays. Any factor and any target rate, YUV or RGB with 8 to 16 bit, variable frame rates; cuts are not interpolated. All arguments: [vapoursynth/README.md](vapoursynth/README.md).

## MPV lazy

Two ways to add real-time RIFE interpolation to [MPV lazy](https://github.com/hooke007/mpv_PlayKit) (mpv-lazy, MPV lazy 懒人包) 20260510:

- [RIFE Kit](https://github.com/playeriv65/rife-kit) ([test version](https://github.com/playeriv65/rife-kit/releases)): one button, 工具 > 接入播放器 (Tools > Set up players), which can also undo it.
- By hand: take `rife.cpp-<version>-mpv-windows-x64.zip` from the [latest release](https://github.com/playeriv65/rife.cpp/releases/latest), copy files into two folders and add one line. Steps (in Chinese): [players/mpv-lazy](players/mpv-lazy/README.md).

## PotPlayer

[RIFE Kit](https://github.com/playeriv65/rife-kit) ([test version](https://github.com/playeriv65/rife-kit/releases)) sets it up with the same button. It brings the VapourSynth and Python that PotPlayer does not have. What is changed, and how to do it from a script: [docs/players.md](docs/players.md).

## macOS

The program `rife`, the C library and the Python package for Macs with an Apple processor use Metal. The program and the Python package also include [Vulkan](docs/metal.md#vulkan-on-a-mac). Tested on virtual Macs of GitHub (M1, macOS 15 and 26) on 2026-12-31. The deployment target is macOS 13.

The downloads are not notarised by Apple. What `pip`, or `curl` and `tar` in a terminal, bring runs as it is. After a download with a browser macOS refuses to open the program: take the mark off with `xattr -dr com.apple.quarantine <folder>`, or allow it in System Settings, Privacy & Security.

## Build

CMake 3.21 and a C++17 compiler. The compiler for the kernels and the Vulkan headers are downloaded and checked by their hashes; to build without network, as F-Droid and Linux distributions do, and for the Android library from source: [docs/building.md](docs/building.md). On Windows on ARM add `-T ClangCL`.

```
cmake -S . -B build -DRIFE_VAPOURSYNTH=ON -DRIFE_VAPOURSYNTH_INCLUDE=<folder of VapourSynth4.h>
cmake --build build --config Release --parallel 8
```

`-DRIFE_CUDA=ON` also builds the engine for CUDA ([docs/cuda.md](docs/cuda.md)). On a Mac with Apple silicon the same commands build the engine for Metal, and beside it the one for Vulkan, which runs through MoltenVK ([docs/metal.md](docs/metal.md#vulkan-on-a-mac)).

`rife model.download model=rife-4.25-lite-enhanced` downloads the default model. The kernels: [docs/vulkan.md](docs/vulkan.md). What drivers limit and get wrong: [docs/drivers.md](docs/drivers.md).

## License

Apache-2.0. You may also use the VapourSynth plugin, its built-in engine, the mpv-lazy scripts and their source code under GPL-2.0-or-later. See [NOTICE](NOTICE) for the Windows runtime exception. The weights of both models are MIT, copyright by hzwer. Parts and ideas of others: [NOTICE](NOTICE). The programs for Windows are not signed yet: [code signing policy](docs/code_signing.md).

## Thanks

- Model: [RIFE (Practical-RIFE, hzwer)](https://github.com/hzwer/Practical-RIFE)
- Command line: [rife-ncnn-vulkan (nihui)](https://github.com/nihui/rife-ncnn-vulkan)
