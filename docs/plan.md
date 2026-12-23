# Plan of rife.cpp 0.1

One library that computes the frames between two video frames with RIFE, on any GPU with Vulkan. First use: real-time playback in mpv through VapourSynth, as mpv-lazy users do it. Default weights: Practical-RIFE
4.25.lite, fine-tuned so that early blocks also give good frames. Claim: sharper than the original (cubic B-spline instead of bilinear sampling, motion corrected on the full frames) and several times faster than ncnn, a download of 11 MB per model instead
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
0.2: our finished network; zero-copy frames (below); Android.
Then: WebGPU as the second backend, in the browser through WebAssembly (below).
Left out: a CPU backend, training, scaling up, smoothing over repeated frames in animation.

## C interface (`include/rife.h`)

`rife_open(options, video)` loads a model for one size and format of video; `rife_interpolate(r, a, b, t, level, out)` computes the frame at time t between two frames and
may be called from several threads, which overlaps copying and computing. A frame carries a number; the library keeps the encoded frames of the last numbers, so consecutive
pairs, several t per pair and overlapping calls encode every frame once. A level is a speed of the model: the size of the network's picture and the block after which it stops, an ordered list in the model file;
`rife_pick_level(r, milliseconds)` names the best one that has kept to that time. `rife_compare(video, a, b)` tells cuts and repeated frames. Errors: null or a status, text in `rife_error()`. Nothing in
the interface knows how many blocks a network has. The networks see luma only, so there are no kernels for colour input; colour planes are sampled along the same flow.

Animation drawn on twos and threes shows every picture two or three times; to move smoothly it needs the pair (first showing of one picture, first showing of the next) and t from
their time stamps, for all output frames between them. The interface already takes any two frames and any t, and `rife_compare` finds the repeats. What is missing is the choice of pair in the
plugin and the program, which have the time stamps (`src/timeline.h`), with a look-ahead of the longest run. It changes shown frames, so it will be an option.

## Model file

GGUF version 3 (the container of whisper.cpp and llama.cpp; Hugging Face shows its content), read by our own loader of about 150 lines. Metadata: blocks (scale, widths, ResConvs, dilations),
sampling filter of the output, levels, date, source and license of the weights. Tensors: the network's convolutions in fp16 [out, in, height, width], ResConv scale already
multiplied into filter and bias. Every key and shape is checked. The packing for a device happens when the file is loaded.

## Structure

Ports and adapters, as in the author's katrain-neo and AID: the core (model file, cuts, time stamps, planning) knows no GPU, no video file and no program. Ports: the engine (Vulkan, later WebGPU), and source and sink
of frames (ffmpeg, y4m; a player pulls frames itself through the plugin; WebCodecs later). Table of folders and rules: `AGENTS.md`; `tests/test_architecture.py` enforces them.

The program `rife` holds the only list of operations (`docs/cli.md`): the command line, the panel in `app/` and agents use the same table of actions.

## Models

| name | | |
|---|---|---|
| `4.25.lite-exits` | default | fine-tuned from the author's 4.25.lite so that block 3 also gives good frames; luma input, features at half resolution, a lighter block 4 |
| `nightly` | unfinished | our own network from scratch, still in training. Changes without notice; its metadata names epoch, date, scores and weak points |

More of them can be downloaded (`docs/release.md`). `tools/trained.py` makes both in one step from the research repository and writes nothing if the file computes another picture than the training network.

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

## RIFE Kit on Android

