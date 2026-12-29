The first public release of rife.cpp. It computes new frames between the frames of a video with [RIFE](https://github.com/hzwer/Practical-RIFE), on GPUs with a current driver, or on the processor. 中文见下方。

| | Windows x64 | Linux x64 | Linux ARM64 |
|---|---|---|---|
| **Command line program `rife`**: videos, folders of pictures; takes the arguments of rife-ncnn-vulkan, with [few differences](https://github.com/playeriv65/rife.cpp/blob/v0.2.0/docs/cli.md#short-form) | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-program-windows-x64.zip) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-program-linux-x64.tar.gz) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-program-linux-arm64.tar.gz) |
| C and C++ library | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-library-windows-x64.zip) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-library-linux-x64.tar.gz) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-library-linux-arm64.tar.gz) |
| Python 3.10 and later | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife_cpp-0.2.0-py3-none-win_amd64.whl) | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife_cpp-0.2.0-py3-none-manylinux_2_28_x86_64.whl) | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife_cpp-0.2.0-py3-none-manylinux_2_28_aarch64.whl) |
| Filter for mpv with VapourSynth | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-mpv-windows-x64.zip) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-mpv-linux-x64.tar.gz) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-mpv-linux-arm64.tar.gz) |
| Node for ComfyUI, needs the wheel | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-comfyui.zip) | the same | the same |

Unpack, then in a terminal in that folder (Windows: `.\rife`):

```
./rife -i frames/ -o out/                a folder of png, jpg or webp files, twice as many
./rife -i clip.mp4 -o out.mp4 -r 60      a video, needs ffmpeg
```

**ffmpeg** is not in the packages. Pictures work without it. Windows: `winget install Gyan.FFmpeg`, then a new terminal; Debian and Ubuntu: `sudo apt install ffmpeg`. Or put `ffmpeg` and `ffprobe` beside `rife`.

**New since 2026-12-26**

