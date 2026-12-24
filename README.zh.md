# rife.cpp

[English](README.md)

用你手上的显卡实时补帧：笔记本核显、手机、台式机显卡都可以。24 帧、30 帧的影片，按 60 帧或 120 帧播放。

rife.cpp 用自己编写的 Vulkan 内核运行神经网络 [RIFE](https://github.com/hzwer/Practical-RIFE)。它包含一个没有外部依赖的 C++ 库、一个 mpv 插件和一个命令行程序；加上图形界面，就是工具箱 RIFE Kit。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/speed-dark.zh.svg">
  <img alt="Radeon 780M 上 1080p 补一帧的毫秒数：ncnn 105.5，ONNX Runtime（DirectML）77.4，rife.cpp 18.2 到 2.5" src="docs/images/speed-light.zh.svg">
</picture>

同一台笔记本，都是 RIFE 4.25 lite。ncnn 和 ONNX Runtime 用的模型由我们转换；`best` 档和它们一样，在原尺寸上跑完整个网络。现在自带的模型更轻，用时见下面的表。

**开发中。** 还没有正式版本，接口和模型文件仍会变化。

## RIFE Kit

围绕 rife.cpp 的一组工具，都在一个窗口里：

- **工具**：补帧和慢动作把视频做成新文件，对比把原视频和结果放在一起看。
- **播放器**：边放边补帧，演示你的显卡实时能做到什么。
- **本机**：显卡有哪些功能，引擎用到了哪些，1080p 和 4K 下每一档有多快，推荐用哪一档。
- **设置**：语言和模型。

<img alt="播放器正在播放一部电影，帧率从 24 补到 60" src="docs/images/player.zh.jpg" width="800">

*影片：Tears of Steel，(CC) Blender Foundation | mango.blender.org，CC BY 3.0。*

在播放器里打开视频就按 60 帧播放，不用设置。第一次启动时会测一下显卡，推荐合适的档位。画面由 [mpv](https://mpv.io) 播放，mpv 能放的它都能放，按键也和 mpv 一样。字幕、声音、速度、画面各有一个按钮，点开就在影片上调，其余功能在右键菜单里；下次打开接着上次的位置放。

按 C 键，画面分成两半：左边补帧，右边是原片，也可以换成光流法（DIS）或电视芯片那类运动补偿（MEMC，按公开论文实现），全都边放边算。安装包里带了一小段演示影片。

Windows 有免安装的文件夹和安装包，Linux 使用系统里的 mpv：[docs/windows.md](docs/windows.md)，[代码签名政策](docs/code_signing.md)。

## 快

内核针对显卡的矩阵单元手写，使用 16 位浮点，并尽量少读写内存，因为核显的瓶颈是内存，不是算力。同样两帧原片之间要补的几帧，网络只算一次；原尺寸上的计算只在画面需要的地方做。
[docs/vulkan.md](docs/vulkan.md)

## 预算可以调

一个 11 MB 的模型文件包含五个档位。插件会测量每帧用了多久，播放中随时换档。显卡慢，就用简单一点的画面，不会让画面迟到。

| 档位 | Radeon 780M | Quadro RTX 6000（2018 年） |
|---|---:|---:|
| `fast` 较快 | 2.4 ms | 0.6 ms |
| `balanced` 均衡 | 3.0 ms | 0.7 ms |
| `high` 高画质 | 4.6 ms | 0.9 ms |
| `best` 最高画质 | 7.4 ms | 1.4 ms |
| `best`，处理文件时 | 14.4 ms | 2.5 ms |

以上是 1080p 补一帧的时间。24 帧补到 60 帧时，每帧有 20.8 ms 可用。各档画质评分见 [docs/levels.md](docs/levels.md)。

## 手机上也能跑

在骁龙 8 Elite Gen 5 上，GPU 负责取像素，NPU 负责算网络。24 帧影片补到 60 帧播放，整机功耗（含屏幕，亮度 96 尼特）：

| | 不补帧 | 补帧 |
|---|---:|---:|
| 1080p，`best` | 0.6 W | 2.1 W |
| 4K，`best` | 0.6 W | 2.3 W |

画面从视频解码器直接到屏幕，不经过 CPU 拷贝。其他手机只用 GPU。[docs/android.md](docs/android.md)

## 跨平台

| | 状态 |
|---|---|
| Linux，NVIDIA | 已测试 |
| Windows，AMD | 已在 Radeon 780M 上测试 |
| Android，骁龙 | 已在一部手机上测试，目前只有库 |
| Windows，NVIDIA；Intel；其他手机 | 应该可以用，还没测试 |
| 浏览器（WebGPU） | 已能在 Chrome 里播放和生成文件，未发布：[web](web/README.md) |
| macOS | 计划中 |
| RIFE Kit：Windows、Linux | 开发中；在虚拟机上测试过，试过的真实电脑还不多 |

所有平台共用一套引擎，不需要 CUDA、TensorRT 或 Python，也不用为每种分辨率单独编译。需要 Vulkan 1.3 和 16 位浮点。驱动支持 `VK_KHR_cooperative_matrix` 时最快（NVIDIA 从 RTX 20 系起，AMD 从 Radeon RX 7000 系和
780M 起），其他显卡使用普通运算，耗时最多为 1.3 倍。在别的设备上试过的话，欢迎[告诉我们结果](https://github.com/playeriv65/rife.cpp/issues/new/choose)。

## 为播放而做

- 每个新画面都有自己的时间，逐帧跟随原片的时长，可变帧率的视频也能保持音画同步。
- 任意倍数，任意目标帧率；直接使用播放器的画面格式：YUV 4:2:0、4:2:2、4:4:4 或 RGB，8 到 16 位。
- 切镜头处不补帧，重复帧不占用显卡，拖动进度不用重新加载网络。

## 使用

**mpv。** 需要带 [VapourSynth](https://www.vapoursynth.com) 的 mpv。把 `rifecpp.dll` 或 `rifecpp.so` 和 `models` 文件夹放进 VapourSynth 的插件文件夹，再写一个脚本：

```python
from vapoursynth import core

core.rifecpp.RIFE(video_in, factor_num=2).set_output()
```

```
mpv --vf=vapoursynth=script.vpy video.mkv
```

内置 rife.cpp、不需要 VapourSynth 的 mpv 在 [players/mpv](players/mpv)（许可证和 mpv 一样，是 LGPL 2.1 或更新），Windows 版 RIFE Kit 带的就是它。[mpv-lazy](https://github.com/hooke007/mpv_PlayKit) 有现成的脚本，会按屏幕刷新率选择帧率：[players/mpv-lazy](players/mpv-lazy)。全部参数见 [vapoursynth/README.md](vapoursynth/README.md)。

**文件。** 程序 `rife` 的参数和 [rife-ncnn-vulkan](https://github.com/nihui/rife-ncnn-vulkan) 相同，可以直接替换；也能处理视频，需要 ffmpeg。剪辑时统一帧率：`rife video.interpolate input=clip.mov fps=23.976 format=editing`，输出 ProRes 422 HQ。全部用法见 [docs/cli.md](docs/cli.md)。

```
rife -i clip.mp4 -o out.mp4 -r 60      一段视频
rife -i frames/ -o out/                一个文件夹的 png、jpg 或 webp
```

**在程序里调用。** 三种方式，每次发布各有一个包：

- C：接口都在 [include/rife.h](include/rife.h)；CMake 用 `rife::rife`，pkg-config 用 `rife`。[例子](example)
- Python：`rife.Interpolator()(first, second)`，输入输出是 numpy 数组，不需要 PyTorch 和 CUDA。[python](python)
- ComfyUI：给视频补帧的节点。[comfyui](comfyui)

## 编译

需要 CMake 3.21 和支持 C++17 的编译器。着色器编译器和 Vulkan 头文件会自动下载，并核对哈希值。

```
cmake -S . -B build -DRIFE_VAPOURSYNTH=ON -DRIFE_VAPOURSYNTH_INCLUDE=<VapourSynth4.h 所在的文件夹>
cmake --build build --config Release --parallel 8
```

默认模型用 `rife model.download model=4.25.lite-exits` 下载。

## 模型和画面

| 名称 | |
|---|---|
| `4.25.lite-exits` | 自带的模型：Practical-RIFE 4.25.lite，由我们微调 10 轮，更快，也能提前结束。实验性质 |
| `nightly` | 我们从头训练的网络，还没练完 |

更多、更新的模型在 RIFE Kit 的“设置”页，或者用命令：

```
rife model.list which=all
rife model.download model=nightly
```

列表在 [models/models.json](models/models.json)。下载的模型在程序更新后还在。

<img alt="两帧之间的新画面，三种做法和真实画面的对比" src="docs/images/comparison.jpg" width="560">

*左上：两帧直接混合；右上：传统运动补偿（MVTools）；左下：rife.cpp；右下：真实画面。素材：Chimera，Netflix Open Content，CC BY 4.0。*

画面就是 RIFE 的效果，有两处小差别：取像素用了更清晰的滤波（三次 B 样条），运动会在原尺寸画面上再修正一次。`tools/convert.py` 可以把 RIFE 4.25 或 4.25.lite 的 `flownet.pkl` 转成模型文件。

## 许可证

Apache-2.0。RIFE Kit 的演示片段选自 Tears of Steel，(CC) Blender Foundation | mango.blender.org，CC BY 3.0。`4.25.lite-exits` 的权重是 MIT，源自 hzwer 的权重。使用和参考的其他项目见 [NOTICE](NOTICE)。