The same panel, actions and tests as on the desktop (decided 2026-12-23). What differs lies behind the ports of `app/lib/src/ports`. Android 12 and later, arm64; target API 36, which Google Play asks for
[since 2026-08-31](https://developer.android.com/google/play/requirements/target-sdk).

**The film has a surface of its own, below a transparent Flutter view.** The widgets leave a hole where the film is, so they draw on it as anywhere else; the way over `OnPicture` and mpv is only for the desktop.

| | drawn by the GPU per frame, behind the network | Flutter, while only the film moves | HDR | pace |
|---|---|---|---|---|
| **surface of its own** | once, by mpv | rests | possible: the surface can have a colour space of its own | mpv's, and the surface asks the screen for 60 Hz |
| texture in Flutter | twice: mpv into the texture, Flutter onto the screen | draws every frame of the film | lost, Flutter's surface is SDR with 8 bits | that of Flutter's frames |
| platform view | once, as the first in the best case ([Hybrid Composition++](https://docs.flutter.dev/platform-integration/android/platform-views), experimental, API 34, Vulkan only); on other phones twice | rests, or shares the main thread | as the first | as the first |

No frame crosses the CPU: the decoder's `AHardwareBuffer` goes to the network, its output to mpv's OpenGL (`players/mpv/patches/0003`). mpv maps HDR to SDR there for now. What `bench/screen` shows is still to be won: it hands the
network's buffers to the display without drawing and takes 2.1 W where a player takes 2.9 W (`docs/android.md`). That needs a video output of mpv that does the same, with subtitles on a second surface, and only a surface of its own
allows it.

**mpv runs in the process of the app**, because no other process can draw into its window; Dart starts it with FFI (`app/android/native/mpv_host.c`, 100 lines, which also hand over the surface when it comes and goes). They speak over mpv's JSON
connection, a socket in the app's private folder, as on the desktop: `MpvPlayer`, its states and its tests are the same code. Calls of `mpv_command` would need a second translation of every command and event, for a few messages per second.

**`rife` and FFmpeg stay programs.** Android lets an app start programs from the folder of its own libraries, so they are packed as `librife_program.so` and `libffmpeg.so`, and `ProcessRife` is that of the desktop: progress,
cancelling by closed input, and a crash of a driver that does not take the app with it. The encoder is MediaCodec. While a file is worked on, a foreground service of the type for media processing holds the app, with the progress and "cancel" in its
notification. Such a service may run [6 hours a day](https://developer.android.com/develop/background-work/services/fgs/timeout), counted anew whenever the app is opened.

**Files** come from the system's picker, "Open with" and "Share" as `content://` addresses; the player needs no permission. mpv opens these addresses itself (FFmpeg's protocol `content`), and the permission is kept, so that the
list of the last films works later. `rife` is another process and cannot open them: when a tool is used for the first time the app asks for the permission to read videos and passes on their paths. Android lets an app write new videos into the usual folders, so the
result lies beside its source as on the desktop, and the gallery is told about it.

## WebGPU and WebAssembly

First use: a web page that takes an mp4 and returns it with 60 fps, computed in the browser (WebCodecs decodes and encodes), nothing to install. Later a browser extension and a JavaScript package.

Library: `src/engine.h` is the only border to a GPU API. Model file, packing of the weights, cuts, time stamps and the choice of the exit stay free of Vulkan types and compile to WebAssembly; WebGPU is a second
implementation of that one class, chosen at build time. No registry of backends.

C interface: nothing may block in a browser, so results come later. Changes, all of them additions:
- `rife_submit(r, a, b, t, exit, out, done, user)` returns at once and calls `done(user, error)`; the frames' memory must stay until then. `rife_interpolate` stays for native programs as submit and wait. In the
  browser `rife_open` has the same twin, because devices and pipelines are created asynchronously there.
- the model from memory (`model_data`, `model_size`) beside the path;
- frames that are already on the GPU: the same function as for Vulkan images, with WebGPU textures, so that a `VideoFrame` comes in and goes to canvas or encoder without a copy through WebAssembly memory.

What the kernels need for it: one source for SPIR-V and WGSL; a path in plain arithmetic, without cooperative matrices (it also serves Vulkan devices that lack them); at most 8 storage buffers and 4 storage textures per
kernel; arguments in a uniform buffer where push constants do not exist; 16 KB of group memory; Catmull-Rom from bilinear samples, not from a filter extension; results of the 8 and 16 bit planes written to buffers, as WebGPU
has no storage textures of those formats; `shader-f16` as a requirement, refused with a message otherwise.

State of the kernels (`tests/test_targets.py`, in CI): Slang turns 63 of 103 into WGSL and 65 into Metal source, all that do without matrix steps, so the whole network in plain arithmetic. The others are the
convolutions and the encoder with matrix steps: WGSL has none, Metal has 8 x 8 x 8 only and no way to reach the sums that a lane holds. Before a browser runs them:
- Chrome's compiler (tint, Dawn 3cc310e) takes all but the 3 x 3 convolutions of block 4 and of the encoder, whose unrolled sums nest too deep for its parser, and `correct`, whose early exit stands before a
  barrier (it has to come from `workgroupUniformLoad`).
- Firefox's (naga) does not know `bitcast` between `u32` and `vec2<f16>`, which most kernels use to store pairs.
- Apple's compiler has not seen the Metal source yet.

### The page "This device" on the web

The page of RIFE Kit compiles for the web with Flutter as it is (`app/AGENTS.md`); it gets everything through the port `Rife`. What it needs next, in this order:
1. An adapter of that port with `dart:js_interop`: `device.list` and `device.describe` from `GPUAdapter.info`, `features` and `limits`. The ids of the facts stay the same where the thing is the same: `fp16`
   (`shader-f16`), `subgroups` (`subgroups`, with `subgroupMinSize` and `subgroupMaxSize`), `timestamps` (`timestamp-query`). New ones: storage buffers and storage textures per kernel, group memory. Browsers hide the driver, and matrix units do not exist there.
2. `device.rates`: a read of 64 MB and multiply-adds in fp16 and fp32. The kernels are those of `src/engine/shaders/measure`, turned into WGSL by Slang. Times come from `timestamp-query`, which browsers round to 100 us unless the page is
   isolated, so a launch has to take 10 ms and more; without the feature from `onSubmittedWorkDone`.
3. `device.benchmark` when the engine runs on WebGPU. Until then the page has no levels: it leaves out what it does not know.
