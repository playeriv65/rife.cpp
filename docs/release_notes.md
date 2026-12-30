Exact frame times in players, the original RIFE 4.25 lite, frames that stay in the memory of the GPU, and a library of less than a third of the size. How to start: [README](https://github.com/playeriv65/rife.cpp/blob/v{version}/README.md). 中文见下方。

| | Windows x64 | Linux x64 | Linux ARM64 |
|---|---|---|---|
| **Command line program `rife`**: videos, folders of pictures; takes the arguments of rife-ncnn-vulkan, with [few differences](https://github.com/playeriv65/rife.cpp/blob/v{version}/docs/cli.md#short-form) | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-program-windows-x64.zip) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-program-linux-x64.tar.gz) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-program-linux-arm64.tar.gz) |
| C and C++ library | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-library-windows-x64.zip) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-library-linux-x64.tar.gz) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-library-linux-arm64.tar.gz) |
| Python 3.10 and later | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife_cpp-{version}-py3-none-win_amd64.whl) | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife_cpp-{version}-py3-none-manylinux_2_28_x86_64.whl) | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife_cpp-{version}-py3-none-manylinux_2_28_aarch64.whl) |
| Filter for mpv with VapourSynth | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-mpv-windows-x64.zip) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-mpv-linux-x64.tar.gz) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-mpv-linux-arm64.tar.gz) |
| Node for ComfyUI, needs the wheel | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-comfyui.zip) | the same | the same |

Python: `python -m pip install -U rife-cpp`.

**Fixed**

- Films with 23.976 frames per second, played at 60 where VapourSynth is a DirectShow filter, as in Frelio: some new frames had wrong times. They are exact now.
- `rife` skips empty arguments, as some programs pass them.
- float32 pictures that are already in the memory of the GPU are rounded to 16 bits like those in the computer's memory; the last bit can differ from 0.2.1.

**New**

- **The original RIFE 4.25 lite** by hzwer, in RGB, with the pictures of its PyTorch code: `rife model.download model=rife-4.25-lite`, then `-m rife-4.25-lite`. A new 1080p frame takes 2.33 ms on a Quadro RTX 6000 and 15.5 ms on a Radeon 780M.
- **Smaller**: `rife.dll` has 1.9 MB, `librife.so` 2.0 MB.
- **Frames stay in the memory of the GPU**, for programs that have them there: textures of Direct3D 11 and 12, also straight from a decoder, addresses of CUDA, memory exported by Vulkan, dma-buf. A 4K BGRA frame on a Quadro RTX 6000, level `balanced`: 3.24 ms in place of 11.17. [How](https://github.com/playeriv65/rife.cpp/blob/v{version}/docs/shared_memory.md)
- **Python**: tensors of PyTorch on an NVIDIA GPU choose CUDA by themselves and stay there: 1.87 ms for a new 1080p frame on a Quadro RTX 6000, level `quality`.
- **For apps**: small packages for [Kotlin and Java on Android](https://github.com/playeriv65/rife.cpp/blob/v{version}/android/README.md), [Swift on macOS and iOS](https://github.com/playeriv65/rife.cpp/blob/v{version}/swift/README.md), [Dart and Flutter](https://github.com/playeriv65/rife.cpp/blob/v{version}/dart/README.md).
- On a OnePlus 15 the first new frame is there after 2.3 s with an empty cache, later after 0.2 s.

**When you update**

- The bundled model is now called **RIFE 4.25 lite enhanced**; its weights are the same. Scripts that name `4.25.lite-exits` write `rife-4.25-lite-enhanced`. In MPV lazy also replace `MEMC_RIFE_VK.vpy` and `rife.lua`.
- Folders and files in the archives keep their names from now on, whatever the version, and `files.json` in each has size and SHA-256 of every file.
- Programs made for 0.2.0 or 0.2.1 run with this library as they are.

[How everything was measured](https://github.com/playeriv65/rife.cpp/blob/v{version}/docs/numbers.md). Wrong pictures or a crash: [tell us](https://github.com/playeriv65/rife.cpp/issues/new/choose). `sha256sum.txt` has the checksums. License: Apache-2.0, the weights MIT, parts of others in `NOTICE`.

---

## 中文

播放器里的帧时间准确了，可以用 RIFE 4.25 lite 原版权重，画面可以一直留在显存里，库的体积不到原来的三分之一。用法见 [README](https://github.com/playeriv65/rife.cpp/blob/v{version}/README.zh.md)。下载见上面的表；Python 包用 `python -m pip install -U rife-cpp` 更新。

**修复**

- 通过 DirectShow 滤镜使用 VapourSynth 时（例如 Frelio），23.976 帧的影片补到 60 帧，部分新帧的时间是错的，现在准确。
- `rife` 会跳过空参数，有些程序会这样传。
- 已经在显存里的 float32 图片，现在和内存里的图片用同样的方式舍入到 16 位；最后一位可能和 0.2.1 不同。

**新增**

- **RIFE 4.25 lite 原版权重**（hzwer），RGB 输入，画面和原版 PyTorch 代码一致：先 `rife model.download model=rife-4.25-lite`，再用 `-m rife-4.25-lite`。1080p 一个新帧，Quadro RTX 6000 用 2.33 ms，Radeon 780M 用 15.5 ms。
- **体积更小**：`rife.dll` 1.9 MB，`librife.so` 2.0 MB。
- **画面留在显存里**，适合画面本来就在显存里的程序：Direct3D 11 和 12 的贴图（解码器直接输出的也可以）、CUDA 地址、Vulkan 导出的显存、dma-buf。Quadro RTX 6000 上一个 4K BGRA 新帧，`balanced` 级，从 11.17 ms 降到 3.24 ms。[用法](https://github.com/playeriv65/rife.cpp/blob/v{version}/docs/shared_memory.md)
- **Python**：NVIDIA 显卡上的 PyTorch 张量会自动选用 CUDA，全程留在显存里。Quadro RTX 6000 上 1080p、`quality` 级，一个新帧 1.87 ms。
- **给应用开发者**：[Android 的 Kotlin 和 Java](https://github.com/playeriv65/rife.cpp/blob/v{version}/android/README.md)、[macOS 和 iOS 的 Swift](https://github.com/playeriv65/rife.cpp/blob/v{version}/swift/README.md)、[Dart 和 Flutter](https://github.com/playeriv65/rife.cpp/blob/v{version}/dart/README.md) 的小库。
- 一加 15 上没有缓存时 2.3 秒出第一个新帧，之后 0.2 秒。

**更新时注意**

- 自带的模型改名为 **RIFE 4.25 lite enhanced**，权重没有变。脚本里写着 `4.25.lite-exits` 的，改成 `rife-4.25-lite-enhanced`。MPV lazy 里的 `MEMC_RIFE_VK.vpy` 和 `rife.lua` 也要一起换。
- 从这一版起，压缩包里的文件夹名和文件名不再随版本变化，每个包里的 `files.json` 列出每个文件的大小和 SHA-256。
- 为 0.2.0 或 0.2.1 编译的程序可以直接换用这个库。

[测量方法](https://github.com/playeriv65/rife.cpp/blob/v{version}/docs/numbers.md)。画面不对或者崩溃，请[告诉我们](https://github.com/playeriv65/rife.cpp/issues/new/choose)。校验值在 `sha256sum.txt`。许可证 Apache-2.0，权重 MIT，用到的其他项目见 `NOTICE`。
