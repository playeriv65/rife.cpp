# Numbers

The one place for every size, time and power that we tell others. READMEs, release notes, the site and texts for other projects take their figures from here; `tests/test_numbers.py` fails where one of them has another.
A new measurement replaces its row. There is one value for one thing and no history: older ones are in git.

The model is `rife-4.25-lite-enhanced-20261223.gguf` unless a row says "original weights" (RIFE 4.25 lite by hzwer, `rife-4.25-lite`). A level is the most lines that the network sees and how many of its blocks run ([levels.md](levels.md)). At 1080p without a speed test, `quality` is `720-5`, `balanced` `720-4`, `smooth` `360-4`.
At full speed, FPS counts finished new frames divided by the wall time from the start of the first frame to completion of the last, including gaps between calls. P99 is in milliseconds. 99% of calls finish within that time.
For playback we measure the extra watts used by interpolation at the requested pace, with no late outputs.

## Sizes (MB)

1 MB is 1,000,000 bytes. `gh workflow run release.yml` builds the files and prints the packages; it publishes nothing unless `draft` is set. Sizes of RIFE Kit: [its docs](https://github.com/playeriv65/rife-kit/blob/main/docs/numbers.md).

Local 0.2.4 packages from `c7a2f28`, 2027-01-01, built with Zig 0.17.1 and stripped. Windows here uses MinGW. The release workflow uses MSVC or ClangCL on Windows.

| engine | Windows x64 | Windows ARM64 | Linux x64 | Linux ARM64 |
|---|---:|---:|---:|---:|
| engine: `rife.dll`, `librife.so` | 2.6 | 2.4 | 2.2 | 2.1 |
| engine for CUDA | 3.3 | - | 2.8 | - |
| program `rife` with the engine in it | 4.3 | 3.7 | 3.7 | 3.3 |
| plugin for VapourSynth with the engine in it | 2.7 | - | 2.3 | 2.2 |
| download: program, with model | 12.8 | 12.6 | 12.5 | 12.4 |
| download: library, without model | 1.6 | 1.5 | 1.4 | 1.3 |
| download: CUDA engine | 2.0 | - | 1.8 | - |
| download: Python package, with model | 13.9 | 11.9 | 13.6 | 11.8 |
| download: plugin, with model | 12.0 | - | 11.8 | 11.8 |

| other files | size | commit | date |
|---|---:|---|---|
| Android: `rife-android.aar`, three processors, without a model | 2.8 | c7a2f28 | 2027-01-01 |
| Browser: npm package without a model | 0.84 | c7a2f28 | 2027-01-01 |
| model RIFE 4.25 lite enhanced | 11.2 | | 2026-12-23 |
| model RIFE 4.25 lite, original weights | 11.3 | | 2026-12-30 |
| Android arm64, download: program and C library, with the program for the NPU, without a model | 3.9 | 0.2.4 | 2027-01-01 |
| Android: what the library for apps adds to an APK for arm64, compressed, without a model | 0.9 | after 0.2.3 | 2026-12-31 |
| Android: the same to an APK for all three | 2.5 | after 0.2.3 | 2026-12-31 |
| macOS: `librife.dylib` with Metal | 1.4 | c8f13a7 | 2026-12-30 |
| macOS: program `rife` with Metal | 2.9 | c8f13a7 | 2026-12-30 |
| macOS: `librife-vulkan.dylib`, a file of its own that others can leave out | 1.7 | c8f13a7 | 2026-12-30 |

Browser build from `web/dist`, 2027-01-01, `c7a2f28`. Sizes before and after gzip -9, in decimal MB. The npm package stores the kernels as JSON.

| file | MB | gzip MB |
|---|---:|---:|
| `plan.wasm` | 0.242 | 0.103 |
| `kernels.js` | 3.377 | 0.316 |
| `rgb.js` | 0.488 | 0.044 |

## Full speed (FPS)

One new frame at a time, halfway between two pictures already on the GPU. The older picture’s features are reused. The timed interval excludes transfers, video decoding, video encoding and display. After five seconds of warm-up we time at least five seconds and at least 240 frames. We check the pictures outside the timed interval. In rife.cpp we record the commands once before warm-up. Each timed call submits the work and waits for completion, including synchronization between GPU and NPU where both run. FPS is rounded to the nearest whole frame per second.

2027-01-01, `bench --end-to-end 100000 --at-most 5`. All inputs have 8 bits. rife.cpp is at cd8ff9c for 4:2:0 and at b243cce for RGB and 4:4:4. rife.cpp uses Vulkan unless marked CUDA. Arc 140V on Windows 11, driver 32.0.101.9033, uses 8×16×16 matrix steps unless marked plain. Radeon 780M on Windows, driver 26.12.1, uses 16×16×16 matrix steps unless marked plain. Quadro RTX 6000 on Linux, driver 550.120. OnePlus 15 uses Adreno 840 and Hexagon v81 with direct shared memory and the default event wait. The test selects levels directly, including levels outside the playback presets.

The rows marked `original` use the same 1080p RGB pair and original RIFE 4.25 lite weights on the Quadro. rife.cpp uses `1080-5` with `--off all`. All engines use fp16. We tested ncnn 20261020 on Vulkan with and without Winograd, PyTorch 2.13 with `--fp16`, ONNX Runtime 1.29 with CUDA and TensorRT 10.13. We time one network call and its wait. ncnn records single-use Vulkan commands inside that call.

| device | video | format | level | FPS | frames | seconds | mean ms | P99 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Arc 140V | 1080p | 4:2:0 | 360-4 | 502 | 2510 | 5.00 | 1.99 | 2.06 |
| Arc 140V | 1080p | 4:2:0 | 480-4 | 421 | 2104 | 5.00 | 2.38 | 2.44 |
| Arc 140V | 1080p | 4:2:0 | 720-4 | 313 | 1566 | 5.00 | 3.19 | 3.25 |
| Arc 140V | 1080p | 4:2:0 | 720-5 | 226 | 1132 | 5.00 | 4.42 | 4.48 |
| Arc 140V | 1080p | 4:2:0 | 1080-4 | 183 | 914 | 5.00 | 5.47 | 5.79 |
| Arc 140V | 1080p | 4:2:0 | 1080-5 | 120 | 603 | 5.01 | 8.30 | 8.69 |
| Arc 140V | 4K | 4:2:0 | 480-4 | 243 | 1215 | 5.00 | 4.12 | 4.18 |
| Arc 140V | 4K | 4:2:0 | 720-5 | 159 | 796 | 5.00 | 6.29 | 6.70 |
| Arc 140V plain | 1080p | 4:2:0 | 360-4 | 266 | 1333 | 5.00 | 3.75 | 3.92 |
| Arc 140V plain | 1080p | 4:2:0 | 480-4 | 213 | 1066 | 5.00 | 4.69 | 4.96 |
| Arc 140V plain | 1080p | 4:2:0 | 720-4 | 147 | 733 | 5.00 | 6.82 | 8.52 |
| Arc 140V plain | 1080p | 4:2:0 | 720-5 | 118 | 592 | 5.00 | 8.45 | 9.66 |
| Arc 140V plain | 1080p | 4:2:0 | 1080-4 | 87 | 434 | 5.00 | 11.52 | 14.04 |
| Arc 140V plain | 1080p | 4:2:0 | 1080-5 | 69 | 344 | 5.00 | 14.54 | 16.09 |
| Arc 140V plain | 4K | 4:2:0 | 480-4 | 165 | 823 | 5.00 | 6.08 | 6.59 |
| Arc 140V plain | 4K | 4:2:0 | 720-5 | 95 | 475 | 5.01 | 10.54 | 11.95 |
| Snapdragon 8 Elite Gen 5 | 1080p | 4:2:0 | 360-4 | 458 | 2288 | 5.00 | 2.19 | 2.55 |
| Snapdragon 8 Elite Gen 5 | 1080p | 4:2:0 | 480-4 | 391 | 1955 | 5.00 | 2.56 | 2.95 |
| Snapdragon 8 Elite Gen 5 | 1080p | 4:2:0 | 720-4 | 293 | 1467 | 5.00 | 3.41 | 3.82 |
| Snapdragon 8 Elite Gen 5 | 1080p | 4:2:0 | 720-5 | 224 | 1119 | 5.00 | 4.47 | 4.84 |
| Snapdragon 8 Elite Gen 5 | 1080p | 4:2:0 | 1080-4 | 197 | 983 | 5.00 | 5.09 | 5.42 |
| Snapdragon 8 Elite Gen 5 | 1080p | 4:2:0 | 1080-5 | 134 | 671 | 5.00 | 7.45 | 7.80 |
| Snapdragon 8 Elite Gen 5 | 4K | 4:2:0 | 480-4 | 181 | 904 | 5.00 | 5.53 | 5.71 |
| Snapdragon 8 Elite Gen 5 | 4K | 4:2:0 | 720-5 | 135 | 675 | 5.00 | 7.41 | 7.62 |
| Quadro RTX 6000 | 1080p | 4:2:0 | 360-4 | 1762 | 8811 | 5.00 | 0.57 | 0.62 |
| Quadro RTX 6000 | 1080p | 4:2:0 | 480-4 | 1538 | 7690 | 5.00 | 0.65 | 0.68 |
| Quadro RTX 6000 | 1080p | 4:2:0 | 720-4 | 1234 | 6169 | 5.00 | 0.81 | 0.84 |
| Quadro RTX 6000 | 1080p | 4:2:0 | 720-5 | 931 | 4653 | 5.00 | 1.07 | 1.11 |
| Quadro RTX 6000 | 1080p | 4:2:0 | 1080-4 | 833 | 4168 | 5.00 | 1.20 | 1.35 |
| Quadro RTX 6000 | 1080p | 4:2:0 | 1080-5 | 548 | 2739 | 5.00 | 1.83 | 1.88 |
| Quadro RTX 6000 | 4K | 4:2:0 | 480-4 | 857 | 4287 | 5.00 | 1.17 | 1.37 |
| Quadro RTX 6000 | 4K | 4:2:0 | 720-5 | 579 | 2897 | 5.00 | 1.73 | 1.77 |
| Quadro RTX 6000 | 1080p | RGB | original | 436 | 2181 | 5.00 | 2.29 | 2.41 |
| Quadro RTX 6000 CUDA | 1080p | 4:2:0 | 360-4 | 1864 | 9321 | 5.00 | 0.54 | 0.55 |
| Quadro RTX 6000 CUDA | 1080p | 4:2:0 | 480-4 | 1607 | 8037 | 5.00 | 0.62 | 0.64 |
| Quadro RTX 6000 CUDA | 1080p | 4:2:0 | 720-4 | 1339 | 6698 | 5.00 | 0.75 | 0.76 |
| Quadro RTX 6000 CUDA | 1080p | 4:2:0 | 720-5 | 978 | 4890 | 5.00 | 1.02 | 1.05 |
| Quadro RTX 6000 CUDA | 1080p | 4:2:0 | 1080-4 | 900 | 4501 | 5.00 | 1.11 | 1.13 |
| Quadro RTX 6000 CUDA | 1080p | 4:2:0 | 1080-5 | 551 | 2757 | 5.00 | 1.81 | 1.89 |
| Quadro RTX 6000 CUDA | 4K | 4:2:0 | 480-4 | 886 | 4431 | 5.00 | 1.13 | 1.15 |
| Quadro RTX 6000 CUDA | 4K | 4:2:0 | 720-5 | 606 | 3029 | 5.00 | 1.65 | 1.70 |
| Quadro RTX 6000 CUDA | 1080p | RGB | original | 451 | 2255 | 5.00 | 2.22 | 2.27 |
| Quadro RTX 6000 plain | 1080p | 4:2:0 | 360-4 | 1386 | 6931 | 5.00 | 0.72 | 0.75 |
| Quadro RTX 6000 plain | 1080p | 4:2:0 | 480-4 | 1176 | 5882 | 5.00 | 0.85 | 0.89 |
| Quadro RTX 6000 plain | 1080p | 4:2:0 | 720-4 | 810 | 4052 | 5.00 | 1.23 | 1.38 |
| Quadro RTX 6000 plain | 1080p | 4:2:0 | 720-5 | 562 | 2811 | 5.00 | 1.78 | 1.83 |
| Quadro RTX 6000 plain | 1080p | 4:2:0 | 1080-4 | 449 | 2247 | 5.00 | 2.23 | 2.31 |
| Quadro RTX 6000 plain | 1080p | 4:2:0 | 1080-5 | 311 | 1554 | 5.00 | 3.22 | 3.28 |
| Quadro RTX 6000 plain | 4K | 4:2:0 | 480-4 | 730 | 3651 | 5.00 | 1.37 | 1.41 |
| Quadro RTX 6000 plain | 4K | 4:2:0 | 720-5 | 434 | 2171 | 5.00 | 2.30 | 2.35 |
| Quadro RTX 6000 plain | 1080p | RGB | original | 237 | 1188 | 5.00 | 4.21 | 4.31 |
| PyTorch | 1080p | RGB | original | 62 | 311 | 5.01 | 16.10 | 18.53 |
| ONNX Runtime | 1080p | RGB | original | 67 | 334 | 5.01 | 15.00 | 15.08 |
| ncnn | 1080p | RGB | original | 51 | 258 | 5.01 | 19.43 | 20.49 |
| ncnn, no Winograd | 1080p | RGB | original | 60 | 299 | 5.01 | 16.76 | 18.23 |
| TensorRT | 1080p | RGB | original | 150 | 752 | 5.00 | 6.65 | 6.69 |
| Radeon 780M | 1080p | 4:4:4 | 360-4 | 346 | 1729 | 5.00 | 2.89 | 4.34 |
| Radeon 780M | 1080p | 4:4:4 | 480-4 | 303 | 1514 | 5.00 | 3.30 | 4.82 |
| Radeon 780M | 1080p | 4:4:4 | 720-4 | 233 | 1165 | 5.00 | 4.29 | 5.66 |
| Radeon 780M | 1080p | 4:4:4 | 720-5 | 152 | 761 | 5.00 | 6.57 | 10.31 |
| Radeon 780M | 1080p | 4:4:4 | 1080-4 | 146 | 733 | 5.00 | 6.83 | 8.27 |
| Radeon 780M | 1080p | 4:4:4 | 1080-5 | 86 | 428 | 5.00 | 11.69 | 20.96 |
| Radeon 780M | 4K | 4:4:4 | 480-4 | 113 | 566 | 5.00 | 8.84 | 19.85 |
| Radeon 780M | 4K | 4:4:4 | 720-5 | 86 | 429 | 5.00 | 11.66 | 13.88 |
| Radeon 780M plain | 1080p | 4:4:4 | 360-4 | 307 | 1535 | 5.00 | 3.26 | 4.54 |
| Radeon 780M plain | 1080p | 4:4:4 | 480-4 | 258 | 1291 | 5.00 | 3.87 | 5.28 |
| Radeon 780M plain | 1080p | 4:4:4 | 720-4 | 174 | 872 | 5.00 | 5.74 | 9.62 |
| Radeon 780M plain | 1080p | 4:4:4 | 720-5 | 121 | 606 | 5.01 | 8.26 | 13.50 |
| Radeon 780M plain | 1080p | 4:4:4 | 1080-4 | 101 | 505 | 5.01 | 9.91 | 17.19 |
| Radeon 780M plain | 1080p | 4:4:4 | 1080-5 | 63 | 316 | 5.01 | 15.85 | 20.05 |
| Radeon 780M plain | 4K | 4:4:4 | 480-4 | 104 | 522 | 5.00 | 9.59 | 11.17 |
| Radeon 780M plain | 4K | 4:4:4 | 720-5 | 72 | 360 | 5.00 | 13.90 | 26.07 |

## Earlier measurements (ms)

These runs recorded individual times without a continuous FPS measurement. Pairs are mean / P99. Level names count all blocks. For example, 0.2.3 wrote `720/4` for `720-5`.

### One new 1080p frame (ms)

From the submission to the end of the wait for the GPU, mean / P99, one frame after the other at full load after warming up. The two frames and the new one are in the memory of the GPU, three full planes with 8 bits (RGB or YUV 4:4:4). As in a video, what was computed for the older frame is kept.
Reading and writing the video and copies between main memory and the GPU are not in it. `build/bench MODEL CLIP --end-to-end 100000 --at-most 5`, for the original weights with `--off all --level 1080-5` ([bench/README.md](../bench/README.md)).

| device | original weights | `1080-5` | `720-5` | `720-4` | `480-4` | `360-4` | commit | date |
|---|---:|---:|---:|---:|---:|---:|---|---|
| Radeon 780M | 15.50 / 17.40 | - | - | - | - | - | 0236357 | 2026-12-30 |
| Tesla V100 | - | 3.01 / 3.03 | 1.92 / 1.94 | 1.46 / 1.48 | 1.28 / 1.30 | 1.08 / 1.09 | c7db151 | 2026-12-28 |
| L40S | - | 0.98 / 0.99 | 0.65 / 0.65 | 0.49 / 0.49 | 0.43 / 0.43 | 0.39 / 0.40 | c7db151 | 2026-12-28 |
| Snapdragon 8 Elite Gen 5 | - | 14.60 / 17.60 | 8.30 / 11.50 | 6.00 / 9.10 | 4.60 / 8.00 | 3.80 / 7.10 | c7db151 | 2026-12-28 |

Systems: 780M in a laptop at 2.7 GHz, Windows, driver 26.12.1 (at 1.4 GHz it needs 1.5 times as long); V100 and L40S Linux, driver 580.196.11; Snapdragon in a OnePlus 15, GPU alone at 1.2 GHz, Android 16.

### Metal and Vulkan on a Mac (ms)

A virtual Mac of GitHub (M1, macOS 26.7.3) with a virtual GPU, 2026-12-30, timed as above: `bench` and `bench_vulkan` in turn (Metal, Vulkan, Vulkan, Metal), 5 s for each level, mean / P99 of the quicker of the two passes. The passes of one engine differ by up to a quarter.
They compare the two engines and say nothing about the speed of a Mac. `gh workflow run metal.yml -f times=true` repeats them.

| 1080p | `1080-5` | `720-5` | `720-4` | `480-4` | `360-4` |
|---|---:|---:|---:|---:|---:|
| Metal | 27.70 / 28.60 | 14.80 / 15.60 | 10.50 / 11.60 | 8.80 / 10.30 | 7.40 / 11.70 |
| Vulkan, MoltenVK 1.4.2 | 30.30 / 31.20 | 15.20 / 16.30 | 10.20 / 13.60 | 6.40 / 8.30 | 5.30 / 6.90 |

### Beside other engines (ms)

Original weights at 1080p on a Radeon 780M under Windows, beside 15.5 ms with rife.cpp:

| engine | mean / P99 | version | date |
|---|---:|---|---|
| ncnn | 115.10 / 143.10 | 20261020, Vulkan, its default settings | 2026-12-30 |
| ncnn, no Winograd | 92.50 / 123.30 | the same with `use_winograd_convolution` off | 2026-12-30 |

### Beside Frelio at 1080p, 24 to 60 frames per second (ms)

Time per source frame on an RTX PRO 6000 Blackwell Server Edition under Linux, 8-bit 4:2:0. Both engines make two new frames, at 0.4 and 0.8. They use different models. At `quality` rife.cpp runs the network once for both frames.

| engine | model | GPU | whole call | where the frames go in the whole call | date |
|---|---|---:|---:|---|---|
| Frelio 0.5.0, CUDA (libaji 0bfa0d8) | RIFE 4.25 | 2.96 | 3.31 | Source from the computer's memory, new frames stay on the card for Frelio's renderer | 2026-12-30 |
| rife.cpp 42eebae, Vulkan | RIFE 4.25 lite enhanced (20261223), `quality` (720-5) | 0.60 | 1.62 | Computer's memory in and out | 2026-12-30 |

For GPU time the frames stayed on the card in both cases. Other programs were using the card. Only undisturbed frames count in the means (times within 5% of the first percentile). For Frelio we timed the two new frames separately and added the times.

At 4K, after Frelio's scaler, with the same card and the same two new frames. Mean / P99 of two runs of 15 s each. rife.cpp's GPU time includes moving the frames to and from the computer's memory. The machine was busy and now and then held back programs for some 10 ms, which shows in the P99 of rife.cpp.

| engine | model | GPU | whole call | where the frames go in the whole call | date |
|---|---|---:|---:|---|---|
| Frelio 0.5.0, CUDA (libaji 0bfa0d8) | RIFE 4.25 | 8.70 / 8.80 | 8.80 / 8.90 | They stay on the card | 2027-01-01 |
| Frelio 0.5.0, CUDA (libaji 0bfa0d8) | RIFE 4.25 | 8.70 / 8.80 | 11.80 / 12.80 | Computer's memory in and out | 2027-01-01 |
| rife.cpp 0.2.3, Vulkan | RIFE 4.25 lite enhanced (20261223), `quality` (1080-4) | 1.80 / 1.80 | 4.80 / 18.10 | Computer's memory in and out | 2027-01-01 |

### In use (ms)

| what | device | mean / P99 | commit | date |
|---|---|---:|---|---|
| 4K, `720-4`, timed as the 1080p frames above | Radeon 780M | 9.40 / 11.50 | c7db151 | 2026-12-28 |
| Python, tensors that stay on the GPU, 1080p RGB, `quality`, one call after the other | Quadro RTX 6000 | 1.87 / 2.11 | fa85107 | 2026-12-30 |
| Python, arrays in main memory, 8 bits, `quality`, three calls at a time | Quadro RTX 6000 | 2.10 | 0.2.1 | 2026-12-29 |
| the same, one call after the other | Quadro RTX 6000 | 3.80 | 0.2.1 | 2026-12-29 |
| Python, arrays in main memory, float32, `quality`, three calls at a time | Quadro RTX 6000 | 4.50 | 0.2.1 | 2026-12-29 |
| the same, one call after the other | Quadro RTX 6000 | 6.10 | 0.2.1 | 2026-12-29 |
| node for ComfyUI, float32, `quality` | Quadro RTX 6000 | 10.30 | 0.2.1 | 2026-12-29 |
| Python, arrays in main memory, 8 bits, `quality`, three calls at a time | Radeon 780M | 8.20 | 0.2.1 | 2026-12-29 |
| the same, float32 | Radeon 780M | 11.20 | 0.2.1 | 2026-12-29 |
| mpv-lazy 20260510, 1080p, decoding included, `balanced` | Radeon 780M | 5.00 | 47d3377 | 2026-12-29 |
| the same, `quality` | Radeon 780M | 7.10 | 47d3377 | 2026-12-29 |
| the same, its own `MEMC_RIFE_DML` with RIFE 4.6 | Radeon 780M | 165.50 | 20260510 | 2026-12-29 |
| VapourSynth, 1080p with conversion of colours and transfers, `quality` | Quadro RTX 6000 | 1.80 | 0.2.1 | 2026-12-30 |
| the same, original weights | Quadro RTX 6000 | 3.00 | 0.2.1 | 2026-12-30 |
| the same, original weights, TensorRT (vs-mlrt 15.13) | Quadro RTX 6000 | 14.00 | v15.13 | 2026-12-30 |
| VapourSynth, 24 to 60 frames per second, 1080p with conversion of colours and transfers, `realtime=0.7` | Quadro RTX 6000 | 1.45 / 4.35 | 0.2.3 | 2027-01-01 |
| the same, original weights, `full-5` | Quadro RTX 6000 | 2.05 / 5.41 | 0.2.3 | 2027-01-01 |
| the same, original weights, TensorRT (vs-mlrt 15.16, two streams) | Quadro RTX 6000 | 13.61 / 18.21 | 10.13 | 2027-01-01 |
| VapourSynth, 24 to 60 frames per second, 4K with conversion of colours and transfers, `realtime=0.7` | Quadro RTX 6000 | 3.30 / 9.33 | 0.2.3 | 2027-01-01 |
| the same, original weights, `full-5` | Quadro RTX 6000 | 5.69 / 12.96 | 0.2.3 | 2027-01-01 |
| the same, original weights, TensorRT (vs-mlrt 15.16, two streams) | Quadro RTX 6000 | 101.17 / 349.83 | 10.13 | 2027-01-01 |
| Android, GPU and NPU, 1080p, `720-5`, shared memory, `bench --seconds 5`, default `event` | OnePlus 15 | 4.54 / 4.86 | b86146a-dirty | 2027-01-01 |
| the same, `--npu-wait semaphore` | OnePlus 15 | 6.72 / 7.24 | b86146a-dirty | 2027-01-01 |
| Android, GPU and NPU, 1080p, `360-4`, shared memory, `bench --seconds 5`, default `event` | OnePlus 15 | 2.26 / 2.66 | b86146a-dirty | 2027-01-01 |
| the same, `--npu-wait semaphore` | OnePlus 15 | 3.36 / 3.78 | b86146a-dirty | 2027-01-01 |
| Android, GPU alone, 1080p, `quality`, one after the other, `bench --seconds 5` | OnePlus 15 | 7.64 / 10.90 | e25fe57 | 2026-12-30 |
| Android library, 1080p, `quality` | Galaxy Tab S10+ | 13.70 / 15.10 | 0.2.1 | 2026-12-28 |
| the same | Lenovo Tab P12 | 89.70 / 91.60 | 0.2.1 | 2026-12-29 |
| Android library on the processor, one new picture between two bitmaps of 1024 x 576, `smooth` (`360-4`) | OnePlus 15 | 22.00 / 23.90 | after 0.2.3 | 2026-12-31 |
| the same, `balanced` (`720-4`) | OnePlus 15 | 33.60 / 37.10 | after 0.2.3 | 2026-12-31 |
| the same, `quality` (`720-5`) | OnePlus 15 | 57.90 / 60.00 | after 0.2.3 | 2026-12-31 |

### WebGPU

| engine | video | GPU ms | date |
|---|---|---:|---|
| Chrome 159 on Quadro RTX 6000, original weights | 1080p | 4.38 | 2026-12-30 |

### CPU playback intervals

ms per source frame of a film in 1080p with its two new frames, as from 24 to 60 frames per second, which leaves 41.7. Xeon Gold 5218 (2019, 2.3 GHz, up to 3.9), 200 frames after 20 to warm up, 2026-12-27. The process may use so
many cores, and of 4 and more it leaves one free.

| `level` | cores | mean | P90 | P95 | P99 | most |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `360-4` | 1 | 107.00 | 110.30 | 114.80 | 149.00 | 151.60 |
|  | 4 | 39.10 | 41.90 | 43.00 | 45.50 | 51.30 |
|  | 8 | 19.50 | 20.50 | 21.10 | 25.40 | 27.80 |
| `480-4` | 1 | 126.30 | 131.00 | 134.40 | 140.30 | 156.10 |
|  | 4 | 46.70 | 49.50 | 50.10 | 55.90 | 61.80 |
|  | 5 | 36.30 | 38.60 | 39.60 | 44.10 | 51.80 |
|  | 8 | 23.20 | 24.20 | 25.20 | 27.10 | 30.80 |
| `720-4` | 8 | 31.80 | 33.20 | 33.70 | 38.20 | 41.50 |
| `720-5` | 8 | 55.90 | 59.10 | 60.60 | 64.80 | 66.50 |

On ARM, Neoverse-N1 (2019), measured alike with a clip of Tears of Steel, 2026-12-28:

| `level` | cores | mean | P90 | P95 | P99 | most |
|---|---:|---:|---:|---:|---:|---:|
| `360-4` | 2 | 107.30 | 110.10 | 110.50 | 111.20 | 111.80 |
| `480-4` | 2 | 124.30 | 127.00 | 128.30 | 130.00 | 132.90 |

Where the motion is so fast that every new frame needs a run of its own, a frame of the film takes 215 to 280 ms there with `480-4`, in place of about 130.

## Frames in the memory of the GPU (ms)

One new frame at the level `balanced` with Vulkan, from the call to its return, mean / P99, for programs that hand over their pictures ([shared_memory.md](shared_memory.md)). 2026-12-30, the commit that brought the table.

| GPU | video | in the computer's memory | shared, no copy | copied inside of the GPU |
|---|---|---|---|---|
| Quadro RTX 6000, Linux; the copy is of CUDA addresses, 4:2:0 in three planes there | 1080p BGRA8 | 3.96 / 4.96 | 1.84 / 2.19 | 2.20 / 2.49 |
| | 1080p 4:2:0 | 3.34 / 3.73 | 1.64 / 2.11 | 1.95 / 2.39 |
| | 4K BGRA8 | 11.17 / 11.68 | 3.24 / 3.69 | 3.66 / 3.89 |
| | 4K 4:2:0 | 6.93 / 7.56 | 2.55 / 2.82 | 3.00 / 3.44 |
| Radeon 780M, Windows, Direct3D 11; the copy is of a slice of an array without flags | 1080p BGRA8 | 8.08 / 9.93 | 5.33 / 6.47 | 6.27 / 10.69 |
| | 1080p NV12 | 4.59 / 6.02 | 4.09 / 5.70 | 4.85 / 9.16 |
| | 4K NV12 | 11.20 / 12.76 | 8.14 / 10.52 | 9.06 / 10.95 |

The first column has the pictures in the computer's memory from the start. A program that has them in video memory also has to read them back and to upload the result, which is not counted here.

## First start (s)

From opening the library to the first new 1080p frame. The driver compiles the kernels once for every GPU, driver and kind of video.

| device, level | empty cache | later | version | date |
|---|---:|---:|---|---|
| Quadro RTX 6000, Linux, `1080-5` | 0.90 | 0.40 | 0.2.1 | 2026-12-29 |
| OnePlus 15, `1080-5` | 2.30 | 0.20 | 0.2.1 | 2026-12-29 |

## Memory (MB)

| what | value | version | date |
|---|---:|---|---|
| Android library, pictures of 1024 x 576, the whole process | 200 | 0.2.1 | 2026-12-29 |
| the same, on the processor | 380 | after 0.2.3 | 2026-12-31 |

## Power (W)

Playback from 24 to 60 at 1080p or 4K. Extra power is the difference from the same setup without interpolation. The RIFE Kit player test recorded only the total.

| what | extra | whole phone | commit | date |
|---|---:|---:|---|---|
| OnePlus 15, 1080p, `360-4`, GPU and NPU | 0.9 | 1.5 | 0427f846 | 2027-01-01 |
| OnePlus 15, 1080p, `720-5`, GPU and NPU | 1.4 | 2.0 | 0427f846 | 2027-01-01 |
| OnePlus 15, RIFE Kit's player, 1080p from 24 to 60, `720-5`, GPU and DSP, on battery | - | 2.0 | 048cbdb | 2026-12-29 |

OnePlus 15, 8-bit 4:2:0, on battery with a lit black screen. Two 30 s samples per level after 15 s of warm-up, no decoding or display. We calibrated current against the charge counter and subtracted idle power. No late frames in 2,160 source intervals per level.

| Arc 140V, video and level | extra | whole processor package | commit | date |
|---|---:|---:|---|---|
| 1080p `360-4` | 1.9 | 5.8 | 2606a412 | 2027-01-01 |
| 1080p `480-4` | 2.1 | 5.9 | 2606a412 | 2027-01-01 |
| 1080p `720-4` | 1.8 | 5.7 | 2606a412 | 2027-01-01 |
| 1080p `720-5` | 2.6 | 6.4 | 2606a412 | 2027-01-01 |
| 1080p `1080-4` | 2.0 | 6.7 | 2606a412 | 2027-01-01 |
| 1080p `1080-5` | 3.6 | 8.7 | 2606a412 | 2027-01-01 |
| 4K `480-4` | 4.5 | 11.5 | 2606a412 | 2027-01-01 |
| 4K `720-5` | 6.1 | 13.1 | 2606a412 | 2027-01-01 |

Arc 140V, same kernels in 0c69dff9. Intel package energy counter, paired 20 s runs after 5 s of warm-up. Both decode NV12 and copy 60 outputs per second to memory without display. The 4K clip is upscaled. With one source frame of buffering all 9,600 outputs met their deadlines. At 4K `720-5` one pair took longer than a source interval.

Interpolation alone at the pace of a player: 1080p, 24 to 60 frames per second, 48 new frames a second, conversion of colours and transfers included, nothing late. Board power of a Quadro RTX 6000 under Linux from its own energy counter, 30 s after 15 s, mean of two rounds that differ by 2 W at most. Without decoding and drawing, which a player adds to both.

"Extra" is what interpolation adds to the card that only holds the film (30 W).

| VapourSynth, 24 to 60 frames per second, 1080p | extra | whole card | version | date |
|---|---:|---:|---|---|
| rife.cpp, `realtime=0.7` | 8.5 | 39.0 | 0.2.3 | 2027-01-01 |
| rife.cpp, original weights, `full-5` | 14.0 | 44.0 | 0.2.3 | 2027-01-01 |
| TensorRT (vs-mlrt 15.16, two streams), original weights | 181.0 | 211.0 | 10.13 | 2027-01-01 |
