| | Windows | Linux |
|---|---|---|
| **Use it on videos**: RIFE Kit, the tools in one window: frame interpolation, slow motion, comparison, a player, the speed of your GPU | [installer](https://github.com/playeriv65/rife.cpp/releases/download/kit-v0.1.0/RIFE-Kit-0.1.0-windows-x64-setup.exe), [folder without installation](https://github.com/playeriv65/rife.cpp/releases/download/kit-v0.1.0/RIFE-Kit-0.1.0-windows-x64-portable.zip) | [folder](https://github.com/playeriv65/rife.cpp/releases/download/kit-v0.1.0/RIFE-Kit-0.1.0-linux-x64.tar.gz), needs mpv 0.40 and ffmpeg |

## What changed

The first release of RIFE Kit: video frame interpolation with [RIFE](https://github.com/hzwer/Practical-RIFE) while a film plays or into a new file, on GPUs with a current driver.

## Good to know

The model comes along. More and newer ones: the page "Settings" of RIFE Kit, or `rife model.list which=all` and `rife model.download`. The program `rife` for the command line is in the folder `tools`.
`sha256sum.txt` has the checksums of all files. The engine alone, for programs: [rife.cpp](https://github.com/playeriv65/rife.cpp).

"Play the demo" shows it in two halves: new frames on the left, and on the right the film as it is, optical flow (DIS), or motion compensation as in TV chips (MEMC, from published papers); a button below the picture changes or ends that. A computer that is fast enough plays it while it is computed, and the next time it is there. It plays in a loop, at any speed or frame by frame.

RIFE Kit brings a short demo, an excerpt of Tears of Steel, (CC) Blender Foundation | mango.blender.org, CC BY 3.0.

**Tested** on NVIDIA under Linux and on a Radeon 780M under Windows.
[Tell us](https://github.com/playeriv65/rife.cpp/issues/new/choose) if a picture is wrong or a driver stops; `rife device.benchmark` checks both.

**Known limits**
- The files for Windows are not signed yet, so SmartScreen may warn at the first start.
- On a new GPU or after an update of its driver the kernels have to be compiled. A film plays with its own frames for these seconds, on phones up to half a minute, and then gets new ones.

---

| | Windows | Linux |
|---|---|---|
| **处理视频**：RIFE Kit，一个窗口里的工具箱：补帧、慢动作、对比、播放器、显卡测速 | [安装包](https://github.com/playeriv65/rife.cpp/releases/download/kit-v0.1.0/RIFE-Kit-0.1.0-windows-x64-setup.exe)，[免安装的文件夹](https://github.com/playeriv65/rife.cpp/releases/download/kit-v0.1.0/RIFE-Kit-0.1.0-windows-x64-portable.zip) | [文件夹](https://github.com/playeriv65/rife.cpp/releases/download/kit-v0.1.0/RIFE-Kit-0.1.0-linux-x64.tar.gz)，需要系统里有 mpv 0.40 和 ffmpeg |

## 变化

RIFE Kit 的第一个版本：用 [RIFE](https://github.com/hzwer/Practical-RIFE) 边播放边补帧，也能处理成新文件，显卡驱动更新到较新的版本即可。

## 说明

自带模型。更多、更新的模型在 RIFE Kit 的“设置”页，或者用 `rife model.list which=all` 和 `rife model.download`。命令行程序 `rife` 在 `tools` 文件夹里。所有文件的校验值在 `sha256sum.txt`。只要引擎，给程序用：[rife.cpp](https://github.com/playeriv65/rife.cpp)。

点“看演示”，画面分成两半：左边补帧，右边是原片、光流法（DIS）或电视芯片那类运动补偿（MEMC，按公开论文实现），画面下方的按钮可以换，也可以关掉。设备够快就边算边播，以后直接播放。片段循环播放，可以放慢，也可以逐帧看。

RIFE Kit 带一小段演示，选自 Tears of Steel，(CC) Blender Foundation | mango.blender.org，CC BY 3.0。

**测试过：** Linux 上的 NVIDIA，Windows 上的 Radeon 780M。画面不对或驱动停止响应请[告诉我们](https://github.com/playeriv65/rife.cpp/issues/new/choose)，`rife device.benchmark` 会检查这两点。

**已知限制**
- Windows 的文件还没有签名，第一次打开时 SmartScreen 可能会提醒。
- 换了显卡或更新了驱动之后要重新编译着色器。这几秒里（手机最多半分钟）影片按原来的帧播放，编译好就开始补帧。

[Code signing policy](https://github.com/playeriv65/rife.cpp/blob/main/docs/code_signing.md)
