# <img src="docs/images/icon.svg" width="32" alt=""> rife.cpp

[English](README.md)

RIFE 的高性能 C++ 实现。开源，无依赖。核显即可实时补帧 4K 视频。

在你的 GPU 上，给视频的两帧之间补出新画面：把 24 帧变成 60 帧，或者做慢动作。

rife.cpp 用自己编写的 Vulkan 内核运行神经网络 [RIFE](https://github.com/hzwer/Practical-RIFE)，支持 NVIDIA 和 AMD GPU，核显也可以。不需要 Python，也不用为每种分辨率单独编译；[CUDA](docs/cuda.md) 可选。
有命令行程序、C 语言库、Python 包、mpv 滤镜和 ComfyUI 节点。带窗口、播放器和视频工具的应用是 [RIFE Kit](https://github.com/playeriv65/rife-kit/blob/main/README.zh.md)。

## 下载

**[最新版本](https://github.com/playeriv65/rife.cpp/releases/latest)**，支持 Windows（x64、ARM64）、Linux（x64、ARM64）、Android（arm64）和 Apple 芯片的 [macOS](#macos)。

| 文件 | |
|---|---|
| `rife.cpp-<版本>-program-...` | 桌面命令行程序 `rife`，带模型，处理视频和图片文件夹 |
| `rife.cpp-<版本>-library-...` | C 和 C++ 库，支持 CMake 和 pkg-config，使用 Vulkan（Mac 上用 Metal），不带模型 |
| `rife-4.25-lite-enhanced-20261223.gguf` | 库的默认模型。按 `sha256sum.txt` 核对 SHA-256，把文件路径传给 `rife_options.model` |
| `rife.cpp-<版本>-cuda-...` | Windows 和 Linux x64 可选的 [CUDA 引擎](docs/cuda.md)。把同版本的 DLL 或 .so 放到程序、动态库或滤镜旁边 |
| `rife_cpp-<版本>-....whl` | Python 包，带模型，Windows 和 Linux x64 还带 CUDA |
| `rife.cpp-<版本>-mpv-...` | 带模型的滤镜，用于带 VapourSynth 的 mpv |
| `rife.cpp-<版本>-comfyui.zip` | ComfyUI 节点，还需要 Python 包 |
| `rife.cpp-<版本>-program-android-arm64.tar.gz` | 命令行程序和 C 库，用于 Android 12 及以上，不带模型 |
| `rife.cpp-<版本>-npm.tgz` | 用于浏览器的包，不带模型 |

GPU 驱动更新到较新的版本即可。没有可用的 GPU 时由处理器计算，速度较慢，需要它支持 AVX2，或是 Linux、Windows 下的 ARM 处理器（[docs/cpu.md](docs/cpu.md)）。引擎本身没有其他依赖，只有两样东西可能要另装：

- **ffmpeg**：只有用命令行程序处理视频文件时需要（[安装方法](#第一条命令)）；处理图片，以及使用 C 库、Python 包和滤镜都不需要。
- **Vulkan 加载器**：Windows 上由 GPU 驱动自带，Linux 上随 Mesa 驱动（AMD、Intel）一起安装。Ubuntu 上使用 NVIDIA 驱动时，如果缺少，安装 `libvulkan1`（Fedora 上叫 `vulkan-loader`）。

## 第一条命令

解压命令行程序，在它的文件夹里打开终端。Windows 上把 `./rife` 写成 `.\rife`。

```
./rife -0 a.png -1 b.png -o middle.png     两张图中间的一张
./rife -i frames/ -o out/                  一个文件夹的 png、jpg 或 webp，张数翻倍
./rife -i clip.mp4 -o out.mp4 -r 60        把视频补到 60 帧
```

处理视频需要 [ffmpeg](https://ffmpeg.org/download.html)，处理图片不需要。Windows 用 `winget install Gyan.FFmpeg` 安装，装完重开终端；Debian、Ubuntu 用 `sudo apt install ffmpeg`；也可以把 `ffmpeg` 和 `ffprobe` 直接放在 `rife` 旁边。

参数和 [rife-ncnn-vulkan](https://github.com/nihui/rife-ncnn-vulkan) 相同，可以直接替换它；已有的文件会被覆盖，少数不同之处见 [docs/cli.md](docs/cli.md#short-form)。`./rife --help` 列出全部参数。图片输出为 8 位 RGB，不保留透明度。

完整写法功能更多：

```
./rife device.list                                                     列出 GPU
./rife device.benchmark                                                测出每一级在这个 GPU 上有多快，并检查画面对不对
./rife video.slow_motion input=clip.mp4 slowdown=4                     慢动作
./rife video.interpolate input=clip.mov fps=23.976 format=editing      输出 ProRes 422 HQ，给剪辑软件用
```

## 速度

1080p 满载实测，单位 **FPS**，只数每秒补出的新帧。默认档位是 `720-5`。

| `level` | Arc 140V | Quadro RTX 6000 | Quadro RTX 6000 CUDA | Snapdragon 8 Elite Gen 5 | Radeon 780M |
|---|---:|---:|---:|---:|---:|
| `1080-5` | 120 | 548 | 551 | 134 | 86 |
| `1080-4` | 183 | 833 | 900 | 197 | 146 |
| `720-5` | 226 | 931 | 978 | 224 | 152 |
| `720-4` | 313 | 1234 | 1339 | 293 | 233 |
| `480-4` | 421 | 1538 | 1607 | 391 | 303 |
| `360-4` | 502 | 1762 | 1864 | 458 | 346 |

**播放每秒需要的新帧数**取决于输出中有多少帧可以沿用原片。30→60 需要 30，24→60 需要 48，25→50 需要 25，60→120 需要 60。

两张 8 位 4:2:0 画面（多数影片的格式；Radeon 780M 用 4:4:4）已在显存里，每次补一张正中间的画面，复用前一帧的特征。计时前只录制一次命令。预热五秒后连续计时至少五秒，完成至少 240 帧，调用之间的间隔也计入。读写视频、上传、下载和显示都在计时之外。骁龙使用 GPU 和 NPU，其余默认使用 Vulkan。播放时以没有迟到帧为前提，测补帧额外消耗的功率。[4K、P99 和功耗](docs/numbers.md)

画面已经在显存里的程序可以直接交给 Vulkan 引擎，不经过内存；解码器的纹理和张量原样传进来就行：[docs/shared_memory.md](docs/shared_memory.md)。
级别写成“网络最多看到的行数-运行几个模块”；`1080-5` 在 1080p 下用整幅画面跑完整个网络，它的 LPIPS（衡量看得见的误差）不比 `720-5` 好。常用的有三个名字：`level=smooth`（360-4）、`balanced`（720-4）、`quality`（720-5），播放时按 GPU 的速度决定。见 [docs/levels.md](docs/levels.md)。

和其他引擎的对比：Quadro RTX 6000，测法相同。前面的引擎跑 RIFE 4.25 lite 的原版权重，后两项是自带的模型。[版本和设置](docs/numbers.md#full-speed-fps)。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/speed-dark.zh.svg">
  <img alt="Quadro RTX 6000 上 1080p 每秒生成的新帧数" src="docs/images/speed-light.zh.svg">
</picture>

## 哪些地方是近似的

补出的画面和原版 PyTorch 代码的结果不会逐位相同：

- 网络的数值以 16 位浮点保存；
- 在 1080p 下，除 `1080-5` 以外，网络看到的是缩小的画面，较快的级别还会提前结束。输出始终是原尺寸；
- 取像素用三次 B 样条，原版用双线性；
- 运动会在原尺寸画面上再修正一次，只做需要的区域；
- 同样两帧之间要补好几帧时，如果运动幅度允许，网络只算一次。

`off=all output_filter=bilinear` 可以关掉这些新增的做法。每一项的影响见 [docs/levels.md](docs/levels.md)。

## 在哪些设备上测过

| 设备 | 和 PyTorch 结果对比 | 日期 |
|---|---|---|
| Quadro RTX 6000、Tesla V100、A40、L40S、RTX PRO 6000（Blackwell），Linux | 正确 | 2026-12-30 |
| H100，Linux | 正确 | 2026-12-24 |
| Radeon 780M，Windows | 正确 | 2026-12-26 |
| 骁龙 8 Elite Gen 5，Android，单用 GPU、GPU 和 NPU 一起用 | 正确 | 2026-12-30 |
| 不用 GPU，由处理器计算：支持 AVX2 的处理器，Linux；ARM 处理器，Linux 和 Windows（GitHub 的虚拟机） | 正确 | 2026-12-31 |
| Mesa 的 CPU 版 Vulkan，Linux，x64 和 ARM64 | 正确 | 2026-12-29 |
| Mesa 的 CPU 版 Vulkan，Windows，x64 和 ARM64：命令行程序和 Python 包 | 只试了一张简单的测试图，正确 | 2026-12-31 |

在一个 GPU 上第一次启动时，会先用矩阵单元的快速内核算一张测试图。画面不对或驱动出错，就自动换成不用矩阵单元、慢一些的内核（[docs/vulkan.md](docs/vulkan.md)）。

在别的设备上试过的话，欢迎[告诉我们结果](https://github.com/playeriv65/rife.cpp/issues/new/choose)。

## 模型

默认模型是 **RIFE 4.25 lite enhanced**：由我们在 RIFE 4.25 lite 的权重上微调 10 轮，更快，也能提前结束。它是实验性的原型。用于 PyTorch、ONNX 和 LiteRT 的版本在 [RIFE-Next](https://github.com/playeriv65/RIFE-Next)。

从 0.2.2 版起可以下载 [hzwer](https://github.com/hzwer/Practical-RIFE) 的原版 **RIFE 4.25 lite**，画面与原版一致：

```
./rife model.list which=all
./rife model.download model=rife-4.25-lite
```

源代码里的 `tools/convert.py` 可以把 RIFE 4.25 lite 的 `flownet.pkl` 转成模型文件，画面与原版一致；加上 `--luma` 后网络只看亮度，更快。

## 在程序和播放器里使用

**C 和 C++**：接口都在 [include/rife.h](include/rife.h)；CMake 用 `find_package(rifecpp)` 和 `rifecpp::rifecpp`，pkg-config 用 `rifecpp`。[例子](example)。也可以让 CMake 拉取源码，和你的程序一起编译：

```cmake
include(FetchContent)
FetchContent_Declare(rifecpp GIT_REPOSITORY https://github.com/playeriv65/rife.cpp GIT_TAG v0.2.4 GIT_SHALLOW TRUE)
FetchContent_MakeAvailable(rifecpp)
target_link_libraries(app PRIVATE rifecpp::rifecpp)
```

**Python**：安装 wheel 后，`rife.Interpolator()(first, second)` 输入输出都是 numpy 数组，不需要 PyTorch。[python](python/README.md)

**Android 的 Kotlin 和 Java**：`rife.frames(pictures, fps = 60.0)` 返回图片流，Gradle 通过 JitPack 获取库。[android](android/README.md)

**Android 的 C 接口**：`rife.cpp-<版本>-program-android-arm64.tar.gz` 里的库还会使用骁龙 8 Elite Gen 5 的 NPU。`librife.so` 适配 16 KB 内存页。[docs/hexagon.md](docs/hexagon.md)

**macOS 和 iOS 的 Swift**：在 Xcode 里添加这个包。[swift](swift/README.md)

**浏览器**：用 WebGPU 给 `<video>` 补帧。[web/npm](web/npm/README.md)

**Dart 和 Flutter**：`Interpolator(model).frames(film, fps: 60)` 返回图片流，计算不占用界面所在的 isolate，构建时自动下载动态库。[dart](dart/README.md)

**ComfyUI**：给视频补帧的节点。[comfyui](comfyui/README.md)

**mpv**，需要带 [VapourSynth](https://www.vapoursynth.com)：把 `rifecpp.dll` 或 `rifecpp.so` 和 `models` 文件夹放进 VapourSynth 的插件文件夹（[位置](vapoursynth/README.md)），再写一个脚本 `script.vpy`：

```python
from vapoursynth import core

core.rifecpp.RIFE(video_in, factor_num=2, realtime=0.7).set_output()
```

```
mpv --vf=vapoursynth=script.vpy video.mkv
```

有了 `realtime`，GPU 来不及时预设会自动换快一级；最快的一级也来不及，就少补几帧。写明的级别（`level="full-5"`）不会变。支持任意倍数和目标帧率、8 到 16 位的 YUV 和 RGB、可变帧率；切镜头处不补帧。全部参数见 [vapoursynth/README.md](vapoursynth/README.md)。

## MPV lazy 懒人包

给 mpv 懒人包（mpv-lazy）20260510 装上 RIFE 实时补帧，两种办法：

- [RIFE Kit](https://github.com/playeriv65/rife-kit/blob/main/README.zh.md)（[测试版可下载](https://github.com/playeriv65/rife-kit/releases)）：“工具 > 接入播放器”一个按钮完成，也能还原。
- 手动：下载[最新版本](https://github.com/playeriv65/rife.cpp/releases/latest)里的 `rife.cpp-<版本>-mpv-windows-x64.zip`，复制到两个文件夹，加一行快捷键。步骤见 [players/mpv-lazy](players/mpv-lazy/README.md)。

## PotPlayer

[RIFE Kit](https://github.com/playeriv65/rife-kit/blob/main/README.zh.md)（[测试版可下载](https://github.com/playeriv65/rife-kit/releases)）用同一个按钮装好，并自带 PotPlayer 缺少的 VapourSynth 和 Python。具体改动和脚本用法见 [docs/players.md](docs/players.md)。

## macOS

Apple 芯片 Mac 上的命令行程序 `rife`、C 库和 Python 包都用 Metal 计算。程序和 Python 包[也带 Vulkan 引擎](docs/metal.md#vulkan-on-a-mac)。2026-12-31 在 GitHub 的虚拟 Mac（M1，macOS 15 和 26）上测试通过。编译时的最低目标是 macOS 13。

下载的文件没有经过 Apple 公证。用 `pip`，或在终端里用 `curl` 和 `tar` 下载解压的可以直接运行；浏览器下载的程序会被系统拦下：执行 `xattr -dr com.apple.quarantine <文件夹>`，或在“系统设置 > 隐私与安全性”里允许。

## 编译

需要 CMake 3.21 和支持 C++17 的编译器。内核的编译器和 Vulkan 头文件会自动下载，并核对哈希值；不联网编译（F-Droid、Linux 发行版的做法）和从源码编译 Android 库见 [docs/building.md](docs/building.md)。ARM 版 Windows 上要加 `-T ClangCL`。

```
cmake -S . -B build -DRIFE_VAPOURSYNTH=ON -DRIFE_VAPOURSYNTH_INCLUDE=<VapourSynth4.h 所在的文件夹>
cmake --build build --config Release --parallel 8
```

加上 `-DRIFE_CUDA=ON` 会同时编译 CUDA 引擎（[docs/cuda.md](docs/cuda.md)）。在 Apple 芯片的 Mac 上，同样的命令编译的是 Metal 引擎，旁边另有一个 Vulkan 引擎，通过 MoltenVK 运行（[docs/metal.md](docs/metal.md#vulkan-on-a-mac)）。

默认模型用 `rife model.download model=rife-4.25-lite-enhanced` 下载。内核的说明见 [docs/vulkan.md](docs/vulkan.md)，驱动的限制和意外行为见 [docs/drivers.md](docs/drivers.md)。

## 许可证

Apache-2.0。VapourSynth 插件、内置引擎、mpv-lazy 脚本及其源码也可选 GPL-2.0-or-later。Windows 运行库例外见 [NOTICE](NOTICE)。两个模型的权重是 MIT，版权归 hzwer 所有。使用和参考的其他项目见 [NOTICE](NOTICE)。Windows 的程序还没有签名：[代码签名政策](docs/code_signing.md)。

## 致谢

- 模型：[RIFE (Practical-RIFE, hzwer)](https://github.com/hzwer/Practical-RIFE)
- 命令行参数：[rife-ncnn-vulkan (nihui)](https://github.com/nihui/rife-ncnn-vulkan)
