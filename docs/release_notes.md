Less time per frame on NVIDIA, and Android programs that use the NPU of a Snapdragon. How to start: [README](https://github.com/playeriv65/rife.cpp/blob/v{version}/README.md). 中文见下方。

| | Windows x64 | Windows ARM64 | Linux x64 | Linux ARM64 | macOS (Apple processor) |
|---|---|---|---|---|---|
| **Command line program `rife`**: videos, folders of pictures; takes the arguments of rife-ncnn-vulkan, with [few differences](https://github.com/playeriv65/rife.cpp/blob/v{version}/docs/cli.md#short-form) | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-program-windows-x64.zip) | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-program-windows-arm64.zip) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-program-linux-x64.tar.gz) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-program-linux-arm64.tar.gz) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-program-macos-arm64.tar.gz) |
| C and C++ library, model below | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-library-windows-x64.zip) | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-library-windows-arm64.zip) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-library-linux-x64.tar.gz) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-library-linux-arm64.tar.gz) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-library-macos-arm64.tar.gz) |
| Optional CUDA engine | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-cuda-windows-x64.zip) | — | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-cuda-linux-x64.tar.gz) | — | — |
| Python 3.10 and later | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife_cpp-{version}-py3-none-win_amd64.whl) | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife_cpp-{version}-py3-none-win_arm64.whl) | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife_cpp-{version}-py3-none-manylinux_2_28_x86_64.whl) | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife_cpp-{version}-py3-none-manylinux_2_28_aarch64.whl) | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife_cpp-{version}-py3-none-macosx_13_0_arm64.whl) |
| Filter for mpv with VapourSynth | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-mpv-windows-x64.zip) | no VapourSynth there | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-mpv-linux-x64.tar.gz) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-mpv-linux-arm64.tar.gz) | — |
| Node for ComfyUI, needs the wheel | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-comfyui.zip) | the same | the same | the same | — |

The **C and C++ library** now comes without weights. Download [rife-4.25-lite-enhanced-20261223.gguf](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife-4.25-lite-enhanced-20261223.gguf), check its SHA-256 against `sha256sum.txt` and pass its path in `rife_options.model`. The desktop program and mpv filter still include the model in `models/`.

The **CUDA engine** has moved out of the program and library packages. Copy `rife-cuda.dll` or `librife-cuda.so` from the CUDA archive of this exact version beside the executable, shared library or VapourSynth plugin. Select `backend=cuda` (in VapourSynth, `backend="cuda"`). Python wheels still include the model and, on Windows and Linux x64, CUDA.

