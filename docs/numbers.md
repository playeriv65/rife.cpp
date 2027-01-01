# Numbers

The one place for every size, time and power that we tell others. READMEs, release notes, the site and texts for other projects take their figures from here; `tests/test_numbers.py` fails where one of them has another.
A new measurement replaces its row. There is one value for one thing and no history: older ones are in git.

The model is `rife-4.25-lite-enhanced-20261223.gguf` unless a row says "original weights" (RIFE 4.25 lite by hzwer, `rife-4.25-lite`). A level is the most lines that the network sees and how many of its blocks run ([levels.md](levels.md)): `quality` is `720-5`, `balanced` `720-4`, `smooth` `360-4`.
At full speed, FPS counts finished new frames divided by the wall time from the start of the first frame to completion of the last, including gaps between calls. P99 is in milliseconds. 99% of calls finish within that time.
For playback we measure the extra watts used by interpolation at the requested pace, with no late outputs.

## Sizes (MB)

1 MB is 1,000,000 bytes. `gh workflow run release.yml` builds the files and prints the packages; it publishes nothing unless `draft` is set. Sizes of RIFE Kit: [its docs](https://github.com/playeriv65/rife-kit/blob/main/docs/numbers.md).

Local 0.2.4 packages, 2027-01-01, built with Zig 0.17.1 and stripped. Windows here uses MinGW. The release workflow uses MSVC or ClangCL on Windows.

| engine | Windows x64 | Windows ARM64 | Linux x64 | Linux ARM64 |
|---|---:|---:|---:|---:|
| engine: `rife.dll`, `librife.so` | 2.6 | 2.4 | 2.2 | 2.1 |
| engine for CUDA | 3.2 | - | 2.8 | - |
| program `rife` with the engine in it | 4.3 | 3.8 | 3.7 | 3.3 |
| plugin for VapourSynth with the engine in it | 2.7 | - | 2.2 | 2.2 |
| download: program, with model | 12.8 | 12.6 | 12.5 | 12.4 |
| download: library, without model | 1.6 | 1.5 | 1.4 | 1.3 |
| download: CUDA engine | 2.0 | - | 1.8 | - |
| download: Python package, with model | 13.9 | 11.9 | 13.6 | 11.8 |
| download: plugin, with model | 12.0 | - | 11.8 | 11.8 |

| other files | size | commit | date |
|---|---:|---|---|
| model RIFE 4.25 lite enhanced | 11.2 | | 2026-12-23 |
| model RIFE 4.25 lite, original weights | 11.3 | | 2026-12-30 |
| Android arm64, download: program and C library, with the program for the NPU, without a model | 3.9 | 0.2.4 | 2027-01-01 |
| Android: what the library for apps adds to an APK for arm64, compressed, without a model | 0.9 | after 0.2.3 | 2026-12-31 |
| Android: the same to an APK for all three | 2.5 | after 0.2.3 | 2026-12-31 |
| macOS: `librife.dylib` with Metal | 1.4 | c8f13a7 | 2026-12-30 |
| macOS: program `rife` with Metal | 2.9 | c8f13a7 | 2026-12-30 |
| macOS: `librife-vulkan.dylib`, a file of its own that others can leave out | 1.7 | c8f13a7 | 2026-12-30 |

## Full speed (FPS)

One new frame at a time, halfway between two pictures already on the GPU. The older picture’s features are reused. The timed interval excludes transfers, video decoding, video encoding and display. After five seconds of warm-up we time at least five seconds and at least 240 frames. We check the pictures outside the timed interval. FPS is rounded to three significant digits.

2027-01-01, rife.cpp at 0c69dff9 with the new `bench --fps` timer. The enhanced model uses 8-bit 4:4:4. rife.cpp uses Vulkan unless marked CUDA. Arc 140V on Windows 11, driver 32.0.101.9033, uses 8×16×16 matrix steps unless marked plain. Quadro RTX 6000 on Linux, driver 550.120. OnePlus 15 uses Adreno 840 and Hexagon v81 with direct shared memory and the default event wait. The test selects levels directly, including levels outside the playback presets.

The rows marked `original` use the same 1080p RGB pair and original RIFE 4.25 lite weights on the Quadro. rife.cpp uses `1080-5` with `--off all`. All engines use fp16. We tested ncnn 20261020 on Vulkan with and without Winograd, PyTorch 2.13 with `--fp16`, ONNX Runtime 1.29 with CUDA and TensorRT 10.13.

| device | video | level | FPS | frames | seconds | mean ms | P99 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Arc 140V | 1080p | 360-4 | 454 | 2268 | 5.000914 | 2.204797 | 2.3937 |
| Arc 140V | 1080p | 480-4 | 381 | 1906 | 5.000550 | 2.623392 | 2.7558 |
| Arc 140V | 1080p | 720-4 | 293 | 1464 | 5.001769 | 3.416294 | 3.5532 |
| Arc 140V | 1080p | 720-5 | 215 | 1074 | 5.003612 | 4.658599 | 4.8006 |
| Arc 140V | 1080p | 1080-4 | 178 | 891 | 5.000627 | 5.612213 | 6.1988 |
| Arc 140V | 1080p | 1080-5 | 114 | 570 | 5.004967 | 8.7804 | 9.4074 |
| Arc 140V | 4K | 480-4 | 207 | 1037 | 5.003322 | 4.824585 | 5.1075 |
| Arc 140V | 4K | 720-5 | 141 | 704 | 5.000948 | 7.103376 | 7.5656 |
| Arc 140V plain | 1080p | 360-4 | 313 | 1565 | 5.001578 | 3.195699 | 4.3363 |
| Arc 140V plain | 1080p | 480-4 | 251 | 1257 | 5.000420 | 3.977773 | 5.3328 |
| Arc 140V plain | 1080p | 720-4 | 151 | 757 | 5.000674 | 6.605581 | 8.5863 |
| Arc 140V plain | 1080p | 720-5 | 115 | 575 | 5.001522 | 8.697997 | 10.9356 |
| Arc 140V plain | 1080p | 1080-4 | 86.0 | 431 | 5.010685 | 11.625375 | 13.8222 |
| Arc 140V plain | 1080p | 1080-5 | 68.8 | 345 | 5.012266 | 14.528034 | 16.4749 |
| Arc 140V plain | 4K | 480-4 | 159 | 795 | 5.004335 | 6.294583 | 6.8261 |
| Arc 140V plain | 4K | 720-5 | 92.7 | 464 | 5.003782 | 10.783772 | 11.5837 |
| Snapdragon 8 Elite Gen 5 | 1080p | 360-4 | 339 | 1695 | 5.002493 | 2.950948 | 3.32073 |
| Snapdragon 8 Elite Gen 5 | 1080p | 480-4 | 301 | 1504 | 5.000341 | 3.324345 | 3.708646 |
| Snapdragon 8 Elite Gen 5 | 1080p | 720-4 | 242 | 1208 | 5.000489 | 4.139122 | 4.501927 |
| Snapdragon 8 Elite Gen 5 | 1080p | 720-5 | 181 | 905 | 5.003575 | 5.528455 | 5.699479 |
| Snapdragon 8 Elite Gen 5 | 1080p | 1080-4 | 171 | 854 | 5.004987 | 5.860284 | 6.250989 |
| Snapdragon 8 Elite Gen 5 | 1080p | 1080-5 | 123 | 616 | 5.003252 | 8.121956 | 8.495156 |
| Snapdragon 8 Elite Gen 5 | 4K | 480-4 | 119 | 596 | 5.005069 | 8.397335 | 8.720886 |
| Snapdragon 8 Elite Gen 5 | 4K | 720-5 | 96.9 | 485 | 5.003893 | 10.316866 | 10.570208 |
| Quadro RTX 6000 | 1080p | 360-4 | 855 | 4276 | 5.000090 | 1.169131 | 1.342523 |
| Quadro RTX 6000 | 1080p | 480-4 | 774 | 3872 | 5.000941 | 1.291336 | 1.518358 |
| Quadro RTX 6000 | 1080p | 720-4 | 704 | 3522 | 5.000808 | 1.419624 | 1.748006 |
| Quadro RTX 6000 | 1080p | 720-5 | 568 | 2843 | 5.001544 | 1.75898 | 2.096977 |
| Quadro RTX 6000 | 1080p | 1080-4 | 526 | 2630 | 5.001784 | 1.901449 | 1.986281 |
| Quadro RTX 6000 | 1080p | 1080-5 | 413 | 2064 | 5.002008 | 2.423113 | 2.53139 |
| Quadro RTX 6000 | 4K | 480-4 | 446 | 2231 | 5.000810 | 2.241244 | 2.582156 |
| Quadro RTX 6000 | 4K | 720-5 | 382 | 1910 | 5.002043 | 2.618651 | 2.965602 |
| Quadro RTX 6000 | 1080p | original | 386 | 1929 | 5.001923 | 2.592833 | 2.947812 |
| Quadro RTX 6000 CUDA | 1080p | 360-4 | 1330 | 6654 | 5.000240 | 0.751215 | 0.799137 |
| Quadro RTX 6000 CUDA | 1080p | 480-4 | 1200 | 5997 | 5.000085 | 0.833541 | 0.892092 |
| Quadro RTX 6000 CUDA | 1080p | 720-4 | 1050 | 5237 | 5.000396 | 0.954584 | 1.046082 |
| Quadro RTX 6000 CUDA | 1080p | 720-5 | 794 | 3968 | 5.000420 | 1.259953 | 1.316314 |
| Quadro RTX 6000 CUDA | 1080p | 1080-4 | 756 | 3780 | 5.000655 | 1.322709 | 1.361268 |
| Quadro RTX 6000 CUDA | 1080p | 1080-5 | 510 | 2550 | 5.000809 | 1.960859 | 2.062764 |
| Quadro RTX 6000 CUDA | 4K | 480-4 | 590 | 2952 | 5.001532 | 1.694023 | 1.828045 |
| Quadro RTX 6000 CUDA | 4K | 720-5 | 443 | 2215 | 5.000756 | 2.257268 | 2.390462 |
| Quadro RTX 6000 CUDA | 1080p | original | 414 | 2072 | 5.001837 | 2.413595 | 2.498474 |
| Quadro RTX 6000 plain | 1080p | 360-4 | 711 | 3554 | 5.000543 | 1.406779 | 1.62683 |
| Quadro RTX 6000 plain | 1080p | 480-4 | 668 | 3341 | 5.000091 | 1.496338 | 1.841984 |
| Quadro RTX 6000 plain | 1080p | 720-4 | 504 | 2522 | 5.000385 | 1.982317 | 2.020055 |
| Quadro RTX 6000 plain | 1080p | 720-5 | 408 | 2039 | 5.000542 | 2.452074 | 2.513221 |
| Quadro RTX 6000 plain | 1080p | 1080-4 | 352 | 1760 | 5.001222 | 2.84119 | 3.006956 |
| Quadro RTX 6000 plain | 1080p | 1080-5 | 246 | 1230 | 5.001698 | 4.065765 | 4.200445 |
| Quadro RTX 6000 plain | 4K | 480-4 | 365 | 1827 | 5.000150 | 2.736237 | 2.883225 |
| Quadro RTX 6000 plain | 4K | 720-5 | 277 | 1387 | 5.001561 | 3.605413 | 3.803649 |
| Quadro RTX 6000 plain | 1080p | original | 206 | 1032 | 5.003072 | 4.847242 | 5.226712 |
| PyTorch | 1080p | original | 61.7 | 309 | 5.009795 | 16.2105 | 16.2692 |
| ONNX Runtime | 1080p | original | 66.7 | 334 | 5.009138 | 14.9957 | 15.0849 |
| ncnn | 1080p | original | 51.5 | 258 | 5.012322 | 19.4272 | 20.4943 |
| ncnn, no Winograd | 1080p | original | 59.7 | 299 | 5.011903 | 16.7619 | 18.2262 |
| TensorRT | 1080p | original | 150 | 752 | 5.003877 | 6.6528 | 6.6925 |

## Earlier measurements (ms)

These runs recorded individual times without a continuous FPS measurement. Pairs are mean / P99. Level names count all blocks. For example, 0.2.3 wrote `720/4` for `720-5`.

### One new 1080p frame (ms)

From the submission to the end of the wait for the GPU, mean / P99, one frame after the other at full load after warming up. The two frames and the new one are in the memory of the GPU, three full planes with 8 bits (RGB or YUV 4:4:4). As in a video, what was computed for the older frame is kept.
Reading and writing the video and copies between main memory and the GPU are not in it. `build/bench MODEL CLIP --end-to-end 100000 --at-most 5`, for the original weights with `--off all --level 1080-5` ([bench/README.md](../bench/README.md)).

| device | original weights | `1080-5` | `720-5` | `720-4` | `480-4` | `360-4` | commit | date |
|---|---:|---:|---:|---:|---:|---:|---|---|
| Radeon 780M | 15.5 / 17.4 | 11.1 / 12.7 | 6.2 / 8.0 | 3.9 / 5.2 | 2.9 / 3.2 | 2.6 / 5.0 | c7db151, original weights 0236357 | 2026-12-28, 2026-12-30 |
| Tesla V100 | - | 3.01 / 3.03 | 1.92 / 1.94 | 1.46 / 1.48 | 1.28 / 1.30 | 1.08 / 1.09 | c7db151 | 2026-12-28 |
| L40S | - | 0.98 / 0.99 | 0.65 / 0.65 | 0.49 / 0.49 | 0.43 / 0.43 | 0.39 / 0.40 | c7db151 | 2026-12-28 |
| Snapdragon 8 Elite Gen 5 | - | 14.6 / 17.6 | 8.3 / 11.5 | 6.0 / 9.1 | 4.6 / 8.0 | 3.8 / 7.1 | c7db151 | 2026-12-28 |

Systems: 780M in a laptop at 2.7 GHz, Windows, driver 26.12.1 (at 1.4 GHz it needs 1.5 times as long); V100 and L40S Linux, driver 580.196.11; Snapdragon in a OnePlus 15, GPU alone at 1.2 GHz, Android 16.

### Metal and Vulkan on a Mac (ms)

A virtual Mac of GitHub (M1, macOS 26.7.3) with a virtual GPU, 2026-12-30, timed as above: `bench` and `bench_vulkan` in turn (Metal, Vulkan, Vulkan, Metal), 5 s for each level, mean / P99 of the quicker of the two passes. The passes of one engine differ by up to a quarter.
They compare the two engines and say nothing about the speed of a Mac. `gh workflow run metal.yml -f times=true` repeats them.

| 1080p | `1080-5` | `720-5` | `720-4` | `480-4` | `360-4` |
|---|---:|---:|---:|---:|---:|
| Metal | 27.7 / 28.6 | 14.8 / 15.6 | 10.5 / 11.6 | 8.8 / 10.3 | 7.4 / 11.7 |
| Vulkan, MoltenVK 1.4.2 | 30.3 / 31.2 | 15.2 / 16.3 | 10.2 / 13.6 | 6.4 / 8.3 | 5.3 / 6.9 |

### Beside other engines (ms)

Original weights at 1080p on a Radeon 780M under Windows, beside 15.5 ms with rife.cpp:

| engine | mean / P99 | version | date |
|---|---:|---|---|
| ncnn | 115.1 / 143.1 | 20261020, Vulkan, its default settings | 2026-12-30 |
| ncnn, no Winograd | 92.5 / 123.3 | the same with `use_winograd_convolution` off | 2026-12-30 |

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
| Frelio 0.5.0, CUDA (libaji 0bfa0d8) | RIFE 4.25 | 8.7 / 8.8 | 8.8 / 8.9 | They stay on the card | 2027-01-01 |
| Frelio 0.5.0, CUDA (libaji 0bfa0d8) | RIFE 4.25 | 8.7 / 8.8 | 11.8 / 12.8 | Computer's memory in and out | 2027-01-01 |
| rife.cpp 0.2.3, Vulkan | RIFE 4.25 lite enhanced (20261223), `quality` (1080-4) | 1.8 / 1.8 | 4.8 / 18.1 | Computer's memory in and out | 2027-01-01 |

### In use (ms)

| what | device | mean / P99 | commit | date |
|---|---|---:|---|---|
| 4K, `720-4`, timed as the 1080p frames above | Radeon 780M | 9.4 / 11.5 | c7db151 | 2026-12-28 |
| Python, tensors that stay on the GPU, 1080p RGB, `quality`, one call after the other | Quadro RTX 6000 | 1.87 / 2.11 | fa85107 | 2026-12-30 |
| Python, arrays in main memory, 8 bits, `quality`, three calls at a time | Quadro RTX 6000 | 2.1 | 0.2.1 | 2026-12-29 |
| the same, one call after the other | Quadro RTX 6000 | 3.8 | 0.2.1 | 2026-12-29 |
| Python, arrays in main memory, float32, `quality`, three calls at a time | Quadro RTX 6000 | 4.5 | 0.2.1 | 2026-12-29 |
| the same, one call after the other | Quadro RTX 6000 | 6.1 | 0.2.1 | 2026-12-29 |
| node for ComfyUI, float32, `quality` | Quadro RTX 6000 | 10.3 | 0.2.1 | 2026-12-29 |
| Python, arrays in main memory, 8 bits, `quality`, three calls at a time | Radeon 780M | 8.2 | 0.2.1 | 2026-12-29 |
| the same, float32 | Radeon 780M | 11.2 | 0.2.1 | 2026-12-29 |
| mpv-lazy 20260510, 1080p, decoding included, `balanced` | Radeon 780M | 5.0 | 47d3377 | 2026-12-29 |
| the same, `quality` | Radeon 780M | 7.1 | 47d3377 | 2026-12-29 |
| the same, its own `MEMC_RIFE_DML` with RIFE 4.6 | Radeon 780M | 165.5 | 20260510 | 2026-12-29 |
| VapourSynth, 1080p with conversion of colours and transfers, `quality` | Quadro RTX 6000 | 1.8 | 0.2.1 | 2026-12-30 |
| the same, original weights | Quadro RTX 6000 | 3.0 | 0.2.1 | 2026-12-30 |
| the same, original weights, TensorRT (vs-mlrt 15.13) | Quadro RTX 6000 | 14.0 | v15.13 | 2026-12-30 |
| VapourSynth, 24 to 60 frames per second, 1080p with conversion of colours and transfers, `realtime=0.7` | Quadro RTX 6000 | 1.45 / 4.35 | 0.2.3 | 2027-01-01 |
| the same, original weights, `full-5` | Quadro RTX 6000 | 2.05 / 5.41 | 0.2.3 | 2027-01-01 |
| the same, original weights, TensorRT (vs-mlrt 15.16, two streams) | Quadro RTX 6000 | 13.61 / 18.21 | 10.13 | 2027-01-01 |
| VapourSynth, 24 to 60 frames per second, 4K with conversion of colours and transfers, `realtime=0.7` | Quadro RTX 6000 | 3.30 / 9.33 | 0.2.3 | 2027-01-01 |
| the same, original weights, `full-5` | Quadro RTX 6000 | 5.69 / 12.96 | 0.2.3 | 2027-01-01 |
| the same, original weights, TensorRT (vs-mlrt 15.16, two streams) | Quadro RTX 6000 | 101.17 / 349.83 | 10.13 | 2027-01-01 |
| Android, GPU and NPU, 1080p, `720-5`, shared memory, `bench --seconds 5`, default `event` | OnePlus 15 | 4.536 / 4.864 | b86146a-dirty | 2027-01-01 |
| the same, `--npu-wait semaphore` | OnePlus 15 | 6.723 / 7.244 | b86146a-dirty | 2027-01-01 |
| Android, GPU and NPU, 1080p, `360-4`, shared memory, `bench --seconds 5`, default `event` | OnePlus 15 | 2.258 / 2.662 | b86146a-dirty | 2027-01-01 |
| the same, `--npu-wait semaphore` | OnePlus 15 | 3.356 / 3.784 | b86146a-dirty | 2027-01-01 |
| Android, GPU alone, 1080p, `quality`, one after the other, `bench --seconds 5` | OnePlus 15 | 7.64 / 10.9 | e25fe57 | 2026-12-30 |
| Android library, 1080p, `quality` | Galaxy Tab S10+ | 13.7 / 15.1 | 0.2.1 | 2026-12-28 |
| the same | Lenovo Tab P12 | 89.7 / 91.6 | 0.2.1 | 2026-12-29 |
| Android library on the processor, one new picture between two bitmaps of 1024 x 576, `smooth` (`360-4`) | OnePlus 15 | 22.0 / 23.9 | after 0.2.3 | 2026-12-31 |
| the same, `balanced` (`720-4`) | OnePlus 15 | 33.6 / 37.1 | after 0.2.3 | 2026-12-31 |
| the same, `quality` (`720-5`) | OnePlus 15 | 57.9 / 60.0 | after 0.2.3 | 2026-12-31 |

### WebGPU

| engine | video | GPU ms | date |
|---|---|---:|---|
| Chrome 159 on Quadro RTX 6000, original weights | 1080p | 4.38 | 2026-12-30 |

### CPU playback intervals

ms per source frame of a film in 1080p with its two new frames, as from 24 to 60 frames per second, which leaves 41.7. Xeon Gold 5218 (2019, 2.3 GHz, up to 3.9), 200 frames after 20 to warm up, 2026-12-27. The process may use so
many cores, and of 4 and more it leaves one free.

| `level` | cores | mean | P90 | P95 | P99 | most |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `360-4` | 1 | 107.0 | 110.3 | 114.8 | 149.0 | 151.6 |
|  | 4 | 39.1 | 41.9 | 43.0 | 45.5 | 51.3 |
|  | 8 | 19.5 | 20.5 | 21.1 | 25.4 | 27.8 |
| `480-4` | 1 | 126.3 | 131.0 | 134.4 | 140.3 | 156.1 |
|  | 4 | 46.7 | 49.5 | 50.1 | 55.9 | 61.8 |
|  | 5 | 36.3 | 38.6 | 39.6 | 44.1 | 51.8 |
|  | 8 | 23.2 | 24.2 | 25.2 | 27.1 | 30.8 |
| `720-4` | 8 | 31.8 | 33.2 | 33.7 | 38.2 | 41.5 |
| `720-5` | 8 | 55.9 | 59.1 | 60.6 | 64.8 | 66.5 |

On ARM, Neoverse-N1 (2019), measured alike with a clip of Tears of Steel, 2026-12-28:

| `level` | cores | mean | P90 | P95 | P99 | most |
|---|---:|---:|---:|---:|---:|---:|
| `360-4` | 2 | 107.3 | 110.1 | 110.5 | 111.2 | 111.8 |
| `480-4` | 2 | 124.3 | 127.0 | 128.3 | 130.0 | 132.9 |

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
| Quadro RTX 6000, Linux, `1080-5` | 0.9 | 0.4 | 0.2.1 | 2026-12-29 |
| OnePlus 15, `1080-5` | 2.3 | 0.2 | 0.2.1 | 2026-12-29 |

## Memory (MB)

| what | value | version | date |
|---|---:|---|---|
| Android library, pictures of 1024 x 576, the whole process | 200 | 0.2.1 | 2026-12-29 |
| the same, on the processor | 380 | after 0.2.3 | 2026-12-31 |

## Power (W)

Playback from 24 to 60 at 1080p or 4K. Extra power is the difference from the same setup without interpolation. The RIFE Kit player test recorded only the total.

| what | extra | whole phone | commit | date |
|---|---:|---:|---|---|
| OnePlus 15, 1080p, `360-4`, GPU and NPU | 0.924 | 1.51 | 0427f846 | 2027-01-01 |
| OnePlus 15, 1080p, `720-5`, GPU and NPU | 1.397 | 2.00 | 0427f846 | 2027-01-01 |
| OnePlus 15, RIFE Kit's player, 1080p from 24 to 60, `720-5`, GPU and DSP, on battery | - | 2.0 | 048cbdb | 2026-12-29 |

OnePlus 15, 8-bit 4:2:0, on battery with a lit black screen. Two 30 s samples per level after 15 s of warm-up, no decoding or display. We calibrated current against the charge counter and subtracted idle power. No late frames in 2,160 source intervals per level.

| Arc 140V, video and level | extra | whole processor package | commit | date |
|---|---:|---:|---|---|
| 1080p `360-4` | 1.91 | 5.77 | 2606a412 | 2027-01-01 |
| 1080p `480-4` | 2.05 | 5.94 | 2606a412 | 2027-01-01 |
| 1080p `720-4` | 1.82 | 5.65 | 2606a412 | 2027-01-01 |
| 1080p `720-5` | 2.58 | 6.43 | 2606a412 | 2027-01-01 |
| 1080p `1080-4` | 2.01 | 6.73 | 2606a412 | 2027-01-01 |
| 1080p `1080-5` | 3.63 | 8.65 | 2606a412 | 2027-01-01 |
| 4K `480-4` | 4.54 | 11.49 | 2606a412 | 2027-01-01 |
| 4K `720-5` | 6.11 | 13.10 | 2606a412 | 2027-01-01 |

Arc 140V, same kernels in 0c69dff9. Intel package energy counter, paired 20 s runs after 5 s of warm-up. Both decode NV12 and copy 60 outputs per second to memory without display. The 4K clip is upscaled. With one source frame of buffering all 9,600 outputs met their deadlines. At 4K `720-5` one pair took longer than a source interval.

Interpolation alone at the pace of a player: 1080p, 24 to 60 frames per second, 48 new frames a second, conversion of colours and transfers included, nothing late. Board power of a Quadro RTX 6000 under Linux from its own energy counter, 30 s after 15 s, mean of two rounds that differ by 2 W at most. Without decoding and drawing, which a player adds to both.

"Extra" is what interpolation adds to the card that only holds the film (30 W).

| VapourSynth, 24 to 60 frames per second, 1080p | extra | whole card | version | date |
|---|---:|---:|---|---|
| rife.cpp, `realtime=0.7` | 8.5 | 39 | 0.2.3 | 2027-01-01 |
| rife.cpp, original weights, `full-5` | 14 | 44 | 0.2.3 | 2027-01-01 |
| TensorRT (vs-mlrt 15.16, two streams), original weights | 181 | 211 | 10.13 | 2027-01-01 |
