# Plan of rife.cpp 0.1

One library that computes the frames between two video frames with RIFE, on GPUs with Vulkan. First use: real-time playback in mpv through VapourSynth, as mpv-lazy users do it. Default weights:
RIFE 4.25 lite, fine-tuned so that early blocks also give good frames. Aim: several times faster than ncnn, a download of 11 MB per model instead
of the 2.7 GB TensorRT package, no engine build of 1 to 10 minutes for every new resolution.

## What the users of the existing tools ask for

Read on 2026-12-22: 73 issues of nihui/rife-ncnn-vulkan, 14 of TNTwise's fork, 37 of the VapourSynth plugin, the RIFE thread and wiki of mpv-lazy, mpv's own filter.

| what they report | where | answer in 0.1 |
|---|---|---|
| crash at stop, pause or seek (most discussed issue of the plugin; Radeon 7900 XTX) | plugin #16, mpv-lazy thread | everything released in order; tested by opening, seeking and closing in a loop |
| scene cuts are interpolated | ncnn #65, #70, plugin #62 | detected on the luma plane, inside the library |
| any factor, any target rate, frame count | ncnn #4, #67, #28, fork #7 | factor or target rate as a fraction |
| variable frame rate drifts away from the sound unless the factor is whole | mpv-lazy FAQ | the duration of every source frame is followed exactly, for every factor and target rate |
| RGB float conversion around the filter: scripts with wrong matrix or range, green frames, PotPlayer hangs | plugin #67, #73, mpv-lazy thread | the player's YUV goes in and comes out, 8 to 16 bit |
| odd sizes and 4:3 distorted | plugin #54, ncnn #63 | padded inside, tests with odd sizes |
| too slow without fp16, on Radeon and Intel | plugin #72, thread | the engine |
| repeated frames in animation cost full time | `skip`, `stat_th` | equal frames are passed on without GPU work |
| 4K: the video itself is scaled down to 1440 lines | mpv-lazy `H_Pre` | only the network runs smaller, the output frame is sampled from the 4K frames |
| silent failures, no list of devices | plugin #65, fork #8 | every failure has a text; `Devices()` |

**Output rate in a player.** The refresh rate of the screen divided by a whole number, so that every frame is seen equally long: the one nearest to 60 and not under 48. That is 60 at 60, 120 and 240 Hz, 72 at 144,
50 at 100, 55 at 165. Of 24 fps at 60 every second frame is shown as it is, the others are replaced by new ones at 0.4, 0.8, 0.2 and 0.6. A script cannot see variable refresh rate, so its users choose. Option: every source
frame is shown once, with slightly uneven steps. 24 to 120 is a choice: every source frame and four new ones, evenly. Any other rate can be given as a number.

mpv destroys and rebuilds the whole VapourSynth script at every seek, so the plugin keeps the network of the last clip for a few seconds instead of loading it again.

## Scope

0.1: C interface as a library for other programs, model file and converter, Vulkan engine (NVIDIA, AMD, Intel) for the official network and for ours, speed chosen per frame, VapourSynth plugin, script for mpv-lazy,
the program `rife` with the command line of rife-ncnn-vulkan for videos and picture files, a Python package with numpy arrays and a ComfyUI node on it, Linux and Windows.
0.2: an engine for CUDA as a file of its own (docs/cuda.md); our finished network; zero-copy frames (below); Android.
Then: WebGPU as the second backend, in the browser through WebAssembly (below).
An engine for the processor, for computers without a GPU that runs the others (docs/cpu.md).
Left out: training, scaling up, smoothing over repeated frames in animation.

## C interface (`include/rife.h`)

`rife_open(options, video)` loads a model for one size and format of video; `rife_interpolate(r, a, b, t, level, out)` computes the frame at time t between two frames and
may be called from several threads, which overlaps copying and computing. A frame carries a number; the library keeps the encoded frames of the last numbers, so consecutive
pairs, several t per pair and overlapping calls encode every frame once. A level is a speed of the model: the size of the network's picture and the block after which it stops, an ordered list in the model file;
`rife_pick_level(r, milliseconds)` names the best one that has kept to that time. `rife_compare(video, a, b)` tells cuts and repeated frames. Errors: null or a status, text in `rife_error()`. Nothing in
the interface knows how many blocks a network has. Our networks see luma; colour planes are sampled along the same flow. Original networks may see RGB (`rife.input` in [model_file.md](model_file.md)).

Animation drawn on twos and threes shows every picture two or three times; to move smoothly it needs the pair (first showing of one picture, first showing of the next) and t from
their time stamps, for all output frames between them. The interface already takes any two frames and any t, and `rife_compare` finds the repeats. What is missing is the choice of pair in the
plugin and the program, which have the time stamps (`src/timeline.h`), with a look-ahead of the longest run. It changes shown frames, so it will be an option.

## Model file

GGUF version 3 (the container of whisper.cpp and llama.cpp; Hugging Face shows its content), read by our own loader of about 150 lines. Metadata: blocks (scale, widths, ResConvs, dilations),
sampling filter of the output, levels, date, source and license of the weights. Tensors: the network's convolutions in fp16 [out, in, height, width], ResConv scale already
multiplied into filter and bias. Every key and shape is checked. The packing for a device happens when the file is loaded.

