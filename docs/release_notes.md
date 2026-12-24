| | Windows | Linux |
|---|---|---|
| **Use it on videos**: RIFE Kit, the tools in one window: frame interpolation, slow motion, comparison, a player, the speed of your GPU | [installer](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/RIFE-Kit-0.1.0-windows-x64-setup.exe), [folder without installation](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/RIFE-Kit-0.1.0-windows-x64-portable.zip) | [folder](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/RIFE-Kit-0.1.0-linux-x64.tar.gz), needs mpv 0.40 and ffmpeg |
| **Build software**: C and C++ library | [library](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/rife.cpp-0.1.0-library-windows-x64.zip) | [library](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/rife.cpp-0.1.0-library-linux-x64.tar.gz) |
| Python | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/rife_cpp-0.1.0-py3-none-win_amd64.whl) | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/rife_cpp-0.1.0-py3-none-manylinux_2_28_x86_64.whl) |
| your own mpv with VapourSynth | [filter](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/rife.cpp-0.1.0-mpv-windows-x64.zip) | [filter](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/rife.cpp-0.1.0-mpv-linux-x64.tar.gz) |
| ComfyUI | [node](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/rife.cpp-0.1.0-comfyui.zip) and the wheel | the same |

## What changed

The first release of rife.cpp: video frame interpolation with [RIFE](https://github.com/hzwer/Practical-RIFE) in real time, on any GPU with Vulkan 1.3 and 16-bit floating point.

## Good to know

The model is in every package. More and newer ones: the page "Settings" of RIFE Kit, or `rife model.list which=all` and `rife model.download`. Linux files need glibc 2.28 (Debian 10, Ubuntu 20.04) or later. The program `rife` for the command line is in RIFE Kit; it takes the arguments of rife-ncnn-vulkan.
`sha256sum.txt` has the checksums of all files.

RIFE Kit brings a short demo, an excerpt of Tears of Steel, (CC) Blender Foundation | mango.blender.org, CC BY 3.0. It shows new frames on the left and the film as it is on the right; the key C does that with any film, and changes the right half to new frames by optical flow (DIS) and by motion compensation as TV chips do it (MEMC, from published papers), made while the film plays.

**Tested** on NVIDIA under Linux and on a Radeon 780M under Windows. **Not tested yet:** NVIDIA and Intel under Windows, Intel under Linux.
[Tell us](https://github.com/playeriv65/rife.cpp/issues/new/choose) if a picture is wrong or a driver stops; `rife device.benchmark` checks both.

**Known limits**
- The files for Windows are not signed yet, so SmartScreen may warn at the first start.
- On a new GPU or after an update of its driver the kernels have to be compiled. A film plays with its own frames for these seconds, on phones up to half a minute, and then gets new ones.
- 0.x: functions and files may still change between 0.1 and 0.2, not within 0.1.

---

| | Windows | Linux |
|---|---|---|
| **处理视频**：RIFE Kit，一个窗口里的工具箱：补帧、慢动作、对比、播放器、显卡测速 | [安装包](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/RIFE-Kit-0.1.0-windows-x64-setup.exe)，[免安装的文件夹](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/RIFE-Kit-0.1.0-windows-x64-portable.zip) | [文件夹](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/RIFE-Kit-0.1.0-linux-x64.tar.gz)，需要系统里有 mpv 0.40 和 ffmpeg |
| **做软件**：C 和 C++ 库 | [库](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/rife.cpp-0.1.0-library-windows-x64.zip) | [库](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/rife.cpp-0.1.0-library-linux-x64.tar.gz) |
| Python | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/rife_cpp-0.1.0-py3-none-win_amd64.whl) | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/rife_cpp-0.1.0-py3-none-manylinux_2_28_x86_64.whl) |
| 自己的 mpv（需要 VapourSynth） | [滤镜](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/rife.cpp-0.1.0-mpv-windows-x64.zip) | [滤镜](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/rife.cpp-0.1.0-mpv-linux-x64.tar.gz) |
| ComfyUI | [节点](https://github.com/playeriv65/rife.cpp/releases/download/v0.1.0/rife.cpp-0.1.0-comfyui.zip)，加上 wheel | 同左 |

## 变化

rife.cpp 的第一个版本：用 [RIFE](https://github.com/hzwer/Practical-RIFE) 实时补帧，支持 Vulkan 1.3 和 16 位浮点的显卡都能用。

## 说明

每个包都带模型。更多、更新的模型在 RIFE Kit 的“设置”页，或者用 `rife model.list which=all` 和 `rife model.download`。Linux 需要 glibc 2.28（Debian 10、Ubuntu 20.04）或更新。命令行程序 `rife` 在 RIFE Kit 里，参数和 rife-ncnn-vulkan 相同。所有文件的校验值在 `sha256sum.txt`。

RIFE Kit 带一小段演示，选自 Tears of Steel，(CC) Blender Foundation | mango.blender.org，CC BY 3.0：左边补帧，右边原片。放别的影片时按 C 键也能这样对比，再按还可以把右半边换成光流法（DIS）和电视芯片那类运动补偿（MEMC，按公开论文实现），都是边放边算。

**测试过：** Linux 上的 NVIDIA，Windows 上的 Radeon 780M。**还没测过：** Windows 上的 NVIDIA 和 Intel，Linux 上的 Intel。画面不对或驱动停止响应请[告诉我们](https://github.com/playeriv65/rife.cpp/issues/new/choose)，`rife device.benchmark` 会检查这两点。

**已知限制**
- Windows 的文件还没有签名，第一次打开时 SmartScreen 可能会提醒。
- 换了显卡或更新了驱动之后要重新编译着色器。这几秒里（手机最多半分钟）影片按原来的帧播放，编译好就开始补帧。
- 0.x 阶段，0.1 到 0.2 之间接口和文件可能变化，0.1 之内不变。

[Code signing policy](https://github.com/playeriv65/rife.cpp/blob/main/docs/code_signing.md)
