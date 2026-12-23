# rife.cpp

[English](README.md)

实时视频补帧：24 帧、30 帧的影片补到 60 帧播放。只要显卡支持 Vulkan 就能用，笔记本的核显也可以。新画面由神经网络 [RIFE](https://github.com/hzwer/Practical-RIFE) 生成。
rife.cpp 包含一个没有外部依赖的 C++ 库、一个给 mpv 等播放器用的 VapourSynth 插件，和一个命令行程序。

![两帧之间的新画面，三种做法和真实画面的对比](docs/images/comparison.jpg)

*30 帧影片里，两帧之间补出来的一帧。左上：两帧直接混合；右上：传统运动补偿（MVTools）；左下：rife.cpp 的 `high` 档；右下：真实画面。素材：Chimera，Netflix Open Content，CC BY 4.0。*

**开发中。** 还没有正式版本，接口和模型文件仍会变化。

## 速度

1920 × 1080，补一帧需要的毫秒数。播放 60 帧时，每帧有 16.7 毫秒。

| 档位 | Radeon 780M（笔记本核显） | Quadro RTX 6000（2018 年） |
|---|---:|---:|
| `fastest` 最快 | 2.7 | 0.7 |
| `fast` 较快 | 3.2 | 0.7 |
| `balanced` 均衡 | 4.7 | 1.0 |
| `high` 高画质 | 9.1 | 1.8 |
| `best` 最高画质 | 17.8 | 3.4 |

24 帧补到 60 帧时，相邻两帧之间要补两帧，网络只算一次。780M 补这两帧一共要 3.5 毫秒（`fastest`）到 10.5 毫秒（`high`），可用时间是 41.7 毫秒。骁龙 8 Elite Gen 5 手机用 `high` 档播放 1080p 影片，
整机功耗 2.1 瓦，已含屏幕（[docs/android.md](docs/android.md)）。

各档位的画质评分见 [docs/levels.md](docs/levels.md)。

## 特点

- **一个 11 MB 的模型文件适用于所有分辨率。** 不用为每种分辨率编译引擎，不需要 Python、CUDA 或 TensorRT。
- **音画同步。** 每个新画面都有自己的时间，逐帧跟随原片的时长，可变帧率的视频也不会越放越偏。
- **任意倍数，任意目标帧率。**
- **直接使用播放器的画面格式：** YUV 4:2:0、4:2:2、4:4:4 或 RGB，8 到 16 位。
- **切镜头处不补帧，** 重复帧不占用显卡，拖动进度不用重新加载网络。
- **自动跟上播放。** 显卡来不及时，插件会换到更快的档位，画面不会停下来等。

## 支持的设备

需要 Vulkan 1.3 和 16 位浮点。驱动支持矩阵单元（`VK_KHR_cooperative_matrix`）时最快：NVIDIA 从 RTX 20 系起，AMD 从 Radeon RX 7000 系和 780M 起。其他显卡使用普通运算，慢 1.4 到 2 倍。
`rife device.list` 会显示你的显卡用哪一种。

| | |
|---|---|
| Linux，NVIDIA | 已测试 |
| Windows，AMD | 已在 Radeon 780M 上测试 |
| Android，骁龙 | 已在一部手机上测试，目前只有库 |
| Windows，NVIDIA；Intel；其他手机 | 应该可以用，还没测试 |
| macOS | 计划中 |

在其他设备上试过的话，欢迎[告诉我们结果](https://github.com/playeriv65/rife.cpp/issues/new/choose)。

## 使用

**mpv。** 需要带 [VapourSynth](https://www.vapoursynth.com) 的 mpv。把 `rifecpp.dll` 或 `rifecpp.so` 和 `models` 文件夹放进 VapourSynth 的插件文件夹，再写一个脚本：

```python
from vapoursynth import core

core.rifecpp.RIFE(video_in, factor_num=2).set_output()
```

```
mpv --vf=vapoursynth=script.vpy video.mkv
```

[mpv-lazy](https://github.com/hooke007/mpv_PlayKit) 有现成的脚本，会按屏幕刷新率选择帧率：[players/mpv-lazy](players/mpv-lazy)。全部参数见 [vapoursynth/README.md](vapoursynth/README.md)。

**视频文件。** 需要 ffmpeg。

```
rife video.interpolate input=clip.mp4 fps=60
```

全部操作和参数见 [docs/cli.md](docs/cli.md)。

**在程序里调用。** C 接口都在 [include/rife.h](include/rife.h)：为一种视频格式打开模型，然后取任意两帧之间任意时刻的画面。

## 编译

需要 CMake 3.20 和支持 C++17 的编译器。着色器编译器和 Vulkan 头文件会自动下载，并核对哈希值。

```
cmake -S . -B build -DRIFE_VAPOURSYNTH=ON -DRIFE_VAPOURSYNTH_INCLUDE=<VapourSynth4.h 所在的文件夹>
cmake --build build --config Release --parallel 8
```

模型文件在 [models-20261222](https://github.com/playeriv65/rife.cpp/releases/tag/models-20261222) 里，下载后放进 `models/`。计算过程见 [docs/vulkan.md](docs/vulkan.md)。

## 模型

| 名称 | |
|---|---|
| `4.25.lite-exits` | 默认模型，从 Practical-RIFE 4.25.lite 的权重微调而来，网络可以提前结束 |
| `nightly` | 我们从头训练的网络，还在训练，随时会变。目前大幅度运动较弱 |

画面和 Practical-RIFE 不完全相同：网络只看亮度，颜色跟着一起移动；取像素用三次 B 样条，比原版的双线性更清晰；运动会在原尺寸画面上再修正一次。`tools/convert.py` 可以把 RIFE 4.25 或 4.25.lite 的
`flownet.pkl` 转成模型文件。

## 许可证

Apache-2.0。`4.25.lite-exits` 的权重是 MIT，源自 hzwer 的权重。使用和参考的其他项目见 [NOTICE](NOTICE)。