## Structure

Ports and adapters, as in the author's katrain-neo and AID: the core (model file, cuts, time stamps, planning) knows no GPU, no video file and no program. Ports: the engine (Vulkan, later WebGPU), and source and sink
of frames (ffmpeg, y4m; a player pulls frames itself through the plugin; in a browser WebCodecs). Table of folders and rules: `AGENTS.md`; `tests/test_architecture.py` enforces them.

The program `rife` holds the only list of operations (`docs/cli.md`): the command line, [RIFE Kit](https://github.com/playeriv65/rife-kit) and agents use the same table of actions.

## Models

| name | | |
|---|---|---|
| `rife-4.25-lite-enhanced` | default, an experimental prototype | fine-tuned from the author's RIFE 4.25 lite so that block 3 also gives good frames; luma input, features at half resolution, a lighter block 4 |
| `rife-4.25-lite` | to be downloaded | the author's weights as they are, RGB input; gives the pictures of the original PyTorch code. The page of RIFE Kit does not list it |

How a model is published: `docs/release.md`. `tools/trained.py` makes the first in one step from the research repository and writes nothing if the file computes another picture than the training network; `tools/convert.py` makes the second.

## Players

| player | way | needs |
|---|---|---|
| mpv, mpv-lazy, front ends whose libmpv is built with VapourSynth | `vf=vapoursynth=script.vpy` | plugin and script; hardware decoding with copy back |
| PotPlayer | its own VapourSynth script dialog, or CrendKing's DirectShow filter | the same plugin, a script with its source name (`VpsFilterSource`), test on Windows |
| MPC-HC, MPC-BE | CrendKing's VapourSynth filter (DirectShow) | the same |
| SVP | builds its VapourSynth script itself around the `rife` or vs-mlrt plugin | a decision of its developers |
| VLC, Kodi | no VapourSynth | nothing in 0.1 |

An AviSynth+ plugin would add only old scripts; VapourSynth covers the same players.

## Open for cuts

- Effects that are redrawn in every frame (anime) give a cut at every frame; several cuts in a row are probably no cuts. Needs a test on such scenes.
- Flashes, and fades from and to black, count as cuts and are shown without new frames.
- On laptops the work of one frame should reach the GPU in pieces of a few milliseconds, or the desktop stutters.

## After 0.1: frames stay on the GPU

In 0.1 a frame crosses the bus twice and mpv copies it three times (into VapourSynth, out of it, to the display upload), plus hardware decoding with copy back. At 25 MB per 4K 10 bit
frame and 8 GB/s that is 3 ms per copy, at 1080p 8 bit 0.4 ms (estimates).
mpv no longer takes frame-rate filters of its own: AMD's was merged in 2025-12 and since 2026-10 is being replaced by FFmpeg's `frc_amf`, and NVIDIA optical flow came as FFmpeg's
`fruc_vulkan`, which runs in mpv on Vulkan-decoded frames (`--hwdec=vulkan --vf=fruc_vulkan`). So the native way is an FFmpeg filter `rife_vulkan` that calls this library with FFmpeg's device and
images; mpv then needs no change except the features our kernels require on its device. In our interface that is one more function to open on an existing `VkDevice` and one more to interpolate between
`VkImage`s with timeline semaphores. Gain by the same estimate: 10 to 15 ms per output frame at 4K 10 bit, most of the CPU load; 2 ms at 1080p. Our part is small, acceptance by FFmpeg is slow
and uncertain: its configure treats Apache-2.0 libraries as version 3 only (as mbedTLS), so FFmpeg needs `--enable-version3`; most Windows builds have it. VapourSynth has had GPU frames since R80 (Vulkan 1.4), but mpv's filter does not use them and its device lacks cooperative matrices.

## WebGPU and WebAssembly

State on 2026-12-23: the network runs in Chrome and is right on NVIDIA under Linux and on the processor; page and extension play videos there and the page makes files (`web/README.md`: structure, speed, traps). Open, in this order:
- Radeon 780M and OnePlus 15: right pictures, speed beside Vulkan, the canvas on a real screen, sound. Aim: 1080p from 24 to 60 at 720 lines with block 4 on the 780M;
- the picture appears after about 5 s, most of them compiling every level: start with the first one and compile the others while it plays, as the Vulkan engine does (docs/vulkan.md, "The first start");
- Firefox (naga knows no `bitcast` between `u32` and `vec2<f16>`; the kernels for fp32 do without) and Safari;
- HDR10 and HLG in the player are there (`web/README.md`, "HDR"); to be tried with decoders in hardware on Windows and macOS. SDR with 10 bits is still read with 8.

**Why the plan is compiled and not written again.** Which maps a launch reads, tilings, packing of the weights and the shared run between two frames are 1100 lines of C++ that change every week. A second set in
TypeScript would have to follow each change; as WebAssembly it is the same code, for 130 KB. The C interface stays blocking: the browser does not use it.
