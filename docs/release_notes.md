rife.cpp computes new frames between the frames of a video with [RIFE](https://github.com/hzwer/Practical-RIFE), on GPUs with Vulkan 1.3 and 16-bit floating point. 中文见下方。

**New in 0.2**: an engine for CUDA beside the one for Vulkan, for NVIDIA GPUs from the RTX 20 series on: `backend=cuda` computes the same pictures in 3 to 13% less time, and tensors of PyTorch stay on the GPU ([docs/cuda.md](https://github.com/playeriv65/rife.cpp/blob/v0.2.0/docs/cuda.md)). Vulkan stays the default.

| | Windows x64 | Linux x64 |
|---|---|---|
| **Command line program `rife`**: videos, folders of pictures; takes the arguments of rife-ncnn-vulkan, with [few differences](https://github.com/playeriv65/rife.cpp/blob/v0.2.0/docs/cli.md#short-form) | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-program-windows-x64.zip) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-program-linux-x64.tar.gz) |
| C and C++ library | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-library-windows-x64.zip) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-library-linux-x64.tar.gz) |
| Python 3.10 and later | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife_cpp-0.2.0-py3-none-win_amd64.whl) | [wheel](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife_cpp-0.2.0-py3-none-manylinux_2_28_x86_64.whl) |
| Filter for mpv with VapourSynth | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-mpv-windows-x64.zip) | [tar.gz](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-mpv-linux-x64.tar.gz) |
| Node for ComfyUI, needs the wheel | [zip](https://github.com/playeriv65/rife.cpp/releases/download/v0.2.0/rife.cpp-0.2.0-comfyui.zip) | the same |

Unpack, then in a terminal in that folder (Windows: `.\rife`):

```
./rife -i frames/ -o out/                a folder of png, jpg or webp files, twice as many
./rife -i clip.mp4 -o out.mp4 -r 60      a video, needs ffmpeg
```

**ffmpeg** is not in the packages. Pictures work without it. Windows: `winget install Gyan.FFmpeg`, then a new terminal; Debian and Ubuntu: `sudo apt install ffmpeg`. Or put `ffmpeg` and `ffprobe` beside `rife`.

**The model** comes along: RIFE 4.25.lite, fine-tuned by us for 10 epochs. It is an experimental prototype. A model trained from scratch comes later; `rife model.list which=all` shows what there is.

**Linux** needs glibc 2.28 (Debian 10, Ubuntu 20.04) or later and the Vulkan loader (`libvulkan1`, on Fedora `vulkan-loader`).

**Tested on**

| device | pictures compared with PyTorch | version |
|---|---|---|
| NVIDIA under Linux: Quadro RTX 6000, Tesla V100, A40, L40S, RTX PRO 6000 (Blackwell) | right | this one |
| Mesa's Vulkan for the processor, Linux | right | this one |
| the same under Windows: program and Python package | a simple test picture only: right | this one |
| NVIDIA H100 under Linux | right | a build of 2026-12-24 |
| Radeon 780M under Windows | right | a build of 2026-12-23. Half of the kernels have changed since |
| Snapdragon 8 Elite Gen 5, the library | right | a build of 2026-12-23, not in the release |
| **not tested**: Intel; NVIDIA GeForce cards; NVIDIA under Windows; AMD under Linux | | |

**Known limits**

- The files for Windows are not signed, so SmartScreen may warn at the first start.
- On a new GPU, or after an update of its driver, the first start compiles the kernels, which takes seconds.
- 0.x: functions and files may change between 0.2 and 0.3, not within 0.2.

Wrong pictures or a crash: [tell us](https://github.com/playeriv65/rife.cpp/issues/new/choose). `rife device.benchmark` checks whether a GPU computes right and how fast it is. `sha256sum.txt` has the checksums. License: Apache-2.0, the weights MIT, parts of others in `NOTICE`.

---

## 中文

rife.cpp 用 [RIFE](https://github.com/hzwer/Practical-RIFE) 给视频补帧，需要支持 Vulkan 1.3 和 16 位浮点的显卡。下载见上面的表：命令行程序 `rife`（参数和 rife-ncnn-vulkan 相同，[少数不同之处](https://github.com/playeriv65/rife.cpp/blob/v0.2.0/docs/cli.md#short-form)）、C/C++ 库、Python 包、mpv（VapourSynth）滤镜、ComfyUI 节点（还需要 Python 包）。

解压后在该文件夹里打开终端（Windows 上写 `.\rife`）：

```
./rife -i frames/ -o out/                一个文件夹的 png、jpg 或 webp，张数翻倍
./rife -i clip.mp4 -o out.mp4 -r 60      一段视频，需要 ffmpeg
```

**0.2 新增** CUDA 引擎，用于 NVIDIA RTX 20 系及以后的显卡：`backend=cuda`，画面相同，用时少 3%～13%，PyTorch 张量可以一直留在显存里（[docs/cuda.md](https://github.com/playeriv65/rife.cpp/blob/v0.2.0/docs/cuda.md)）。默认仍是 Vulkan。

**ffmpeg** 不在包里，处理图片用不到它。Windows 用 `winget install Gyan.FFmpeg` 安装，装完重开终端；Debian、Ubuntu 用 `sudo apt install ffmpeg`；也可以直接把 `ffmpeg` 和 `ffprobe` 放在 `rife` 旁边。

**模型**已包含在内：RIFE 4.25.lite，由我们微调 10 轮，是实验性的原型。从头训练的模型以后发布，`rife model.list which=all` 可以看到现有的模型。

**Linux** 需要 glibc 2.28（Debian 10、Ubuntu 20.04）或更新的版本，以及 Vulkan 加载器（`libvulkan1`，Fedora 上叫 `vulkan-loader`）。

**在哪些设备上测过**

| 设备 | 和 PyTorch 结果对比 | 测试的版本 |
|---|---|---|
| Linux 上的 NVIDIA：Quadro RTX 6000、Tesla V100、A40、L40S、RTX PRO 6000（Blackwell） | 正确 | 本版本 |
| Linux 上 Mesa 的 CPU 版 Vulkan | 正确 | 本版本 |
| Windows 上 Mesa 的 CPU 版 Vulkan：命令行程序和 Python 包 | 只试了一张简单的测试图，正确 | 本版本 |
| Linux 上的 NVIDIA H100 | 正确 | 2026-12-24 的版本 |
| Windows 上的 Radeon 780M | 正确 | 2026-12-23 的版本，之后有一半的内核改过 |
| 骁龙 8 Elite Gen 5，只测了库 | 正确 | 2026-12-23 的版本，不在这次发布里 |
| **没有测过**：Intel；NVIDIA GeForce 显卡；Windows 上的 NVIDIA；Linux 上的 AMD | | |

**已知限制**

- Windows 的文件没有签名，第一次运行时 SmartScreen 可能会警告。
- 换了显卡或更新驱动之后，第一次启动要编译内核，需要几秒。
- 0.x 阶段，0.2 到 0.3 之间接口和文件可能变化，0.2 之内不变。

画面不对或者崩溃，请[告诉我们](https://github.com/playeriv65/rife.cpp/issues/new/choose)。`rife device.benchmark` 会检查显卡算得对不对、有多快。校验值在 `sha256sum.txt`。许可证 Apache-2.0，权重 MIT，用到的其他项目见 `NOTICE`。
