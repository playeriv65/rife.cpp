# rife.cpp

[中文](README.zh.md)

Video frame interpolation in real time on the GPU you already have: a laptop's integrated one, a phone's, or a desktop card. Films with 24 or 30 frames per second play with 60 or 120.

rife.cpp runs the neural network [RIFE](https://github.com/hzwer/Practical-RIFE) with its own Vulkan kernels. It is a C++ library without dependencies, a plugin for mpv and a command line program;
with a player around them it is RIFE Kit.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/speed-dark.svg">
  <img alt="Milliseconds for one new frame at 1080p on a Radeon 780M: ncnn 105.5, ONNX Runtime with DirectML 77.4, rife.cpp 18.2 to 2.5" src="docs/images/speed-light.svg">
</picture>

All bars are RIFE 4.25 lite on the same laptop. The models for ncnn and ONNX Runtime are our own conversions; `best` runs the whole network at full resolution, as they do.

**In development.** There is no release yet; interfaces and model files still change.

## RIFE Kit, the player

<img alt="The player with a film, its frame rate raised from 24 to 60" src="docs/images/player.jpg" width="800">

*Film: Meridian, Netflix Open Content, CC BY 4.0.*

Open a video and it plays with 60 frames per second; nothing to set up. The first start measures the GPU and recommends a level. The picture is that of [mpv](https://mpv.io), so it plays what mpv plays. Further pages
raise the frame rate of files, make slow motion, compress, cut and compare.

The key C splits the picture: new frames on the left, the film as it is on the right. A short demo to try it on comes along; there the right half can also be optical flow (DIS) or
motion compensation as in TV chips (MEMC, built from published papers), both computed before.

For Windows as a folder without installation or as an installer, for Linux with the mpv of the system:
[docs/windows.md](docs/windows.md), [code signing policy](docs/code_signing.md).

## Fast

Kernels written by hand for the GPU's matrix units, in 16-bit floating point, with as few trips to memory as possible: on integrated GPUs memory is the limit, not arithmetic. Frames that lie between the same
two source frames share one run of the network, and full-resolution work is done only where the picture needs it. [docs/vulkan.md](docs/vulkan.md)

## A budget that fits

One model file of 11 MB has five levels. The plugin measures how long frames take and changes the level while the film plays, so a slow GPU gets a simpler picture and not a late one.

| level | Radeon 780M | Quadro RTX 6000 (2018) |
|---|---:|---:|
| `fastest` | 2.5 ms | 0.6 ms |
| `fast` | 3.2 ms | 0.7 ms |
| `balanced` | 4.9 ms | 0.9 ms |
| `high` | 9.2 ms | 1.8 ms |
| `best` | 18.2 ms | 3.4 ms |

One new frame at 1080p. From 24 to 60 fps, where two new frames lie between two source frames, the 780M needs 3.4 ms (`fastest`) to 10.6 ms (`high`) for both, of 41.7. Scores of the pictures:
[docs/levels.md](docs/levels.md).

## On a phone

On a Snapdragon 8 Elite Gen 5 the GPU samples pictures and the NPU computes the network. A film plays from 24 to 60 fps at this power for the whole phone, screen (96 nits) included:

| | without new frames | with |
|---|---:|---:|
| 1080p, `high` | 0.6 W | 2.1 W |
| 4K, `high` | 0.6 W | 2.3 W |

Frames go from the video decoder to the screen without a copy through the CPU. Other phones run on the GPU alone. [docs/android.md](docs/android.md)

## Across platforms

| | state |
|---|---|
| Linux, NVIDIA | tested |
| Windows, AMD | tested on a Radeon 780M |
| Android, Snapdragon | tested on one phone, as a library |
| Windows, NVIDIA; Intel; other phones | should work, not tested yet |
| macOS, browser | planned |
| RIFE Kit for Windows, Linux | in development; tested on virtual machines, on few real computers so far |

One engine for all of them: no CUDA, no TensorRT, no Python, nothing to build for each video size. Needed is Vulkan 1.3 with 16-bit floating point. Drivers with `VK_KHR_cooperative_matrix` (NVIDIA from RTX 20 on, AMD
from Radeon RX 7000 and 780M on) are the fastest; the others use plain arithmetic, 1.4 to 2 times slower. If you try it on something else,
[tell us how it went](https://github.com/playeriv65/rife.cpp/issues/new/choose).

## Made for playback

- Every new frame belongs to a time, and the lengths of the source frames are followed one by one: videos with a variable frame rate stay in time with their sound.
- Any factor and any target rate; YUV 4:2:0, 4:2:2, 4:4:4 or RGB with 8 to 16 bit, as the player has it.
- Cuts are not interpolated, repeated frames cost nothing, seeking does not load the network again.

## Use

**mpv.** Needs an mpv with [VapourSynth](https://www.vapoursynth.com). Put `rifecpp.dll` or `rifecpp.so` and the folder `models` into VapourSynth's plugin folder and write a script:

```python
from vapoursynth import core

core.rifecpp.RIFE(video_in, factor_num=2).set_output()
```

```
mpv --vf=vapoursynth=script.vpy video.mkv
```

An mpv with rife.cpp built in, without VapourSynth, is in [players/mpv](players/mpv) (LGPL 2.1 or later, as mpv): RIFE Kit for Windows brings it along. For [mpv-lazy](https://github.com/hooke007/mpv_PlayKit) there is a script that chooses the rate by the display: [players/mpv-lazy](players/mpv-lazy). All arguments: [vapoursynth/README.md](vapoursynth/README.md).

**Files.** The program `rife` takes the arguments of [rife-ncnn-vulkan](https://github.com/nihui/rife-ncnn-vulkan) and can stand in its place; videos work too, with ffmpeg. All of it: [docs/cli.md](docs/cli.md).

```
rife -i clip.mp4 -o out.mp4 -r 60      a video
rife -i frames/ -o out/                a folder of png, jpg or webp files
```

**In a program.** Three ways, each with a package of its own per release:

- C: [include/rife.h](include/rife.h) is the whole interface; CMake finds the library as `rife::rife`, pkg-config as `rife`. [An example](example)
- Python: `rife.Interpolator()(first, second)` takes and returns numpy arrays, without PyTorch or CUDA. [python](python)
- ComfyUI: a node that gives a video more frames. [comfyui](comfyui)

## Build

CMake 3.21 and a C++17 compiler. The compiler for the kernels and the Vulkan headers are downloaded and checked by their hashes.

```
cmake -S . -B build -DRIFE_VAPOURSYNTH=ON -DRIFE_VAPOURSYNTH_INCLUDE=<folder of VapourSynth4.h>
cmake --build build --config Release --parallel 8
```

The model files are in the release [models-20261222](https://github.com/playeriv65/rife.cpp/releases/tag/models-20261222); they belong into `models/`.

## Models and pictures

| name | |
|---|---|
| `4.25.lite-exits` | the default, fine-tuned from the weights of Practical-RIFE 4.25.lite so that the network can also stop early |
| `nightly` | our own network, trained from scratch and still in training; it changes without notice |

<img alt="A new frame between two frames of a film, made in three ways, and the real one" src="docs/images/comparison.jpg" width="560">

*Film: Chimera, Netflix Open Content, CC BY 4.0.*

The pictures are those of RIFE with small differences: frames are sampled with a sharper filter (cubic B-spline), and the motion is corrected once more on the full frames. `tools/convert.py` makes a model file from a
`flownet.pkl` of RIFE 4.25 or 4.25.lite.

## License

Apache-2.0. The demo of RIFE Kit is an excerpt of Tears of Steel, (CC) Blender Foundation | mango.blender.org, CC BY 3.0. The weights `4.25.lite-exits` are MIT, from weights with copyright by hzwer. Parts and ideas of others: [NOTICE](NOTICE).
