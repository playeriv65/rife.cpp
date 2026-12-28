# <img src="app/icon/icon.svg" width="32" alt=""> rife.cpp

[English](README.md)

RIFE 的高性能 C++ 实现。开源，无依赖。核显即可实时补帧 4K 视频。

在你的显卡上，给视频的两帧之间补出新画面：把 24 帧变成 60 帧，或者做慢动作。

rife.cpp 用自己编写的 Vulkan 内核运行神经网络 [RIFE](https://github.com/hzwer/Practical-RIFE)，支持 NVIDIA 和 AMD 显卡，核显也行。不需要 Python，也不用为每种分辨率单独编译；[CUDA](docs/cuda.md) 可选。
有命令行程序、C 语言库、Python 包、mpv 滤镜和 ComfyUI 节点。

## 下载

**[最新版本](https://github.com/playeriv65/rife.cpp/releases/latest)**，支持 Windows 和 Linux（x64），已带模型。

| 文件 | |
|---|---|
| `rife.cpp-<版本>-program-...` | 命令行程序 `rife`，处理视频和图片文件夹 |
| `rife.cpp-<版本>-library-...` | C 和 C++ 库，支持 CMake 和 pkg-config |
| `rife_cpp-<版本>-....whl` | Python 包，输入输出是 numpy 数组 |
| `rife.cpp-<版本>-mpv-...` | 滤镜，用于带 VapourSynth 的 mpv |
| `rife.cpp-<版本>-comfyui.zip` | ComfyUI 节点，还需要 Python 包 |

显卡驱动更新到较新的版本即可。没有可用的显卡时由处理器计算，速度较慢，需要支持 AVX2（[docs/cpu.md](docs/cpu.md)）。引擎本身没有其他依赖，只有两样东西可能要另装：

- **ffmpeg**：只有用命令行程序处理视频文件时需要（[安装方法](#第一条命令)）；处理图片，以及使用 C 库、Python 包和滤镜都不需要。
- **Vulkan 加载器**：Windows 上由显卡驱动自带，Linux 上随 Mesa 驱动（AMD、Intel）一起安装。Ubuntu 上使用 NVIDIA 驱动时，如果缺少，安装 `libvulkan1`（Fedora 上叫 `vulkan-loader`）。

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
./rife device.list                                                     列出显卡
./rife device.benchmark                                                测出每一级在这块显卡上有多快，并检查画面对不对
./rife video.slow_motion input=clip.mp4 slowdown=4                     慢动作
./rife video.interpolate input=clip.mov fps=23.976 format=editing      输出 ProRes 422 HQ，给剪辑软件用
```

## 速度

1080p 算一张新画面，显卡计算的平均用时，单位毫秒。和放视频时一样，前一帧算过的部分直接沿用。读写视频、内存和显存之间的拷贝另算。

| `level` | Radeon 780M（笔记本核显，1.4 GHz） | Quadro RTX 6000（2018 年） | Tesla V100（2017 年），没用矩阵单元 | L40S |
|---|---:|---:|---:|---:|
| `all/4` | 14.4 | 1.83 | 2.74 | 0.85 |
| `720/4`，默认 | 7.4 | 1.08 | 1.65 | 0.52 |
| `720/3` | 4.6 | 0.79 | 1.19 | 0.38 |
| `480/3` | 3.0 | 0.62 | 1.00 | 0.32 |
| `360/3` | 2.4 | 0.53 | 0.90 | 0.28 |

用源代码里的测速程序 `bench` 在满载下测得：Quadro 和 L40S 是 2026-12-25，780M（Windows）和 V100 是 2026-12-23，当时的版本还没有最后几处改动。780M 的频率取决于笔记本：2.7 GHz 时 `720/4` 用 5.1 ms。P95、P99 和更多显卡见 [docs/vulkan.md](docs/vulkan.md)。
从 0.2 版起，NVIDIA RTX 20 系及以后的显卡可以用 `backend=cuda`，画面只有舍入误差的差别。在 Quadro RTX 6000、A40 和 L40S 上用时少 3%～13%：[docs/cuda.md](docs/cuda.md)。
24 帧补到 60 帧时，每个新画面有 20.8 ms 可用。级别写成“网络最多看到的行数/算到第几级”；`all/4` 是整幅画面跑完整个网络；1080p 下它的 LPIPS（衡量看得见的误差）不比 `720/4` 好。常用的有三个名字：`level=smooth`（360/3）、`balanced`（720/3）、`quality`（720/4），播放时按显卡的速度决定。见 [docs/levels.md](docs/levels.md)。

和其他程序的对比：同一台笔记本，网络都是 RIFE 4.25 lite，比现在自带的模型重，自带模型的用时见上表。ncnn 和 ONNX Runtime 用原版权重，由我们转换，实际耗时，2026-12-05 测得。rife.cpp 用我们微调过的权重，网络只看亮度，显卡计算时间，2026-12-22 测得。`all/4` 和它们一样，在原尺寸上跑完整个网络。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/speed-dark.zh.svg">
  <img alt="Radeon 780M 上 1080p 算一张新画面的毫秒数：ncnn 105.5，ONNX Runtime（DirectML）77.4，rife.cpp 18.2 到 2.5" src="docs/images/speed-light.zh.svg">
</picture>

在 Quadro RTX 6000 上，用原版 RIFE 4.25 lite 算一张 1080p 新画面的实际耗时：rife.cpp 2.6 ms，TensorRT 6.4，ONNX Runtime（CUDA）15.1，PyTorch 16.6，ncnn 19.7，2026-12-26 测得。[测法](docs/vulkan.md#beside-other-engines-on-one-card-2026-12-26)。

## 哪些地方是近似的

补出的画面和原版 PyTorch 代码的结果不会逐位相同：

- 网络的数值以 16 位浮点保存；
- 除 `all/4` 以外，网络看到的是缩小的画面，较快的级别还会提前结束。输出始终是原尺寸；
- 取像素用三次 B 样条，原版用双线性；
- 运动会在原尺寸画面上再修正一次，只做需要的区域；
- 同样两帧之间要补好几帧时，如果运动幅度允许，网络只算一次。

`off=all output_filter=bilinear` 可以关掉这些新增的做法。每一项的影响见 [docs/levels.md](docs/levels.md)。

## 在哪些设备上测过

| 设备 | 和 PyTorch 结果对比 | 测试的版本 |
|---|---|---|
| Linux 上的 NVIDIA：Quadro RTX 6000、Tesla V100、A40、L40S、RTX PRO 6000（Blackwell） | 正确 | 本版本 |
| Linux 上 Mesa 的 CPU 版 Vulkan | 正确 | 本版本 |
| Windows 上 Mesa 的 CPU 版 Vulkan：命令行程序和 Python 包 | 只试了一张简单的测试图，正确 | 本版本 |
| Linux 上的 NVIDIA H100 | 正确 | 2026-12-24 的版本 |
| Windows 上的 Radeon 780M | 正确 | 2026-12-26 的版本 |
| 骁龙 8 Elite Gen 5，只测了库 | 正确 | 2026-12-23 的版本 |

在别的设备上试过的话，欢迎[告诉我们结果](https://github.com/playeriv65/rife.cpp/issues/new/choose)。

## 模型

自带 `4.25.lite-exits`：RIFE 4.25.lite，由我们微调 10 轮，更快，也能提前结束。它是实验性的原型。从头训练的模型以后发布，`nightly` 是它还没练完的版本。

```
./rife model.list which=all
./rife model.download model=nightly
```

源代码里的 `tools/convert.py` 可以把 RIFE 4.25 或 4.25.lite 的 `flownet.pkl` 转成模型文件。

## 在程序和播放器里使用

**C 和 C++**：接口都在 [include/rife.h](include/rife.h)；CMake 用 `rife::rife`，pkg-config 用 `rife`。[例子](example)

**Python**：安装 wheel 后，`rife.Interpolator()(first, second)` 输入输出都是 numpy 数组，不需要 PyTorch。[python](python/README.md)

**ComfyUI**：给视频补帧的节点。[comfyui](comfyui/README.md)

**mpv**，需要带 [VapourSynth](https://www.vapoursynth.com)：把 `rifecpp.dll` 或 `rifecpp.so` 和 `models` 文件夹放进 VapourSynth 的插件文件夹（[位置](vapoursynth/README.md)），再写一个脚本 `script.vpy`：

```python
from vapoursynth import core

core.rifecpp.RIFE(video_in, factor_num=2, realtime=0.7).set_output()
```

```
mpv --vf=vapoursynth=script.vpy video.mkv
```

有了 `realtime`，显卡来不及时预设会自动换快一级；最快的一级也来不及，就少补几帧。写明的级别（`level="all/4"`）不会变。支持任意倍数和目标帧率、8 到 16 位的 YUV 和 RGB、可变帧率；切镜头处不补帧。全部参数见 [vapoursynth/README.md](vapoursynth/README.md)。mpv-lazy 有现成的脚本：[players/mpv-lazy](players/mpv-lazy)。

## 还没发布的

RIFE Kit：给同一个引擎加上窗口，有处理视频的工具和播放器。Android：库已经能在手机上运行（[docs/android.md](docs/android.md)），还没有下载。浏览器版见 [web](web/README.md)。macOS：引擎和命令行程序可以从源码编译，2026-12-27 在 GitHub 的虚拟 M1 上测试通过（[docs/metal.md](docs/metal.md)），还没有下载。

## 编译

需要 CMake 3.21 和支持 C++17 的编译器。内核的编译器和 Vulkan 头文件会自动下载，并核对哈希值。

```
cmake -S . -B build -DRIFE_VAPOURSYNTH=ON -DRIFE_VAPOURSYNTH_INCLUDE=<VapourSynth4.h 所在的文件夹>
cmake --build build --config Release --parallel 8
```

加上 `-DRIFE_CUDA=ON` 会同时编译 CUDA 引擎（[docs/cuda.md](docs/cuda.md)）。在 Apple 芯片的 Mac 上，同样的命令编译的是 Metal 引擎，代替 Vulkan（[docs/metal.md](docs/metal.md)）。

默认模型用 `rife model.download model=4.25.lite-exits` 下载。内核的说明见 [docs/vulkan.md](docs/vulkan.md)。

## 许可证

Apache-2.0。`4.25.lite-exits` 的权重是 MIT，源自 hzwer 的权重，版权归 hzwer 所有。使用和参考的其他项目见 [NOTICE](NOTICE)。Windows 的程序还没有签名：[代码签名政策](docs/code_signing.md)。