- **Without a usable GPU the processor computes**, if it has AVX2 or is one of ARM under Linux. `device=cpu` asks for it. A film from 24 to 60 frames per second at 1080p has 41.7 ms per frame of the film; on four cores of a Xeon Gold 5218 the level `360/3` took 39.1 ms on average, P95 43.0 (2026-12-27, [docs/cpu.md](https://github.com/playeriv65/rife.cpp/blob/v0.2.0/docs/cpu.md)).
- **Packages for Linux on ARM64**.
- **HDR**: new files from HDR10 and HLG videos keep the mastering display and MaxCLL, with ffmpeg 9.0 or later ([docs/cli.md](https://github.com/playeriv65/rife.cpp/blob/v0.2.0/docs/cli.md)).
- **The speed test** warms the GPU up until the times stay the same, and only then counts.

**CUDA**, on NVIDIA GPUs from the RTX 20 series on, in the packages for x64: `backend=cuda` computes the same pictures as Vulkan but for rounding, in 3 to 13% less time on a Quadro RTX 6000, an A40 and an L40S (2026-12-25), and tensors of PyTorch stay on the GPU ([docs/cuda.md](https://github.com/playeriv65/rife.cpp/blob/v0.2.0/docs/cuda.md)). Vulkan is the default.

**The model** comes along: RIFE 4.25.lite, fine-tuned by us for 10 epochs. It is an experimental prototype. A model trained from scratch comes later; `rife model.list which=all` shows what there is.

**Linux** needs glibc 2.28 (Debian 10, Ubuntu 20.04) or later and the Vulkan loader (`libvulkan1`, on Fedora `vulkan-loader`).

**Tested on**

| device | pictures compared with PyTorch | date |
|---|---|---|
| Quadro RTX 6000, Linux | right | 2026-12-29 |
| RTX PRO 6000 (Blackwell), L40S, Tesla V100, Linux | right | 2026-12-28 |
| A40, Linux | right | 2026-12-25 |
| H100, Linux | right | 2026-12-24 |
| Radeon 780M, Windows | right | 2026-12-26 |
| Snapdragon 8 Elite Gen 5, Android, the library | right | 2026-12-28 |
| without a GPU: processors with AVX2, and of ARM (a virtual computer of GitHub), Linux | right | 2026-12-29 |
| Mesa's Vulkan for the processor, Linux, x64 and ARM64 | right | 2026-12-29 |
| the same under Windows: program and Python package | a simple test picture only: right | 2026-12-29 |

**Known limits**

- The files for Windows are not signed, so SmartScreen may warn at the first start.
- On a new GPU, or after an update of its driver, the first start compiles the kernels, which takes seconds.
- 0.x: functions and files may change between 0.2 and 0.3, not within 0.2.

Wrong pictures or a crash: [tell us](https://github.com/playeriv65/rife.cpp/issues/new/choose). `rife device.benchmark` checks whether a GPU computes right and how fast it is. `sha256sum.txt` has the checksums. License: Apache-2.0, the weights MIT, parts of others in `NOTICE`.

---

## 中文

rife.cpp 的第一个公开版本：用 [RIFE](https://github.com/hzwer/Practical-RIFE) 给视频补帧，显卡驱动更新到较新的版本即可，没有显卡也能用处理器算。下载见上面的表：命令行程序 `rife`（参数和 rife-ncnn-vulkan 相同，[少数不同之处](https://github.com/playeriv65/rife.cpp/blob/v0.2.0/docs/cli.md#short-form)）、C/C++ 库、Python 包、mpv（VapourSynth）滤镜、ComfyUI 节点（还需要 Python 包）。

解压后在该文件夹里打开终端（Windows 上写 `.\rife`）：

```
./rife -i frames/ -o out/                一个文件夹的 png、jpg 或 webp，张数翻倍
./rife -i clip.mp4 -o out.mp4 -r 60      一段视频，需要 ffmpeg
```

**2026-12-26 以来新增**

- **没有可用的显卡时由处理器计算**，需要支持 AVX2，或是 Linux 下的 ARM 处理器；也可以用 `device=cpu` 指定。1080p 从 24 帧补到 60 帧，原片每帧有 41.7 ms 可用；`360/3` 级在 Xeon Gold 5218 的四个核心上平均用 39.1 ms，P95 为 43.0 ms（2026-12-27，[docs/cpu.md](https://github.com/playeriv65/rife.cpp/blob/v0.2.0/docs/cpu.md)）。
- **Linux ARM64 的安装包**。
- **HDR**：HDR10 和 HLG 视频补帧后保留母版显示器信息和 MaxCLL，需要 ffmpeg 9.0 或更新的版本（[docs/cli.md](https://github.com/playeriv65/rife.cpp/blob/v0.2.0/docs/cli.md)）。
- **测速**会先让显卡热身，等用时稳定后才开始计时。

**CUDA**：NVIDIA RTX 20 系及以后的显卡可以用 `backend=cuda`，在 x64 的安装包里。画面和 Vulkan 只有舍入误差的差别，在 Quadro RTX 6000、A40 和 L40S 上用时少 3%～13%（2026-12-25），PyTorch 张量可以一直留在显存里（[docs/cuda.md](https://github.com/playeriv65/rife.cpp/blob/v0.2.0/docs/cuda.md)）。默认是 Vulkan。

**ffmpeg** 不在包里，处理图片用不到它。Windows 用 `winget install Gyan.FFmpeg` 安装，装完重开终端；Debian、Ubuntu 用 `sudo apt install ffmpeg`；也可以直接把 `ffmpeg` 和 `ffprobe` 放在 `rife` 旁边。

**模型**已包含在内：RIFE 4.25.lite，由我们微调 10 轮，是实验性的原型。从头训练的模型以后发布，`rife model.list which=all` 可以看到现有的模型。

**Linux** 需要 glibc 2.28（Debian 10、Ubuntu 20.04）或更新的版本，以及 Vulkan 加载器（`libvulkan1`，Fedora 上叫 `vulkan-loader`）。

**在哪些设备上测过**

| 设备 | 和 PyTorch 结果对比 | 日期 |
|---|---|---|
| Quadro RTX 6000，Linux | 正确 | 2026-12-29 |
| RTX PRO 6000（Blackwell）、L40S、Tesla V100，Linux | 正确 | 2026-12-28 |
| A40，Linux | 正确 | 2026-12-25 |
| H100，Linux | 正确 | 2026-12-24 |
| Radeon 780M，Windows | 正确 | 2026-12-26 |
| 骁龙 8 Elite Gen 5，Android，只测了库 | 正确 | 2026-12-28 |
| 不用显卡，由处理器计算：支持 AVX2 的处理器和 ARM 处理器（GitHub 的虚拟机），Linux | 正确 | 2026-12-29 |
| Mesa 的 CPU 版 Vulkan，Linux，x64 和 ARM64 | 正确 | 2026-12-29 |
| Mesa 的 CPU 版 Vulkan，Windows：命令行程序和 Python 包 | 只试了一张简单的测试图，正确 | 2026-12-29 |

**已知限制**

- Windows 的文件没有签名，第一次运行时 SmartScreen 可能会警告。
- 换了显卡或更新驱动之后，第一次启动要编译内核，需要几秒。
- 0.x 阶段，0.2 到 0.3 之间接口和文件可能变化，0.2 之内不变。

画面不对或者崩溃，请[告诉我们](https://github.com/playeriv65/rife.cpp/issues/new/choose)。`rife device.benchmark` 会检查显卡算得对不对、有多快。校验值在 `sha256sum.txt`。许可证 Apache-2.0，权重 MIT，用到的其他项目见 `NOTICE`。
