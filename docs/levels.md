# Levels: the speeds of a model

A level is the size of the picture that the network sees together with the block after which it stops. Which ones are worth having was measured on 2026-12-22 with the weights of `4.25.lite-exits`, the
correction of the flow and the B-spline output, on 13 sets of videos. A level is taken by itself only if no other one is as good for less work. It is written as lines and block: `720/4`, `all/4`.

| frames | levels, fastest first (lines of the network's picture / last block) | also there, taken only when it is named |
|---|---|---|
| up to 1080 lines | 360/3, 480/3, 720/3, 720/4 | all/4 |
| up to 1440 lines | 480/3, 720/3, 1080/3, 1080/4 | all/4 |
| more | 480/3, 720/3, 1080/3, 1080/4 | all/4 |

All levels are there for playback and for files alike. Those of the second column are taken without being asked for, because each looks better than the one before it; the table `worth()` in `src/core/levels.h` holds them.
The model file of 2026-12-23 has no 1080/4 for frames of more than 1440 lines; there 1080/3 is its last one.

- **1080p**: by LPIPS the whole picture is no better than 720 lines. With the weights of 2026-12-23 it takes 14.4 instead of 7.4 ms for one new frame on a Radeon 780M at 1.4 GHz, and over 4237 pairs LPIPS has the same mean, 0.0399. It is the
  better one in the slow films of UVG (-6.4%), the worse one in DAVIS (+3.3%), and within 1.6% in seven other sets.
- **4K**: the same with 1080 lines, on 1000 frames from films and Inter4K (2026-12-25). LPIPS and FloLPIPS against all/4, in percent with the standard error, + is worse:

| 4K | LPIPS | FloLPIPS |
|---|---:|---:|
| 480/3 | +3.0 ± 0.5 | -0.4 ± 0.9 |
| 720/3 | +1.3 ± 0.4 | -2.4 ± 0.8 |
| 720/4 | +0.7 ± 0.5 | -3.3 ± 0.8 |
| 1080/3 | +0.3 ± 0.3 | -3.1 ± 0.9 |
| 1080/4 | -0.4 ± 0.3 | -3.7 ± 0.9 |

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
  which the size before ended, and a time within 15% of a limit gets a longer look.
- Without such a test, as with files, a preset has a fixed meaning: `quality` is the last level of the second column (720/4, 1080/4), `balanced` 720/3, `smooth` the first one.
- In playback a preset moves to a faster level while the GPU does not keep up. In a browser that is also when more than one in ten pictures come too late while the times of the network are short, because the page and other programs use the same GPU. A level that is named, such as `all/4`, stays: if it takes too long, some new frames are left out.
- Only levels that are asked for become ready, the wanted one first and then the faster ones that a preset may fall back to (docs/vulkan.md, "The first start").
- While a film plays the level of a preset is chosen by time only (`src/core/choice.h`): the mean of the new frames between two source frames, nine in ten of the last 3 seconds. A better one is tried after 10 seconds, because a GPU with
  little to do lowers its clock and makes every level look slow. Choosing by the motion in the picture gained nothing.
- Times of a benchmark are those of full load. At the pace of a film a GPU lowers its clock: the work between two frames of the film, about two new frames, takes a Radeon 780M 11.4 ms in a benchmark (4K, 720 lines, block 3, 24 to 60 fps) and keeps it
  busy for 24 to 29 of the 41.7 ms when the film plays. One new frame of it alone takes 9.1 ms in a benchmark. So in playback the choice uses only times that were measured while the film plays.

## In a film, on three devices

720 lines, block 4 at 1080p, 24 to 60 fps: ms for all the work between two frames of the film, two new frames on average, for which there are 41.7. All measured, 2026-12-23; the Quadro again on 2026-12-26. The Radeon and the Quadro
with `bench --levels` at full load, the Radeon at 1.4 GHz; the phone, GPU and DSP together, while it plays on its battery, 1920 frames of the film with the GPU at 700 MHz at most ([android.md](android.md)).
The time of one new frame is in the [README](../README.md#speed). The site reads this table.

| device | ms per frame of the film, of 41.7: mean | P99 |
|---|---:|---:|
| Quadro RTX 6000 (2018) | 1.2 | 1.2 |
| Radeon 780M | 8.4 | 9.0 |
| Snapdragon 8 Elite Gen 5 | 17.9 | 18.9 |

## What a picture in two halves costs

RIFE Kit can show another picture in the right half: the film as it is, or new frames by another method ([vulkan.md](vulkan.md#two-other-methods-beside-the-network)). Quadro RTX 6000 at full load, 2026-12-26, ms on the GPU for one new frame, mean / P99 of 200, 24 to 60 fps:

| frames, level | new frames everywhere | film | DIS | MEMC |
|---|---:|---:|---:|---:|
| 1080p, 360/3 | 0.82 / 0.85 | 0.82 / 0.85 | 1.68 / 1.80 | 1.68 / 1.85 |
| 1080p, 720/4 | 1.04 / 1.10 | 1.13 / 1.14 | 1.77 / 1.89 | 1.90 / 1.97 |
| 4K, 480/3 | 2.50 / 2.72 | 3.11 / 6.03 | 4.28 / 4.37 | 4.97 / 5.16 |
| 4K, 1080/4 | 2.85 / 3.21 | 3.02 / 3.63 | 4.53 / 4.77 | 5.25 / 5.39 |

- The film costs one copy of the picture, on the processor in the players for computers. DIS and MEMC find the motion themselves, in their half and 128 pixels around it, which takes about as long as the network. The network does not
  compute its output for that half, but the motion for all of the picture.
- Two videos at once take twice the time of one.
- If new frames are missing for some seconds and the preset is at its fastest level, the picture says why, once per video: the GPU is named only if the measured time of the new frames fills 95% of the time that there is
  (`app/lib/src/model/shortfall.dart`, for the extension `web/src/shortfall.ts`).

## What each part of the engine is worth

The engine does more than the network alone. Every part can be turned off on its own (`rife_options.off` and `output_filter` in `include/rife.h`, `off` and `output_filter` of the program, the plugin and the Python package, `--off` and `--filter` of bench); with all of them
off it computes what PyTorch does from the same weights. The table says what changes when a part is off, at 1080p, measured on 2026-12-22 with the network of then, which was heavier than the present one; the 780M at 1.4 to 1.5 GHz. ms: for one new frame / for the two between two source frames, 24 to 60 fps. LPIPS:
over 115 pairs of X4K1000FPS, Inter4K and UVG, at 480 / 720 lines, block 3; + is worse.

| off | Radeon 780M, 480 lines, block 3 | 780M, 720 lines, block 4 | Quadro RTX 6000, 480 lines, block 3 | Quadro, 720 lines, block 4 | LPIPS |
|---|---:|---:|---:|---:|---:|
| nothing: the time itself, ms | 3.2 / 4.2 | 9.2 / 10.6 | 0.71 / 0.84 | 1.76 / 2.01 | |
| `shared_run` | 0 / +1.34 | 0 / +5.18 | 0 / +0.44 | 0 / +1.14 | +0.1 / -0.2% |
| `local_correction` | +0.09 / +0.13 | +0.10 / +0.10 | +0.01 / +0.01 | +0.02 / +0.02 | -0.6 / -0.4% |
| `correction` | -0.24 / -0.04 | -0.78 / -0.43 | -0.07 / -0.07 | -0.08 / -0.09 | +22 / +12% |
| filter `catmull_rom` | +0.61 / +1.41 | +0.26 / +1.11 | +0.02 / +0.07 | +0.02 / +0.06 | +8.5 / +8.5% |
| filter `bilinear`, as the original | -0.39 / -0.93 | -0.62 / -1.06 | -0.08 / -0.14 | -0.10 / -0.19 | +38 / +38% |
| all three parts | -0.23 / +0.89 | -0.66 / +5.14 | -0.07 / +0.31 | -0.08 / +1.14 | +22 / +12% |

- `shared_run`: LPIPS over 1911 other pairs, 1/24 s apart, where the engine finds the motion of 14% too fast and gives every output its own run.
- `local_correction`: in the clip of the table half of the picture gets the last step. Over the 115 pairs it is 35% (P95 75%); the step then takes 0.10 instead of 0.21 ms on the 780M, and in full motion as long
  as before.

### In 8 bit

`rife_options.arithmetic` "int8" (`--arithmetic int8` of bench) computes the network with maps and most filters in 8 bits ([model_file.md](model_file.md)). It is off by default and needs a model file that holds both; the published ones do
not yet. Its kernels need the matrix step 16 x 16 x 16 on fp16 and
on 8-bit integers. The Radeon 780M has both. NVIDIA's drivers have the one on integers only with 32 input channels (550 on a Quadro RTX 6000, 595 on an RTX PRO 6000): there
int8 is refused. ms, both kinds in turn at 1.4 GHz, 1080p, all parts on, the network of 2026-12-22; "24 to 60" is the work between two frames of the film, of 41.7 ms:

| Radeon 780M | one new frame, fp16 | int8 | 24 to 60, fp16 | int8 |
|---|---:|---:|---:|---:|
| 480 lines, block 3 | 3.17 | 2.96 (-6%) | 4.14 | 3.90 (-6%) |
| 720 lines, block 3 | 4.88 | 4.37 (-10%) | 5.84 | 5.34 (-9%) |
| 720 lines, block 4 | 9.04 | 7.98 (-12%) | 10.36 | 9.27 (-11%) |
| all lines, block 4 | | | 19.62 | 17.06 (-13%) |

The ResConvs of blocks 2 to 4 gain most (-18 to -41%), then the inputs of the blocks (-40 to -50%). The Encoder, the correction and the output frame stay as they are.

## What the engine delivers

Weights of 2026-12-22. The model file through rife.cpp (NVIDIA, 16x16x16 matrix step) on the pairs of the study. LPIPS (AlexNet), lower is better, over the pairs of a set; the last column compares the mean with that of
PyTorch in fp32 on the same pairs. Frames were RGB with 8 bits.

| level | mean | P90 | P95 | P99 | maximum | PSNR, mean | against PyTorch |
|---|---:|---:|---:|---:|---:|---:|---:|
| **1080p: DAVIS** (90 pairs) | | | | | | | |
| 360 lines, block 3 | 0.1146 | 0.2161 | 0.2499 | 0.3409 | 0.4482 | 25.11 | -0.2% |
| 480 lines, block 3 | 0.1139 | 0.2175 | 0.2568 | 0.3534 | 0.4593 | 25.26 | -0.1% |
| 720 lines, block 3 | 0.1133 | 0.2183 | 0.2485 | 0.3724 | 0.4608 | 25.44 | -0.2% |
| 720 lines, block 4 | 0.1114 | 0.2175 | 0.2445 | 0.3685 | 0.4528 | 25.54 | -0.2% |
| all lines, block 4 | 0.1163 | 0.2208 | 0.2694 | 0.3948 | 0.5063 | 25.42 | -0.2% |
| **1080p: UVG, 30 to 60 fps** (112 pairs) | | | | | | | |
| 360 lines, block 3 | 0.0761 | 0.1285 | 0.1774 | 0.2163 | 0.2280 | 30.83 | -0.1% |
| 480 lines, block 3 | 0.0738 | 0.1268 | 0.1727 | 0.1984 | 0.2091 | 31.13 | -0.1% |
| 720 lines, block 3 | 0.0713 | 0.1251 | 0.1720 | 0.1949 | 0.2056 | 31.42 | -0.7% |
| 720 lines, block 4 | 0.0696 | 0.1231 | 0.1742 | 0.1959 | 0.2099 | 31.53 | -0.9% |
| all lines, block 4 | 0.0661 | 0.1217 | 0.1767 | 0.1988 | 0.2053 | 31.55 | -0.8% |
| **1440p: X4K1000FPS at 1440p** (15 pairs) | | | | | | | |
| 480 lines, block 3 | 0.0529 | 0.1001 | 0.1016 | 0.1040 | 0.1045 | 29.40 | -0.7% |
| 720 lines, block 3 | 0.0510 | 0.0990 | 0.1021 | 0.1037 | 0.1041 | 29.74 | -0.6% |
| 1080 lines, block 3 | 0.0512 | 0.0986 | 0.0991 | 0.0993 | 0.0993 | 29.99 | -0.7% |
| 1080 lines, block 4 | 0.0505 | 0.0972 | 0.0980 | 0.0985 | 0.0986 | 30.05 | -0.8% |
| all lines, block 4 | 0.0512 | 0.1021 | 0.1050 | 0.1064 | 0.1068 | 29.73 | -0.7% |
| **4K: Inter4K** (36 pairs) | | | | | | | |
| 480 lines, block 3 | 0.0273 | 0.0572 | 0.0901 | 0.1336 | 0.1517 | 34.38 | -0.1% |
| 720 lines, block 3 | 0.0271 | 0.0563 | 0.0913 | 0.1311 | 0.1483 | 34.43 | +1.4% |
| 1080 lines, block 3 | 0.0264 | 0.0539 | 0.0919 | 0.1271 | 0.1429 | 34.85 | +0.2% |
| all lines, block 4 | 0.0254 | 0.0533 | 0.0896 | 0.1221 | 0.1395 | 35.14 | -0.3% |
| **4K: X4K1000FPS** (15 pairs) | | | | | | | |
| 480 lines, block 3 | 0.0695 | 0.1143 | 0.1185 | 0.1260 | 0.1279 | 28.69 | -0.5% |
| 720 lines, block 3 | 0.0676 | 0.1156 | 0.1215 | 0.1240 | 0.1246 | 29.05 | -0.4% |
| 1080 lines, block 3 | 0.0678 | 0.1127 | 0.1159 | 0.1211 | 0.1224 | 29.33 | -0.5% |
| all lines, block 4 | 0.0716 | 0.1237 | 0.1260 | 0.1301 | 0.1312 | 28.85 | -0.4% |
