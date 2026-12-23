The first release of rife.cpp: video frame interpolation with [RIFE](https://github.com/hzwer/Practical-RIFE) in real time, on any GPU with Vulkan 1.3 and 16-bit floating point.

| you want to | Windows | Linux |
|---|---|---|
| watch and convert videos | `rife.cpp-0.1.0-windows-x64-setup.exe`, or `…-windows-x64-portable.zip`, a folder without installation | `rife.cpp-0.1.0-linux-x64.tar.gz`, needs mpv 0.40 and ffmpeg |
| use it in your own mpv with VapourSynth | `rife.cpp-0.1.0-mpv-windows-x64.zip` | `rife.cpp-0.1.0-mpv-linux-x64.tar.gz` |
| call it from Python | `rife_cpp-0.1.0-py3-none-win_amd64.whl` | `rife_cpp-0.1.0-py3-none-manylinux_2_28_x86_64.whl` |
| call it from C or C++ | `rife.cpp-0.1.0-library-windows-x64.zip` | `rife.cpp-0.1.0-library-linux-x64.tar.gz` |
| add frames in ComfyUI | `rife.cpp-0.1.0-comfyui.zip` and the Python package | the same |

The model is in every package. Linux files need glibc 2.28 (Debian 10, Ubuntu 20.04) or later. The program `rife` for the command line is in the first packages; it takes the arguments of rife-ncnn-vulkan.

**Tested** on NVIDIA under Linux and on a Radeon 780M under Windows. **Not tested yet:** NVIDIA and Intel under Windows, Intel under Linux.
[Tell us](https://github.com/playeriv65/rife.cpp/issues/new/choose) if a picture is wrong or a driver stops; `rife device.benchmark` checks both.

**Known limits**
- The files for Windows are not signed yet, so SmartScreen may warn at the first start.
- The first start on a GPU prepares its kernels and takes some seconds longer.
- 0.x: functions and files may still change between 0.1 and 0.2, not within 0.1.

---

rife.cpp 的第一个版本：用 [RIFE](https://github.com/hzwer/Practical-RIFE) 实时补帧，支持 Vulkan 1.3 和 16 位浮点的显卡都能用。

| 用途 | Windows | Linux |
|---|---|---|
| 看视频、转换视频 | `rife.cpp-0.1.0-windows-x64-setup.exe`；不想安装就用 `…-windows-x64-portable.zip`，解压即用 | `rife.cpp-0.1.0-linux-x64.tar.gz`，需要系统里有 mpv 0.40 和 ffmpeg |
| 装进自己的 mpv（需要 VapourSynth） | `rife.cpp-0.1.0-mpv-windows-x64.zip` | `rife.cpp-0.1.0-mpv-linux-x64.tar.gz` |
| 在 Python 里调用 | `rife_cpp-0.1.0-py3-none-win_amd64.whl` | `rife_cpp-0.1.0-py3-none-manylinux_2_28_x86_64.whl` |
| 在 C 或 C++ 里调用 | `rife.cpp-0.1.0-library-windows-x64.zip` | `rife.cpp-0.1.0-library-linux-x64.tar.gz` |
| 在 ComfyUI 里补帧 | `rife.cpp-0.1.0-comfyui.zip` 加 Python 包 | 同左 |

每个包都带模型。Linux 需要 glibc 2.28（Debian 10、Ubuntu 20.04）或更新。命令行程序 `rife` 在第一行的包里，参数和 rife-ncnn-vulkan 相同。

**测试过：** Linux 上的 NVIDIA，Windows 上的 Radeon 780M。**还没测过：** Windows 上的 NVIDIA 和 Intel，Linux 上的 Intel。画面不对或驱动停止响应请[告诉我们](https://github.com/playeriv65/rife.cpp/issues/new/choose)，`rife device.benchmark` 会检查这两点。

**已知限制**
- Windows 的文件还没有签名，第一次打开时 SmartScreen 可能会提醒。
- 在一块显卡上第一次启动要准备着色器，会多等几秒。
- 0.x 阶段，0.1 到 0.2 之间接口和文件可能变化，0.1 之内不变。

[Code signing policy](https://github.com/playeriv65/rife.cpp/blob/main/docs/code_signing.md)
