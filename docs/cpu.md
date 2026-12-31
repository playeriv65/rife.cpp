# The engine for the processor

For computers without a GPU that runs the engine: the same network with the same model files, levels and options, computed by the processor. It is slower and takes more power than any GPU that works.

| | |
|---|---|
| used | where nobody has chosen a device, and no GPU runs the engine or the one that would be taken computes the test picture of the model wrongly ([vulkan.md](vulkan.md#is-the-picture-right)). A line says so: on stderr of `rife`, in the log of VapourSynth, of the filter in our mpv and of the Python package; `processor` in the results of `device.benchmark` and `device.presets` and in the status of the plugin and of the filter is true. A software driver for Vulkan does not count as a GPU |
| ask for it | program: `device=cpu`, short form `-g -1`; C: `rife_options.gpu = RIFE_PROCESSOR`; VapourSynth: `gpu_id=-1`; the filter in our mpv: `gpu=-1`; Python: `rife.Interpolator(device=-1)` |
| needed | an x86-64 processor with AVX2, FMA and F16C: Intel from Haswell (2013) on, except most Pentium and Celeron, AMD from Zen on. On others the program runs as before and says what is missing. Or a processor of ARM with 64 bits under Linux, Windows or Android, or one with 32 bits, NEON and VFPv4 under Android (not Cortex-A8 and A9) |
| threads | one per core that the process may use, at most 16; of four cores and more one is left to the player and the system. To leave more cores to others, start the program on fewer (`taskset`, `start /affinity`): `cores` of `rife device.describe device=cpu` says how many it sees |
| file | no file of its own; it adds 0.3 MB to the program |

A GPU that somebody has asked for is never replaced: opening it fails and says why, as before. Programs that use the C library decide it themselves: `rife_open` fails with `RIFE_WRONG_PICTURE`, and they may open `RIFE_PROCESSOR` then. Not there: the arithmetic `int8`, the picture in two halves by two methods, frames in buffers, processors of ARM under macOS.

The library for apps on Android has this engine and takes it for bitmaps where no GPU serves ([android.md](android.md#the-library-for-apps)).

## Pictures

Computed with 32 bits. The tests compare every part of it with `tests/reference.py`, as they do for GPUs, and ask for the same 50 to 55 dB. One thing is computed more exactly than on GPUs: those keep the flow in a map of half
resolution after the step of the correction at 1 / 2. Here it is kept at the places between which the sum of the maps is linear, which loses nothing, and so the tests compare with a reference that does not have that map either.

One thing is an approximation, and has a name in `off` ([levels.md](levels.md#what-each-part-of-the-engine-is-worth)): `sparse_motion`. For an output at another time than that of the run, such as 0.4 with a run at 0.5, the motion
has to be looked up once more, at the place that the first look gives. That is done for every second pixel of every second row, and is linear between them. Everything else is the arithmetic of the reference but for rounding.

Against the reference on 161 pictures of films in 1080p, 24 to 60 frames per second, `480-4`, of which the true picture is known, 2026-12-27:

| | luma, dB: mean, P5, P1, least | pixels off by more than 4 of 255: mean, most of a picture | LPIPS against the true picture, change |
|---|---:|---:|---:|
| without `sparse_motion` | 66.1, 61.5, 58.9, 55.0 | 0.0017%, 0.031% | -0.002 +- 0.008% |
| as it is | 65.4, 59.6, 56.5, 55.0 | 0.0025%, 0.052% | -0.04 +- 0.01% |

## Speed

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

`rife device.presets device=cpu` finds the presets, as for a GPU; in playback the levels are timed like those of a GPU, and a film that is too much for the processor gets fewer new frames.

## Where things are

`src/engine/cpu`: `engine.cpp` keeps frames, runs and levels by the same rules as the Vulkan engine (`src/core`); `network.cpp` says which loops run in which order; `kernels.h` lists the loops, which are plain C functions
over plain data; `loops.h` has them, written once with Intel's names for vectors of 8 numbers. `avx2.cpp` compiles them for AVX2, `neon.cpp` for ARM, where `neon.h` makes
those vectors out of two of 4 numbers, and with 32 bits `neon32.h` makes what `neon.h` takes from the instructions of 64. `avx2.cpp` alone is compiled for newer processors, and nothing of the C++ library may be in it: the linker could take such a function for the whole program, which then would not start on an
older processor (`tests/test_processor.py`). Another kind of processor needs a file like `neon.h` and a line in `processor.cpp`.

Where the time goes, and what was done about it:

- Convolutions of 3 x 3 with stride 1 are computed Winograd's way with squares of 4 x 4 places ([Lavin and Gray, 2015](https://arxiv.org/abs/1509.09308)), a quarter of the multiplications; the others with tiles of 6 places and 16
  outputs, as in oneDNN, and in pieces whose filters and places stay in the first cache.
- The frames are sampled with 16 taps per pixel in 16-bit integers. Four neighbours mostly need samples of the same rows that lie within one vector: then a load and shuffles take the place of 16 loads per pixel. The weights come from
  polynomials and not from a table.
- No instruction gathers numbers from memory: since 2023 the microcode of Intel makes it slow on many processors (Gather Data Sampling).

oneDNN was tried for the convolutions: with everything left out but what this network needs, it adds 9.8 MB, and its loops were not needed to reach these times.

The 16-bit arithmetic of newer processors of ARM is not used. It could make the convolutions up to twice as fast, and they are a quarter of the time on Neoverse-N1 (`480-4`, one core): at most 12% of the whole, for a second
form of the filters and less exact sums. Their products of 8-bit numbers have no use here, as nothing is computed with 8 bits.
