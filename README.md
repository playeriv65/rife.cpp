# rife.cpp

New frames between the frames of a video, computed by the neural network [RIFE](https://github.com/hzwer/Practical-RIFE) on any GPU with Vulkan. A small C++ library without dependencies, made for playback: a
plugin for VapourSynth, so that mpv plays 24 fps films at 48, 60 or the rate of the display.

**State: in development.** The library, the plugin and the model files work and are tested; the Vulkan kernels are being ported and are not in this repository yet, so nothing here computes a frame at the moment.

## What is different

- One file for all resolutions: no engine to build for every video size, no Python, no CUDA or TensorRT. A model is 11 MB.
- The player's own picture goes in and comes out: YUV 4:2:0, 4:2:2, 4:4:4 or RGB, 8 to 16 bit. No conversion filters around it.
- Any factor and any target rate. The durations of the source frames are followed exactly, so videos with a variable frame rate stay in time with their sound.
- Cuts are found and not interpolated; repeated frames cost nothing.
- 4K: the network looks at 1080 lines while the output is still sampled from the 4K frames. That is faster and, for large motion, better.
- Seeking does not load the network again.

## Models

| name | |
|---|---|
| `4.25.lite-exits` | the default: fine-tuned from the official weights of Practical-RIFE 4.25.lite (MIT) so that the network can also stop early |
| `nightly` | our own network, trained from scratch, in its current state. **It is unfinished, still in training, and changes without notice.** `description` in the file names its date, scores and weak points; at the moment large motion in 4K is its weakest |

Both have several speeds. The plugin can choose one per frame to keep up with playback, the program offers them as `fast`, `balanced` and `best`. A speed is the size of the picture that the network sees together with the
block after which it stops; the output is always sampled from the full frames, with a Catmull-Rom filter (the original uses a bilinear one, which is softer). The networks see the luma of the video only and move the
colours along with it.

Pictures are therefore not identical to those of Practical-RIFE. `tools/convert.py` makes a model file from a `flownet.pkl` of RIFE 4.25 or 4.25.lite if you want its own weights.

## mpv

Needs an mpv with [VapourSynth](https://www.vapoursynth.com). Put `rifecpp.dll` / `rifecpp.so` and the folder `models` into VapourSynth's plugin folder, then in a script:

```python
from vapoursynth import core

core.rifecpp.RIFE(video_in, factor_num=2).set_output()
```

and `mpv --vf=vapoursynth=script.vpy video.mkv`. For mpv-lazy: [players/mpv-lazy](players/mpv-lazy). All arguments: [vapoursynth/README.md](vapoursynth/README.md).

## Build

CMake 3.20 and a C++17 compiler.

```
cmake -S . -B build -DRIFE_VAPOURSYNTH=ON -DRIFE_VAPOURSYNTH_INCLUDE=<folder of VapourSynth4.h>
cmake --build build --config Release
```

## C interface

[include/rife.h](include/rife.h): open a model for one kind of video, ask for the frame at any time between any two frames.

## License

Apache-2.0. The weights `4.25.lite-exits` are MIT, from weights with copyright by hzwer ([NOTICE](NOTICE)).
