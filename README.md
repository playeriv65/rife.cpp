# rife.cpp

New frames between the frames of a video, computed by the neural network [RIFE](https://github.com/hzwer/Practical-RIFE) on any GPU with Vulkan. A small C++ library without dependencies, made for playback: a
plugin for VapourSynth, so that mpv plays 24 fps films at 48, 60 or the rate of the display.

**State: in development.** The library, the plugin and the model files work and are tested; the Vulkan kernels are being ported and are not in this repository yet, so nothing here computes a frame at the moment.

## What is different

- One file for all resolutions: no engine to build for every video size, no Python, no CUDA or TensorRT. A model is 11 MB.
- The player's own picture goes in and comes out: YUV 4:2:0, 4:2:2, 4:4:4 or RGB, 8 to 16 bit. No conversion filters around it.
- Any factor and any target rate. The durations of the source frames are followed exactly, so videos with a variable frame rate stay in time with their sound.
- Cuts are found and not interpolated; repeated frames cost nothing.
- 4K: the network can look at a smaller picture while the output is still sampled from the 4K frames.
- Seeking does not load the network again.

## Models

| name | |
|---|---|
| `4.25.lite` | the default: weights by the author of RIFE. The network is computed as in the original; the last step samples the two frames with a Catmull-Rom filter instead of the original's bilinear one, which is sharper. So the picture is not identical to the original's. |
| `nightly` | our own network in its current state. **It is unfinished, still in training, and changes without notice.** It has three speeds, and the plugin can choose one per frame to keep up. `description` in the file names its date, scores and weak points; at the moment large motion in 4K is worse than with `4.25.lite`. |

`tools/convert.py` makes a model file from a `flownet.pkl` of RIFE 4.25 or 4.25.lite.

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

Apache-2.0. The weights `4.25.lite` are MIT, copyright hzwer ([NOTICE](NOTICE)).