Python: `python -m pip install -U rife-cpp`. Further down: `rife.cpp-{version}-program-android-arm64.tar.gz` for Android ([for Kotlin and Java](https://github.com/playeriv65/rife.cpp/blob/v{version}/android/README.md)) and `rife.cpp-{version}-npm.tgz` for [browsers](https://github.com/playeriv65/rife.cpp/blob/v{version}/web/npm/README.md). The two `update` files are for RIFE Kit alone.

For apps: [library for iOS](https://github.com/playeriv65/rife.cpp/releases/download/v{version}/rife.cpp-{version}-library-ios.tar.gz) 16 and later.

The files for macOS are not notarised by Apple. What `pip`, or `curl` and `tar` in a terminal, bring runs as it is. After a download with a browser macOS refuses to open the program: take the mark off with `xattr -dr com.apple.quarantine <folder>`, or allow it in System Settings, Privacy & Security.

**New**

- **Faster on NVIDIA**, most of all with the original RIFE 4.25 lite: a new 1080p frame takes 2.33 ms on a Quadro RTX 6000, with `backend=cuda` 2.11 ms.
- **Every GPU tries its fastest kernels first.** If the test picture of the first start is wrong or the driver fails, slower ones take over. The result is kept until the driver changes.
- **Android**: program and C library to download. On a Snapdragon 8 Elite Gen 5 GPU and NPU compute together.
- **macOS**: program, C library and Python package to download, with Metal. The program and wheel also include [Vulkan](https://github.com/playeriv65/rife.cpp/blob/v{version}/docs/metal.md#vulkan-on-a-mac). The Dart package fetches the libraries for macOS and iOS.

**Fixed**

- From 24 to 60 frames per second some new frames differed a little from run to run. `rife`, and the mpv filter without `realtime`, now always give the same ones.
- Android: a film after one from another decoder failed, two films in one `Rife` could mix up their pictures, and some films had wrong colours.
- Windows: `rife.exe` loads no DLL from the folder that it is started in, and `RIFE_MODELS` may name a folder with letters of any language.

**When you update**

- A level is now written as lines and the number of blocks that run: `720/3` is `720-4`, `720/4` is `720-5`, `all/4` is `full-5` (shown as `1080-5` at 1080p). The old form is refused with the new name. In C, `rife_gain.block` is now `rife_gain.blocks`, the number of blocks.
- Programs built against 0.2.3 continue to run. To choose `npu_wait` in C, use `rife_open_sized(&options, sizeof(options), &video)`. The original functions use `event`. For the same frames in any order of calls use the new `rife_interpolate_one_of`.
- Kotlin: calls stay as they are, compile the app again. A picture in a `HardwareBuffer` stays on the GPU while you pass the same `Rife.Frame` object; the same time is not enough any more.

[How everything was measured](https://github.com/playeriv65/rife.cpp/blob/v{version}/docs/numbers.md). Wrong pictures or a crash: [tell us](https://github.com/playeriv65/rife.cpp/issues/new/choose). `sha256sum.txt` has the checksums. License: Apache-2.0, the weights MIT, parts of others in `NOTICE`.

---

## 中文

NVIDIA 上每帧用时更短，Android 程序可以使用骁龙的 NPU。用法见 [README](https://github.com/playeriv65/rife.cpp/blob/v{version}/README.zh.md)。下载见上面的表；Python 包用 `python -m pip install -U rife-cpp` 更新。附件里还有 Android 的 `rife.cpp-{version}-program-android-arm64.tar.gz`（[Kotlin 和 Java 的库](https://github.com/playeriv65/rife.cpp/blob/v{version}/android/README.md)）和[浏览器](https://github.com/playeriv65/rife.cpp/blob/v{version}/web/npm/README.md)的 `rife.cpp-{version}-npm.tgz`；名字里带 `update` 的两个文件只供 RIFE Kit 使用。

**C 和 C++** 库不再附带模型。单独下载上面的 `rife-4.25-lite-enhanced-20261223.gguf`，按 `sha256sum.txt` 核对 SHA-256，把路径传给 `rife_options.model`。桌面程序和 mpv 滤镜仍在 `models/` 里附带模型。

**CUDA 引擎**从程序和库里拆出。解压同版本 CUDA 包，把 `rife-cuda.dll` 或 `librife-cuda.so` 放到可执行文件、动态库或 VapourSynth 插件旁边，指定 `backend=cuda`（VapourSynth 里写 `backend="cuda"`）。Python wheel 仍带模型，Windows 和 Linux x64 还带 CUDA。

macOS 的文件没有经过 Apple 公证。用 `pip`，或在终端里用 `curl` 和 `tar` 下载解压的可以直接运行；浏览器下载的程序会被系统拦下：执行 `xattr -dr com.apple.quarantine <文件夹>`，或在“系统设置 > 隐私与安全性”里允许。

**新增**

- **NVIDIA 上更快**，RIFE 4.25 lite 原版权重提升最大：Quadro RTX 6000 上 1080p 一个新帧用 2.33 ms，加 `backend=cuda` 用 2.11 ms。
- **所有 GPU 都先尝试最快的内核。** 第一次启动时计算一张测试图，画面不对或驱动出错就换用较慢的内核。结果会保存，驱动更新后重新检查。
- **Android**：提供命令行程序和 C 库的下载。在骁龙 8 Elite Gen 5 上由 GPU 和 NPU 一起计算。
- **macOS**：命令行程序、C 库和 Python 包可直接下载，用 Metal。命令行程序和 Python 包[也带 Vulkan 引擎](https://github.com/playeriv65/rife.cpp/blob/v{version}/docs/metal.md#vulkan-on-a-mac)；Dart 包会下载 macOS 和 iOS 的库。

**修复**

- 24 帧补到 60 帧时，部分新帧每次运行的结果略有不同。现在 `rife` 和不带 `realtime` 的 mpv 滤镜每次结果都相同。
- Android：换到由另一个解码器解码的影片时会出错；同一个 `Rife` 处理两部影片时画面可能混淆；部分影片颜色不对。
- Windows：`rife.exe` 不再从启动时所在的文件夹加载 DLL；`RIFE_MODELS` 指向的路径可以含中文。

**更新时注意**

- 级别现在写成“行数-运行几个模块”：`720/3` 改为 `720-4`，`720/4` 改为 `720-5`，`all/4` 改为 `full-5`（1080p 下显示为 `1080-5`）。旧写法会被拒绝，并提示新名字。C 接口中 `rife_gain.block` 改为 `rife_gain.blocks`（模块个数）。
- 库和命令行新增 `npu_wait`，可选 `event`（默认）或 `semaphore`。按 0.2.3 编译的程序可继续运行。C 程序通过 `rife_open_sized(&options, sizeof(options), &video)` 选择等待方式。如果希望结果不受调用顺序影响，改用新函数 `rife_interpolate_one_of`。
- Kotlin：调用方式不变，应用需要重新编译。`HardwareBuffer` 里的画面，传入同一个 `Rife.Frame` 对象时才会留在 GPU 上，时间相同不再算同一帧。

[测量方法](https://github.com/playeriv65/rife.cpp/blob/v{version}/docs/numbers.md)。画面不对或者崩溃，请[告诉我们](https://github.com/playeriv65/rife.cpp/issues/new/choose)。校验值在 `sha256sum.txt`。许可证 Apache-2.0，权重 MIT，用到的其他项目见 `NOTICE`。
