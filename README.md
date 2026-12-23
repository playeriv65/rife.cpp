# rife.cpp

[中文](README.zh.md)

Video frame interpolation in real time: films with 24 or 30 frames per second play with 60, on any GPU with Vulkan, the one inside a laptop's processor included. The new frames come from the neural network
[RIFE](https://github.com/hzwer/Practical-RIFE). rife.cpp is a C++ library without dependencies, a plugin for mpv and other players with VapourSynth, and a command line program.

![A new frame between two frames of a film, made in three ways, and the real one](docs/images/comparison.jpg)

*The frame between two frames of a film at 30 fps. "rife.cpp" is the level `high`. Film: Chimera, Netflix Open Content, CC BY 4.0.*

**In development.** There is no release yet; interfaces and model files still change.

## Speed

Milliseconds for one new frame at 1920 x 1080. At 60 fps there are 16.7 ms for each frame.

| level | Radeon 780M (laptop, integrated) | Quadro RTX 6000 (2018) |
|---|---:|---:|
| `fastest` | 2.7 | 0.7 |
| `fast` | 3.2 | 0.7 |
| `balanced` | 4.7 | 1.0 |
| `high` | 9.1 | 1.8 |
| `best` | 17.8 | 3.4 |

From 24 to 60 fps two new frames share one run of the network: on the 780M both together take 3.5 ms (`fastest`) to 10.5 ms (`high`), of 41.7 between two frames of the film. A phone with a Snapdragon 8 Elite
Gen 5 plays a 1080p film that way at `high` with 2.1 W for the whole phone, screen included ([docs/android.md](docs/android.md)).

The levels, with scores of their pictures: [docs/levels.md](docs/levels.md).

## What it does

- **One model file of 11 MB for every video size.** No engine to build for each resolution, no Python, no CUDA, no TensorRT.
- **Stays in time with the sound.** Every new frame belongs to a time and the lengths of the source frames are followed one by one, so videos with a variable frame rate do not drift.
- **Any factor, any target rate.**
- **Takes the player's picture as it is**: YUV 4:2:0, 4:2:2, 4:4:4 or RGB, 8 to 16 bit.
- **Cuts are not interpolated**, repeated frames cost nothing, seeking does not load the network again.
- **Keeps up.** When the GPU is too slow for a level, the plugin takes a faster one and the picture does not wait.

## Where it runs

Needed: Vulkan 1.3 with 16-bit floating point. It is fastest where the driver has matrix units (`VK_KHR_cooperative_matrix`): NVIDIA from RTX 20 on, AMD from Radeon RX 7000 and 780M on. Other GPUs use plain
arithmetic, 1.4 to 2 times slower. `rife device.list` says which way yours takes.

| | |
|---|---|
| Linux, NVIDIA | tested |
| Windows, AMD | tested on a Radeon 780M |
| Android, Snapdragon | tested on one phone, as a library |
| Windows, NVIDIA; Intel; other phones | should work, not tested yet |
| macOS | planned |

If you try it on something else, [tell us how it went](https://github.com/playeriv65/rife.cpp/issues/new/choose).

## Use

**mpv.** Needs an mpv with [VapourSynth](https://www.vapoursynth.com). Put `rifecpp.dll` or `rifecpp.so` and the folder `models` into VapourSynth's plugin folder and write a script:

```python
from vapoursynth import core

core.rifecpp.RIFE(video_in, factor_num=2).set_output()
```

```
mpv --vf=vapoursynth=script.vpy video.mkv
```

For [mpv-lazy](https://github.com/hooke007/mpv_PlayKit) there is a script that chooses the rate by the display: [players/mpv-lazy](players/mpv-lazy). All arguments: [vapoursynth/README.md](vapoursynth/README.md).

**Files.** Needs ffmpeg.

```
rife video.interpolate input=clip.mp4 fps=60
```

Every action and its parameters: [docs/cli.md](docs/cli.md).

**In a program.** [include/rife.h](include/rife.h) is the whole C interface: open a model for one kind of video, ask for the frame at any time between any two frames.

## Build

CMake 3.20 and a C++17 compiler. The compiler for the kernels and the Vulkan headers are downloaded and checked by their hashes.

```
cmake -S . -B build -DRIFE_VAPOURSYNTH=ON -DRIFE_VAPOURSYNTH_INCLUDE=<folder of VapourSynth4.h>
cmake --build build --config Release --parallel 8
```

The model files are in the release [models-20261222](https://github.com/playeriv65/rife.cpp/releases/tag/models-20261222); they belong into `models/`. How the kernels work: [docs/vulkan.md](docs/vulkan.md).

## Models

| name | |
|---|---|
| `4.25.lite-exits` | the default, fine-tuned from the weights of Practical-RIFE 4.25.lite so that the network can also stop early |
| `nightly` | our own network, trained from scratch and still in training. It changes without notice; large motion is its weak point |

Pictures are not identical to those of Practical-RIFE: the network sees the brightness only and moves the colours along, frames are sampled with a cubic B-spline, which is sharper than the original's bilinear
filter, and the motion is corrected on the full frames. `tools/convert.py` makes a model file from a `flownet.pkl` of RIFE 4.25 or 4.25.lite.

## License

Apache-2.0. The weights `4.25.lite-exits` are MIT, from weights with copyright by hzwer. Parts and ideas of others: [NOTICE](NOTICE).
