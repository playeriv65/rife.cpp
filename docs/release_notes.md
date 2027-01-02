Downloads for Windows on ARM and Macs with Apple silicon. Android apps can now run on the processor. How to start: [README](https://github.com/playeriv65/rife.cpp/blob/v{version}/README.md). 中文见下方。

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

- Windows ARM64 and macOS now have a command line program, C library and Python wheel. On a Mac they use Metal. The program and wheel also include [Vulkan](https://github.com/playeriv65/rife.cpp/blob/v{version}/docs/metal.md#vulkan-on-a-mac).
- The Android library for Kotlin and Java runs from Android 7 on. It uses the processor for bitmaps when it cannot use the GPU. Recompile your app.
- The NPU of the Snapdragon 888 and 8 Gen 1 works too. Every Snapdragon NPU is checked on a known picture first; the GPU computes alone where the check fails.
- Vulkan runs on more phones: drivers with only the guaranteed limits, such as Samsung's, are no longer refused.
- Faster on Intel's Arc 140V. Each GPU now times two ways to store the picture at the first start and keeps the faster one.
- You can distribute the VapourSynth plugin, its built-in engine and the mpv-lazy scripts under Apache-2.0 or GPL-2.0-or-later. See [NOTICE](https://github.com/playeriv65/rife.cpp/blob/v{version}/NOTICE).

**Fixed**

- On Windows, Intel's driver no longer crashes at the first start, while it compiles the kernels.
- The CUDA engine opens on a GeForce RTX 3070 Ti with Windows. 0.2.3 stopped there with `device kernel image is invalid`.
- On Android, closing the library now returns unused memory to the system.
- The Android library uses the GPU's matrix instructions on Snapdragon phones that have them. A kernel was missing and it took the slower way: on a Snapdragon 8 Elite Gen 5, 1080-5 is about 1.5 times as fast.

**When you update**

- Levels count the blocks that run. Change `720/3` to `720-4`, `720/4` to `720-5` and `all/4` to `full-5`. The last one is shown as `1080-5` at 1080p. Presets such as `quality` keep their names.
- In C, replace `rife_gain.block` with `rife_gain.blocks` and read it as a count. To set `npu_wait`, call `rife_open_sized(&options, sizeof(options), &video)`. The original `rife_open` uses `event`.

[How everything was measured](https://github.com/playeriv65/rife.cpp/blob/v{version}/docs/numbers.md). Wrong pictures or a crash: [tell us](https://github.com/playeriv65/rife.cpp/issues/new/choose). `sha256sum.txt` has the checksums. License: Apache-2.0, the weights MIT, parts of others in `NOTICE`.

---

## 中文

新增 Windows ARM64 和 Apple 芯片 Mac 的下载包。Android 应用现在也能用 CPU 补帧。用法见 [README](https://github.com/playeriv65/rife.cpp/blob/v{version}/README.zh.md)。下载见上面的表；Python 包用 `python -m pip install -U rife-cpp` 更新。附件里还有 Android 的 `rife.cpp-{version}-program-android-arm64.tar.gz`（[Kotlin 和 Java 的库](https://github.com/playeriv65/rife.cpp/blob/v{version}/android/README.md)）和[浏览器](https://github.com/playeriv65/rife.cpp/blob/v{version}/web/npm/README.md)的 `rife.cpp-{version}-npm.tgz`；名字里带 `update` 的两个文件只供 RIFE Kit 使用。

**C 和 C++** 库不再附带模型。单独下载上面的 `rife-4.25-lite-enhanced-20261223.gguf`，按 `sha256sum.txt` 核对 SHA-256，把路径传给 `rife_options.model`。桌面程序和 mpv 滤镜仍在 `models/` 里附带模型。

**CUDA 引擎**从程序和库里拆出。解压同版本 CUDA 包，把 `rife-cuda.dll` 或 `librife-cuda.so` 放到可执行文件、动态库或 VapourSynth 插件旁边，指定 `backend=cuda`（VapourSynth 里写 `backend="cuda"`）。Python wheel 仍带模型，Windows 和 Linux x64 还带 CUDA。

macOS 的文件没有经过 Apple 公证。用 `pip`，或在终端里用 `curl` 和 `tar` 下载解压的可以直接运行；浏览器下载的程序会被系统拦下：执行 `xattr -dr com.apple.quarantine <文件夹>`，或在“系统设置 > 隐私与安全性”里允许。

**新增**

- Windows ARM64 和 macOS 都有了命令行程序、C 库和 Python wheel。Mac 上默认用 Metal，程序和 wheel 还带 [Vulkan 引擎](https://github.com/playeriv65/rife.cpp/blob/v{version}/docs/metal.md#vulkan-on-a-mac)。
- Kotlin 和 Java 库从 Android 7 起就能用。GPU 不可用时，可以用 CPU 处理位图。请重新编译应用。
- 骁龙 888 和 8 Gen 1 的 NPU 也能用了。每种骁龙 NPU 都先用一张已知画面自检，不通过就只用 GPU。
- Vulkan 支持更多手机：只提供规范最低限度的驱动（例如三星的）不再被拒绝。
- Intel Arc 140V 上更快。每块 GPU 首次启动时会比较两种画面存法，保留更快的一种。
- 分发 VapourSynth 插件、内置引擎和 mpv-lazy 脚本时，可选 Apache-2.0 或 GPL-2.0-or-later，见 [NOTICE](https://github.com/playeriv65/rife.cpp/blob/v{version}/NOTICE)。

**修复**

- Windows 上首次启动编译内核时，Intel 显卡驱动可能崩溃，现已修复。
- CUDA 引擎在 Windows 的 GeForce RTX 3070 Ti 上能打开了。0.2.3 会报 `device kernel image is invalid`。
- Android 上关闭库时会把闲置内存还给系统。
- 在支持 GPU 矩阵指令的骁龙手机上，Android 库现在会用上这些指令。之前库里缺一个计算程序，只能走较慢的路径；在骁龙 8 Elite Gen 5 上，1080-5 档的速度约为原来的 1.5 倍。

**更新时注意**

- 级别的第二个数字现在表示运行的模块个数。`720/3` 改为 `720-4`，`720/4` 改为 `720-5`，`all/4` 改为 `full-5`，最后一项在 1080p 下显示为 `1080-5`。`quality` 等预设名不变。
- C 程序把 `rife_gain.block` 改为 `rife_gain.blocks`，按模块个数读取。要设置 `npu_wait`，调用 `rife_open_sized(&options, sizeof(options), &video)`。原来的 `rife_open` 使用 `event`。

[测量方法](https://github.com/playeriv65/rife.cpp/blob/v{version}/docs/numbers.md)。画面不对或者崩溃，请[告诉我们](https://github.com/playeriv65/rife.cpp/issues/new/choose)。校验值在 `sha256sum.txt`。许可证 Apache-2.0，权重 MIT，用到的其他项目见 `NOTICE`。
