# rife.cpp

[中文](README.zh.md)

Video frame interpolation in real time on the GPU you already have: a laptop's integrated one, a phone's, or a desktop card. Films with 24 or 30 frames per second play with 60 or 120.

rife.cpp runs the neural network [RIFE](https://github.com/hzwer/Practical-RIFE) with its own Vulkan kernels. It is a C++ library without dependencies, a plugin for mpv and a command line program;
with a window around them they are RIFE Kit, a set of tools.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/speed-dark.svg">
  <img alt="Milliseconds for one new frame at 1080p on a Radeon 780M: ncnn 105.5, ONNX Runtime with DirectML 77.4, rife.cpp 18.2 to 2.5" src="docs/images/speed-light.svg">
</picture>

All bars are RIFE 4.25 lite on the same laptop. The models for ncnn and ONNX Runtime are our own conversions; `best` runs the whole network at full resolution, as they do. The model that comes along now is lighter; its times are below.

**In development.** There is no release yet; interfaces and model files still change.

## RIFE Kit

Tools around rife.cpp in one window:

- **Tools**: frame interpolation and slow motion make new files from yours; compare shows a video and its result together.
- **Player**: plays a film with new frames, as a demonstration of what your GPU can do in real time.
- **This device**: what your GPU has, which of it the engine uses, how fast every level is at 1080p and 4K, and the one to take.
- **Settings**: language and models.

<img alt="The player with a film, its frame rate raised from 24 to 60" src="docs/images/player.jpg" width="800">

*Film: Tears of Steel, (CC) Blender Foundation | mango.blender.org, CC BY 3.0.*

In the player a video plays with 60 frames per second; nothing to set up. The first start measures the GPU and recommends a level. The picture is that of [mpv](https://mpv.io), so it plays what mpv plays, and knows mpv's keys. Subtitles, sound, speed and picture have a button each that opens their settings over the film, and the right mouse button has the rest; a video goes on where you left it.

The key C splits the picture: new frames on the left, and on the right the film as it is, optical flow (DIS), or motion compensation as in TV chips (MEMC, from published papers).
All of it is made while the film plays. A short demo to try it on comes along.

For Windows as a folder without installation or as an installer, for Linux with the mpv of the system:
[docs/windows.md](docs/windows.md), [code signing policy](docs/code_signing.md).

## Fast

Kernels written by hand for the GPU's matrix units, in 16-bit floating point, with as few trips to memory as possible: on integrated GPUs memory is the limit, not arithmetic. Frames that lie between the same
two source frames share one run of the network, and full-resolution work is done only where the picture needs it. [docs/vulkan.md](docs/vulkan.md)

## A budget that fits

One model file of 11 MB has five levels. The plugin measures how long frames take and changes the level while the film plays, so a slow GPU gets a simpler picture and not a late one.

| level | Radeon 780M | Quadro RTX 6000 (2018) |
|---|---:|---:|
| `fast` | 2.4 ms | 0.6 ms |
| `balanced` | 3.0 ms | 0.7 ms |
| `high` | 4.6 ms | 0.9 ms |
| `best` | 7.4 ms | 1.4 ms |
| `best` for files | 14.4 ms | 2.5 ms |

One new frame at 1080p; from 24 to 60 fps there are 20.8 ms for each. Scores of the pictures:
[docs/levels.md](docs/levels.md).

## On a phone

On a Snapdragon 8 Elite Gen 5 the GPU samples pictures and the NPU computes the network. A film plays from 24 to 60 fps at this power for the whole phone, screen (96 nits) included:

| | without new frames | with |
|---|---:|---:|
| 1080p, `best` | 0.6 W | 2.1 W |
| 4K, `best` | 0.6 W | 2.3 W |

Frames go from the video decoder to the screen without a copy through the CPU. Other phones run on the GPU alone. [docs/android.md](docs/android.md)

## Across platforms

| | state |
|---|---|
| Linux, NVIDIA | tested |
| Windows, AMD | tested on a Radeon 780M |
| Android, Snapdragon | tested on one phone, as a library |
| Windows, NVIDIA; Intel; other phones | should work, not tested yet |
| browser (WebGPU) | runs in Chrome, also makes files; not released: [web](web/README.md) |
| macOS | planned |
| RIFE Kit for Windows, Linux | in development; tested on virtual machines, on few real computers so far |

One engine for all of them: no CUDA, no TensorRT, no Python, nothing to build for each video size. Needed is Vulkan 1.3 with 16-bit floating point. Drivers with `VK_KHR_cooperative_matrix` (NVIDIA from RTX 20 on, AMD
from Radeon RX 7000 and 780M on) are the fastest; the others use plain arithmetic, up to 1.3 times slower. If you try it on something else,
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

**Files.** The program `rife` takes the arguments of [rife-ncnn-vulkan](https://github.com/nihui/rife-ncnn-vulkan) and can stand in its place; videos work too, with ffmpeg. For a timeline in an editing program: `rife video.interpolate input=clip.mov fps=23.976 format=editing` gives any clip the rate of the others, as ProRes 422 HQ. All of it: [docs/cli.md](docs/cli.md).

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

`rife model.download model=4.25.lite-exits` downloads the default model.

## Models and pictures

| name | |
|---|---|
| `4.25.lite-exits` | comes along; Practical-RIFE 4.25.lite, fine-tuned by us for 10 epochs so that it is faster and can stop early. Experimental |
| `nightly` | our own network, trained from scratch and still in training |

More and newer models: the page "Settings" of RIFE Kit, or

```
rife model.list which=all
rife model.download model=nightly
```

The list is [models/models.json](models/models.json). A downloaded model stays when the program is updated.

<img alt="A new frame between two frames of a film, made in three ways, and the real one" src="docs/images/comparison.jpg" width="560">

*Film: Chimera, Netflix Open Content, CC BY 4.0.*

The pictures are those of RIFE with small differences: frames are sampled with a sharper filter (cubic B-spline), and the motion is corrected once more on the full frames. `tools/convert.py` makes a model file from a
`flownet.pkl` of RIFE 4.25 or 4.25.lite.

## License

Apache-2.0. The demo of RIFE Kit is an excerpt of Tears of Steel, (CC) Blender Foundation | mango.blender.org, CC BY 3.0. The weights `4.25.lite-exits` are MIT, from weights with copyright by hzwer. Parts and ideas of others: [NOTICE](NOTICE).
