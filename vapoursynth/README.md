# VapourSynth plugin

`core.rifecpp.RIFE(clip, model="rife-4.25-lite-enhanced", factor_num=2, factor_den=1, fps_num=0, fps_den=1, keep_source=0, network_height=0, max_width=0, max_height=0, cut=0.8, same=1, realtime=0, level="quality", gpu_id=0, log=None, status=None, limit=None, off="", output_filter=None, backend="vulkan")`

| | |
|---|---|
| `clip` | YUV 4:2:0, 4:2:2, 4:4:4 or RGB, 8 to 16 bit integers. The output has the same format. Colours follow the frame properties |
| `model` | name of a model beside the plugin: `rife-x` for `models/rife-x.gguf` or `models/rife-x-20261223.gguf`, of several the latest, or the path of a file, as `rife model.download` returns it |
| `factor_num`, `factor_den` | output frames per source frame; 5 and 2 make 60 fps of 24. Source frames of different duration are divided each by itself, so the output follows the clock of the source, gaps too: the choice where VapourSynth is a DirectShow filter. PotPlayer's own VapourSynth gives the time of a frame as its duration and needs [`AssumeFPS` first](../docs/players.md) |
| `fps_num`, `fps_den` | output frame rate instead of a factor. Every output frame lasts equally long; if the clip has a frame rate, that one counts and not the durations of its frames |
| `keep_source` | 1: with `fps_num` every source frame is shown once, by the output frame nearest to its time, and new frames divide the gaps evenly. 24 to 60 fps then alternates between 3 and 2 output frames per source frame: fewer new frames, slightly uneven steps. 0: all steps have the same length, and most source frames are replaced |
| `network_height` | most lines of the picture that the network sees; 0: as the levels of the model say (1080). Less is faster; the output is always sampled from the full frames |
| `max_width`, `max_height` | the output is scaled down until it fits, with a Hermite filter against flicker; 0: no limit. With the size of the screen a film in 4K costs less everywhere: in the GPU, in the copies, in the player |
| `cut` | above this difference (0 to 1) two frames are different scenes and the first one is shown until the second; 1 turns it off |
| `same` | below this change (in 8-bit steps, of a small area) two frames are the same picture, and nothing is computed; 0 turns it off |
| `realtime` | share of the playing time that the GPU may use, for example 0.7: the best level up to `level` whose new frames kept to it for nine in ten of the source frames of the last seconds. A better level is tried now and then. If even the fastest one takes longer, some new frames are left out and the nearer source frame is shown, so that the picture keeps up with the sound. While the driver still compiles the network, at the first start, the clip goes on without new frames. 0: always `level`, and the first frame waits for it |
| `level` | `smooth`, `balanced`, `quality`, or a level such as `720-5` or `full-5` ([levels.md](../docs/levels.md)). With `realtime` a preset is the best level that may be chosen, `max-720-5` the same from this level on, and `720-5` stays: new frames for which there is no time are left out |
| `backend` | `vulkan` by default. For `cuda` on Windows or Linux x64, copy the [CUDA engine](../docs/cuda.md) of the same version beside the plugin |
| `gpu_id` | index into the names of `core.rifecpp.Devices()`, or `core.rifecpp.Devices(backend="cuda")` for CUDA. With a single device that is a string and not a list: VapourSynth hands every list of one to Python so |
| `log` | file that gets a line when the filter ends (players end it at every seek too): new frames, the share of late frames (longer in the GPU than on the screen), new frames that were left out, GPU time per new frame as mean, P90, P95, P99 and maximum, frames per level |
| `status` | file with one line of JSON about the last two seconds, written anew every second and deleted when the filter ends: `new_frames` (true; false after the GPU has failed, with the reason in `error`: the film goes on without them), `level` (now in use), `mean_ms`, `p95_ms`, `late` (0 to 1), `left_out`; `frames`, the new ones since the start; `device`, the name of what computes, and `processor`, true if that is the processor |
| `limit` | file in which another program says what it wants for now; looked at ten times per second while new frames are made. A level as in `level`, instead of it, for example a faster one when pictures come late to the screen. `none`: no new frames, the nearest one of the clip instead, for example while the window is resized. A second word is a gap for `rife_set_gap`, so that other programs can draw between pieces of a frame: `max-720-4 0.4`. Without the file `level` counts |

Every output frame has `_DurationNum`, `_DurationDen` and, if the source has it, `_AbsoluteTime` of its own.

`off` and `output_filter` are for studying the engine: parts to leave out (`shared_run`, `local_correction`, `correction`, `sparse_motion`, with commas between them, or `all`) and the filter that samples the frames (`bspline9`,
`catmull_rom`, `bilinear`). [docs/levels.md](../docs/levels.md) says what each is worth.

Install: `rifecpp.dll` or `rifecpp.so` and the folder `models` go together into a folder that VapourSynth loads plugins from: `<site-packages>/vapoursynth/plugins` in new versions, `vs-plugins` in the portable ones that mpv-lazy
brings, or a folder of your own that the environment variable `VAPOURSYNTH_EXTRA_PLUGIN_PATH` names ([documentation](https://www.vapoursynth.com/doc/installation.html#plugin-autoloading)). Any version can also load the file in the
script: `core.std.LoadPlugin('/path/to/rifecpp.so')`.

The minimum is VapourSynth R55. Its header `VapourSynth4.h` is LGPL-2.1 and not part of this repository; a program that uses only declarations and short inline functions of a header is free of that license
(section 5).

You may use the VapourSynth plugin, its built-in engine, the mpv-lazy scripts and their source code under either Apache-2.0 or GPL-2.0-or-later, with a Windows runtime exception in NOTICE.
