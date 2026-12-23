# rife.cpp

New frames between the frames of a video, computed by the neural network [RIFE](https://github.com/hzwer/Practical-RIFE) on any GPU with Vulkan. A small C++ library without dependencies, made for playback: a
plugin for VapourSynth, so that mpv plays 24 fps films with 60 frames per second; and a program with a panel for whole files.

**State: in development, no release yet.** Everything works on Linux with NVIDIA; Windows and AMD come next.

Needed: a GPU and driver with Vulkan 1.3 and 16-bit floating point. Fastest where the driver has matrix units (`VK_KHR_cooperative_matrix`): NVIDIA from RTX 20 on, AMD from Radeon RX 7000 and 780M on. Other
GPUs, Intel's among them, use kernels in plain arithmetic, 1.4 to 2 times slower. `rife device.list` says which.

## What is different

- One file for all resolutions: no engine to build for every video size, no Python, no CUDA or TensorRT. A model is 11 MB.
- The player's own picture goes in and comes out: YUV 4:2:0, 4:2:2, 4:4:4 or RGB, 8 to 16 bit. No conversion filters around it.
- Any factor and any target rate. The durations of the source frames are followed exactly, so videos with a variable frame rate stay in time with their sound.
- Cuts are found and not interpolated; repeated frames cost nothing.
- 4K: the network looks at a smaller picture while the output is still sampled from the 4K frames. That is faster and looks the same.
- Seeking does not load the network again.

## Picture and sound

| what makes them drift apart elsewhere | here |
|---|---|
| frames are counted, and the rate of the file is wrong or changes | every new frame belongs to a time; the lengths of the source frames are followed one by one |
| mpv hands lengths over in microseconds, rounded: 58 ms in two hours of film | the exact length is restored, and sums are made of integers |
| a seek starts the script anew | times start from the first frame after the seek; the network stays loaded |
| the GPU is too slow | a faster level, then fewer new frames; the picture never waits for them |
| files: streams that do not start together | their distance is kept, to half a new frame; the sound is copied |

Measured with a stand-in for the network in a real mpv: no change of the difference between picture and time from the first to the last minute, none after 100 seeks and pauses, less than 1 ms between picture and sound.

## Windows

A portable folder or an installer without administrator rights, with everything inside: [docs/windows.md](docs/windows.md). [Code signing policy](docs/code_signing.md), with what the program sends (nothing by itself).

## Models

| name | |
|---|---|
| `4.25.lite-exits` | the default: fine-tuned from the official weights of Practical-RIFE 4.25.lite (MIT) so that the network can also stop early |
| `nightly` | our own network, trained from scratch, in its current state. **It is unfinished, still in training, and changes without notice.** `description` in the file names its date, scores and weak points; at the moment large motion in 4K is its weakest |

Both have several speeds. The plugin can choose one per frame to keep up with playback, the program offers them as `fastest`, `fast`, `balanced`, `high` and
`best`. The faster ones show the network a smaller picture and stop it earlier ([docs/levels.md](docs/levels.md), with scores); the output is always sampled from the full frames, with a cubic B-spline (the original uses a bilinear filter, which is softer), and the
motion is corrected on the full frames before that. The networks see the luma of the video only and move the
colours along with it.

Pictures are therefore not identical to those of Practical-RIFE. `tools/convert.py` makes a model file from a `flownet.pkl` of RIFE 4.25 or 4.25.lite if you want its own weights.

## mpv

Needs an mpv with [VapourSynth](https://www.vapoursynth.com). Put `rifecpp.dll` / `rifecpp.so` and the folder `models` into VapourSynth's plugin folder, then in a script:

```python
from vapoursynth import core

core.rifecpp.RIFE(video_in, factor_num=2).set_output()
```

and `mpv --vf=vapoursynth=script.vpy video.mkv`. A script that chooses the rate by the display, for mpv-lazy: [players/mpv-lazy](players/mpv-lazy). All arguments: [vapoursynth/README.md](vapoursynth/README.md).

## Build

CMake 3.20 and a C++17 compiler. The compiler for the kernels (Slang) and the Vulkan headers are downloaded, checked by their hashes.

```
cmake -S . -B build -DRIFE_VAPOURSYNTH=ON -DRIFE_VAPOURSYNTH_INCLUDE=<folder of VapourSynth4.h>
cmake --build build --config Release --parallel 8
```

How the kernels work and what they cost: [docs/vulkan.md](docs/vulkan.md); measuring programs: [bench](bench).

## In your own program

**Command line.** `rife` takes the arguments of [rife-ncnn-vulkan](https://github.com/nihui/rife-ncnn-vulkan), writes the same files and lines and returns the same exit status, so it can stand in its place. It also takes
videos. Other programs and agents get JSON from `rife <action> name=value ...` ([docs/cli.md](docs/cli.md)).

```
rife -i clip.mp4 -o out.mp4            twice the frames per second; -r 60: 60 frames per second
rife -i frames/ -o out/                twice the pictures (png, jpg, webp)
rife -0 a.png -1 b.png -o middle.png   the picture between two
```

**C.** [include/rife.h](include/rife.h) is the whole interface: open a model for one kind of video, ask for the frame at any time between any two frames. The package `rife.cpp-<version>-library-<system>` has the header,
the shared library, which needs nothing but the C library and a Vulkan driver, and [an example](example). `cmake --install build --prefix <folder>` makes the same.

```cmake
find_package(rife 0.1 REQUIRED)
target_link_libraries(player PRIVATE rife::rife)
```

or `cc player.c $(pkg-config --cflags --libs rife)`. A program runs with every later version that has the same first two numbers, from 1.0 on the same first number.

**Python.** `pip install rife_cpp-<version>-py3-none-<system>.whl`: takes and returns numpy arrays, needs neither PyTorch nor CUDA, and has the model inside ([python/README.md](python/README.md)).

```python
between = rife.Interpolator()
middle = between(first, second)  # [height, width, 3], RGB
for picture in between.frames(pictures, factor=2.5):  # 24 to 60 frames per second
    ...
```

**ComfyUI.** [comfyui](comfyui) is a node on top of it.

## License

Apache-2.0. The weights `4.25.lite-exits` are MIT, from weights with copyright by hzwer. The program contains libwebp (BSD) and stb ([NOTICE](NOTICE)).
