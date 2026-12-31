# Levels: the speeds of a model

A level is the size of the picture that the network sees together with how many of its blocks run. Which ones are worth having was measured on 2026-12-22 with the first weights of `rife-4.25-lite-enhanced`, the
correction of the flow and the B-spline output, on 13 sets of videos. A level is taken by itself only if no other one is as good for less work. It is written as lines and the number of blocks: `720-5`, `1080-5`.
As input, `full-5` asks for the whole picture at any size. The name you get back uses the shorter side of the frame in pixels, before padding.
It is `1080-5` for 1920 x 1080 or 1080 x 1920, `800-5` for 1920 x 800 and `2160-5` for 3840 x 2160.

| frames | levels, fastest first (lines of the network's picture - blocks that run) | input for the whole picture, taken only when named |
|---|---|---|
| up to 1080 lines | 360-4, 480-4, 720-4, 720-5 | full-5 |
| up to 1440 lines | 480-4, 720-4, 1080-4, 1080-5 | full-5 |
| more | 480-4, 720-4, 1080-4, 1080-5 | full-5 |

All levels are there for playback and for files alike. Those of the second column are taken without being asked for, because each looks better than the one before it; the table `worth()` in `src/core/levels.h` holds them.
The model file of 2026-12-23 has no 1080-5 for frames of more than 1440 lines; there 1080-4 is its last one.

- **1080p**: by LPIPS the whole picture is no better than 720 lines. It takes 11.1 instead of 6.2 ms for one new frame on a Radeon 780M, and over 4237 pairs LPIPS has the same mean, 0.0399. It is the
  better one in the slow films of UVG (-6.4%), the worse one in DAVIS (+3.3%), and within 1.6% in seven other sets.
- **4K**: the same with 1080 lines, on 1000 frames from films and Inter4K (2026-12-25). LPIPS and FloLPIPS against 2160-5, in percent with the standard error, + is worse:

| 4K | LPIPS | FloLPIPS |
|---|---:|---:|
| 480-4 | +3.0 ± 0.5 | -0.4 ± 0.9 |
| 720-4 | +1.3 ± 0.4 | -2.4 ± 0.8 |
| 720-5 | +0.7 ± 0.5 | -3.3 ± 0.8 |
| 1080-4 | +0.3 ± 0.3 | -3.1 ± 0.9 |
| 1080-5 | -0.4 ± 0.3 | -3.7 ± 0.9 |

## The three presets

People choose `smooth`, `balanced` or `quality`. Which levels these are depends on the GPU, and only on times that were measured on it: the program knows no names of devices. The rule is `PresetSearch` in `src/core/levels.h`:

| preset | the best of the levels above that 99 of 100 new frames finish within |
|---|---|
| `quality` | 60% of the time that there is for a new frame; the rest is for the player, other programs and a GPU that gets warm |
| `balanced` | 45% |
| `smooth` | the fastest level |

- There are 20.8 ms for a new frame of a film with 24 frames per second at 60, and 10.4 ms at 120. Where no level is that fast the fastest one is taken. A preset is another level for 1080p, 1440p and 4K.
- Times that were measured once stay valid when this rule changes: `rife device.presets known=...` says what the presets are by them, without a GPU. RIFE Kit asks for that at every start, and the browser extension for every video.
- `rife device.presets` measures it ([cli.md](cli.md)). The fastest level of 1080p is always timed. A better level takes longer, so it searches: the middle level first, then the ones above or below it, until each limit lies between two levels. 4K begins with the level at
  which the size before ended, and a time within 15% of a limit gets a longer look. A level that takes longer than a better one was disturbed and is timed up to three times. Where that stays so, `smooth` is the level with the shortest time, so no preset is slower than a better one.
- RIFE Kit measures kept times again, once, in which a level takes over 10% longer than a better one.
- Without such a test, as with files, a preset has a fixed meaning: `quality` is the last level of the second column (720-5, 1080-5), `balanced` 720-4, `smooth` the first one.
- In playback a preset moves to a faster level while the GPU does not keep up. In a browser that is also when more than one in ten pictures come too late while the times of the network are short, because the page and other programs use the same GPU. A level that is named, such as `1080-5`, stays: if it takes too long, some new frames are left out.
- Only levels that are asked for become ready, the wanted one first and then the faster ones that a preset may fall back to (docs/vulkan.md, "The first start").
- While a film plays the level of a preset is chosen by time only (`src/core/choice.h`): the mean of the new frames between two source frames, nine in ten of the last 3 seconds. A better one is tried after 10 seconds, because a GPU with
  little to do lowers its clock and makes every level look slow. Choosing by the motion in the picture gained nothing.
- Times of a benchmark are those of full load. At the pace of a film a GPU lowers its clock: the work between two frames of the film, about two new frames, takes a Radeon 780M 11.4 ms in a benchmark (4K, 720-4, 24 to 60 fps) and keeps it
  busy for 24 to 29 of the 41.7 ms when the film plays. One new frame of it alone takes 9.1 ms in a benchmark. So in playback the choice uses only times that were measured while the film plays.

## When new frames are missing

- Two videos at once take twice the time of one.
- If new frames are missing for some seconds and the preset is at its fastest level, the picture says why, once per video: the GPU is named only if the measured time of the new frames fills 95% of the time that there is
  (RIFE Kit and its browser extension).

## What each part of the engine is worth

The engine does more than the network alone. Every part can be turned off on its own (`rife_options.off` and `output_filter` in `include/rife.h`, `off` and `output_filter` of the program, the plugin and the Python package, `--off` and `--filter` of bench); with all of them
off it computes what PyTorch does from the same weights. The table says what changes when a part is off, at 1080p; the 780M at 1.4 to 1.5 GHz, 2026-12-22. ms: for one new frame / for the two between two source frames, 24 to 60 fps. LPIPS:
over 115 pairs of X4K1000FPS, Inter4K and UVG, at 480-4 / 720-4; + is worse.

| off | Radeon 780M, 480-4 | 780M, 720-5 | Quadro RTX 6000, 480-4 | Quadro, 720-5 | LPIPS |
|---|---:|---:|---:|---:|---:|
| `shared_run` | 0 / +1.34 | 0 / +5.18 | 0 / +0.44 | 0 / +1.14 | +0.1 / -0.2% |
| `local_correction` | +0.09 / +0.13 | +0.10 / +0.10 | +0.01 / +0.01 | +0.02 / +0.02 | -0.6 / -0.4% |
| `correction` | -0.24 / -0.04 | -0.78 / -0.43 | -0.07 / -0.07 | -0.08 / -0.09 | +22 / +12% |
| filter `catmull_rom` | +0.61 / +1.41 | +0.26 / +1.11 | +0.02 / +0.07 | +0.02 / +0.06 | +8.5 / +8.5% |
| filter `bilinear`, as the original | -0.39 / -0.93 | -0.62 / -1.06 | -0.08 / -0.14 | -0.10 / -0.19 | +38 / +38% |
| all three parts | -0.23 / +0.89 | -0.66 / +5.14 | -0.07 / +0.31 | -0.08 / +1.14 | +22 / +12% |

- `shared_run`: LPIPS over 1911 other pairs, 1/24 s apart, where the engine finds the motion of 14% too fast and gives every output its own run.
- `local_correction`: in the clip of the table half of the picture gets the last step. Over the 115 pairs it is 35% (P95 75%); the step then takes 0.10 instead of 0.21 ms on the 780M, and in full motion as long
  as before.

- `sparse_motion` is a part of the engine for the processor alone, where it saves 30 of 156 ms on one core for two frames (`480-4`, 1080p, Xeon Gold 5218); what it does to the picture is in [cpu.md](cpu.md#pictures).

### In 8 bit

`rife_options.arithmetic` "int8" (`--arithmetic int8` of bench) computes the network with maps and most filters in 8 bits ([model_file.md](model_file.md)). It is off by default and needs a model file that holds both; the published ones do
not yet. Its kernels need the matrix step 16 x 16 x 16 on fp16 and
on 8-bit integers. The Radeon 780M has both. NVIDIA's drivers have the one on integers only with 32 input channels (550 on a Quadro RTX 6000, 595 on an RTX PRO 6000): there
int8 is refused. On the Radeon a new frame at 1080p takes 6 to 13% less time with it, most at all lines (2026-12-22).

The ResConvs of blocks 2 to 4 gain most (-18 to -41%), then the inputs of the blocks (-40 to -50%). The Encoder, the correction and the output frame stay as they are.

## What the engine delivers

Through rife.cpp the LPIPS of a level is within 1% of that of PyTorch in fp32 from the same weights, at one place 1.4% worse (268 pairs of DAVIS, UVG, Inter4K and X4K1000FPS from 1080p to 4K, 2026-12-22).
