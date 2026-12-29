Pictures go to the GPU and back faster, and programs can hand them over ahead of time. The rest is as in [0.2.0](https://github.com/playeriv65/rife.cpp/releases/tag/v0.2.0), whose notes say how to start. 中文见下方。

| | Windows x64 | Linux x64 | Linux ARM64 |
|---|---|---|---|
| **Command line program `rife`**: videos, folders of pictures; takes the arguments of rife-ncnn-vulkan, with [few differences](https://github.com/playeriv65/rife.cpp/blob/v0.2.1/docs/cli.md#short-form) | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.1/rife.cpp-0.2.1-program-windows-x64.zip) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.1/rife.cpp-0.2.1-program-linux-x64.tar.gz) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.1/rife.cpp-0.2.1-program-linux-arm64.tar.gz) |
| C and C++ library | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.1/rife.cpp-0.2.1-library-windows-x64.zip) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.1/rife.cpp-0.2.1-library-linux-x64.tar.gz) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.1/rife.cpp-0.2.1-library-linux-arm64.tar.gz) |
| Python 3.10 and later | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.1/rife_cpp-0.2.1-py3-none-win_amd64.whl) | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.1/rife_cpp-0.2.1-py3-none-manylinux_2_28_x86_64.whl) | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.1/rife_cpp-0.2.1-py3-none-manylinux_2_28_aarch64.whl) |
| Filter for mpv with VapourSynth | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.1/rife.cpp-0.2.1-mpv-windows-x64.zip) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.1/rife.cpp-0.2.1-mpv-linux-x64.tar.gz) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.1/rife.cpp-0.2.1-mpv-linux-arm64.tar.gz) |
| Node for ComfyUI, needs the wheel | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.1/rife.cpp-0.2.1-comfyui.zip) | the same | the same |

Python: `python -m pip install -U rife-cpp`.

**Faster in the Python package and the node for ComfyUI.** 1080p RGB, level `quality`, ms per new frame with all copies, the two packages in turn on a Quadro RTX 6000, 2026-12-29. The engine alone takes 1.4 ms of it.

| | 0.2.0 | 0.2.1 |
|---|---:|---:|
| float32, three calls at a time | 9.0 | 4.5 |
| the same, into new memory for every frame, as the node for ComfyUI | 16.3 | 10.3 |
| float32, one call after the other | 16.2 | 6.1 |
| 8 bits, three calls at a time | 3.3 | 2.1 |
| 8 bits, one call after the other | 6.2 | 3.8 |

On a Radeon 780M, three calls at a time, float32 went from 13.0 to 11.2 ms; 8 bits stayed at 8.2 (2026-12-29). [How it was measured](https://github.com/playeriv65/rife.cpp/blob/main/docs/vulkan.md#between-the-memory-of-the-computer-and-the-gpu-2026-12-29).

**New functions**

- Python: `Interpolator.picture(array)` copies a picture once, straight to where the GPU reads it, which starts on it at once. It replaces `rife.Picture(array)` in a stream; that one still works ([example](https://github.com/playeriv65/rife.cpp/blob/v0.2.1/python/README.md)).
- C: `rife_prepare` and `rife_release` in [`rife.h`](https://github.com/playeriv65/rife.cpp/blob/v0.2.1/include/rife.h) do the same. Programs made for 0.2.0 run with this library as they are.

**Also changed**

- Pictures in floating point go to the GPU with 16 bits. Those made from 8 or 16 bits give the same new frames as before; others differ from 0.2.0 by up to 0.0012 of the range.
- Arm's Mali GPUs, with the library built for Android: a new frame at 1080p, level `quality`, takes 13.7 instead of 278 ms on a Galaxy Tab S10+ and 90 instead of 1311 on a Lenovo Tab P12 (2026-12-28 and 29, [docs/android.md](https://github.com/playeriv65/rife.cpp/blob/v0.2.1/docs/android.md#phones-and-tablets-of-a-device-farm)).

Wrong pictures or a crash: [tell us](https://github.com/playeriv65/rife.cpp/issues/new/choose). `sha256sum.txt` has the checksums. License: Apache-2.0, the weights MIT, parts of others in `NOTICE`.

---

## 中文

图片进出显卡更快了，程序也可以提前把图片交给显卡。其余和 [0.2.0](https://github.com/playeriv65/rife.cpp/releases/tag/v0.2.0) 相同，用法见那一版的说明。下载见上面的表；Python 包用 `python -m pip install -U rife-cpp` 更新。

**Python 包和 ComfyUI 节点更快。** 1080p RGB，`quality` 级，每个新帧的毫秒数，包含所有拷贝，两个版本的安装包在 Quadro RTX 6000 上轮流测，2026-12-29。其中引擎本身用 1.4 ms。

| | 0.2.0 | 0.2.1 |
|---|---:|---:|
| float32，同时三个调用 | 9.0 | 4.5 |
| 同上，每个新帧写进新分配的内存，ComfyUI 节点就是这样 | 16.3 | 10.3 |
| float32，一个接一个调用 | 16.2 | 6.1 |
| 8 位，同时三个调用 | 3.3 | 2.1 |
| 8 位，一个接一个调用 | 6.2 | 3.8 |

Radeon 780M 上同时三个调用时，float32 从 13.0 降到 11.2 ms，8 位仍是 8.2 ms（2026-12-29）。[测量方法](https://github.com/playeriv65/rife.cpp/blob/main/docs/vulkan.md#between-the-memory-of-the-computer-and-the-gpu-2026-12-29)。

**新函数**

- Python：`Interpolator.picture(array)` 只拷贝一次，直接放到显卡读取的地方，显卡立刻开始计算。处理连续画面时用它代替 `rife.Picture(array)`，后者仍然可用（[例子](https://github.com/playeriv65/rife.cpp/blob/v0.2.1/python/README.md)）。
- C：[`rife.h`](https://github.com/playeriv65/rife.cpp/blob/v0.2.1/include/rife.h) 里的 `rife_prepare` 和 `rife_release` 作用相同。为 0.2.0 编译的程序可以直接换用这个库。

**其他变化**

- 浮点图片以 16 位送进显卡。由 8 位或 16 位转换来的图片，结果和以前相同；其他图片和 0.2.0 最多相差取值范围的 0.0012。
- Arm 的 Mali 显卡，使用为 Android 编译的库：1080p、`quality` 级的一个新帧，Galaxy Tab S10+ 从 278 ms 降到 13.7 ms，Lenovo Tab P12 从 1311 ms 降到 90 ms（2026-12-28 和 29 日，[docs/android.md](https://github.com/playeriv65/rife.cpp/blob/v0.2.1/docs/android.md#phones-and-tablets-of-a-device-farm)）。

画面不对或者崩溃，请[告诉我们](https://github.com/playeriv65/rife.cpp/issues/new/choose)。校验值在 `sha256sum.txt`。许可证 Apache-2.0，权重 MIT，用到的其他项目见 `NOTICE`。
