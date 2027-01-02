# The engine for CUDA

The same network with the same model files, levels and options as [the one for Vulkan](vulkan.md), for NVIDIA GPUs only. The pictures differ by rounding only, 70 dB between the two. Vulkan is the default, except for tensors of PyTorch in Python (below).

| | |
|---|---|
| ask for it | C: `rife_options.backend = "cuda"`; program: `backend=cuda`; Python: `rife.Interpolator(backend='cuda')`; ComfyUI: `backend` of the node. VapourSynth: `core.rifecpp.RIFE(clip, backend="cuda")` |
| needed | an NVIDIA GPU from the generation Turing on (GeForce RTX 20, Quadro RTX, T4) and NVIDIA's driver; no CUDA toolkit |
| file | `librife-cuda.so` or `rife-cuda.dll` beside the library, program or plugin. It is opened when somebody asks for CUDA; without it everything else works as before |
| compiled for | Turing (sm_75), Ampere and Ada (sm_80), Hopper (sm_90), Blackwell (sm_120). Volta has other matrix steps and runs with Vulkan |

On Windows and Linux x64, take `rife.cpp-<version>-cuda-windows-x64.zip` or `rife.cpp-<version>-cuda-linux-x64.tar.gz` from the [same release](https://github.com/playeriv65/rife.cpp/releases) as the program, library or plugin. Copy the engine file from the archive to the folder of the program, shared library or plugin you use.

- Program — `rife.exe` or `rife`
- Library — `bin/rife.dll` or `lib/librife.so`
- VapourSynth — `rifecpp.dll` or `rifecpp.so`

The loader looks there first, then in the system's library search path. Replace the CUDA file whenever you update, even for a patch release. Python wheels already include it on these systems.

Where CUDA cannot run, opening fails and says why: no file, no driver, no such GPU, a GPU that is too old, a file of another version. It never goes over to Vulkan by itself; only the Python package, where nobody has named a backend, looks first whether CUDA can.
`gpu` counts the GPUs as CUDA does, without those that `CUDA_VISIBLE_DEVICES` hides; `rife device.list backend=cuda` lists them, with the same `uuid` as `rife device.list`.
Not there: models with the arithmetic `int8`, and `rife_interpolate_beside`.

## Frames in the memory of CUDA

The planes of a frame and of an output may be pointers into the memory of CUDA, any mixture of the two. They must be on the GPU of the network, with rows from top to bottom, and everything that writes a frame must
be finished before the call; the output is finished when the call returns. Then nothing goes through the memory of the computer. In Python tensors of PyTorch do it by themselves:

```python
between = rife.Interpolator()
middle = between(first, second)  # tensors [height, width, 3] on cuda:1: computed there, and so is the result
```

- Without `backend` and `device` the first picture chooses, so the GPU is opened then and not by the constructor. A tensor on an NVIDIA GPU takes CUDA on that GPU; arrays, tensors in the memory of the computer and
  those of ROCm take Vulkan, or the processor. So does a tensor on a GPU older than Turing, or with a package without the second file: on its own GPU, without leaving it.
- 1080p with 8 bits, level `quality`, Quadro RTX 6000, a stream of tensors on the GPU with everything that Python does: [earlier measurements](numbers.md#in-use-ms).
- The choice stays for the life of the `Interpolator`. Later pictures from elsewhere (the computer, another GPU) are computed at the same place and go through the memory of the computer; the results come back to where the
  pictures are. For two GPUs make two.
- A named `backend` or `device` is obeyed. Vulkan takes tensors on the GPU of its network there too, with one copy inside of the GPU ([shared_memory.md](shared_memory.md)); one warning says so when tensors come from another NVIDIA GPU and go through the memory of the computer.

## Speed

End to end, beside Vulkan: [numbers.md](numbers.md#full-speed-fps). What limits it: 1080p in 4:2:0 with 8 bits, time on the GPU for one new frame in ms (the features of the older frame are there), `bench` and `bench_cuda` in turn (Vulkan, CUDA, CUDA, Vulkan) on the same clip, 2,300 to 17,000 frames each, 2026-12-25; the Quadro from 720 lines on 2026-12-30, with its large layers through group memory.
Shares: of the memory bandwidth and of the matrix arithmetic that `bench/probe` reaches on that card, counted by `bench/budget.py`.

| card | level | | mean | P95 | P99 | memory | arithmetic |
|---|---|---|---:|---:|---:|---:|---:|
| Quadro RTX 6000 (Turing) | 360-4 | Vulkan | 0.533 | 0.538 | 0.540 | 21% | 3% |
| | | CUDA | 0.502 | 0.507 | 0.513 | 22% | 4% |
| | 480-4 | Vulkan | 0.615 | 0.621 | 0.624 | 19% | 5% |
| | | CUDA | 0.594 | 0.598 | 0.617 | 20% | 6% |
| | 720-4 | Vulkan | 0.762 | 0.768 | 0.769 | 20% | 10% |
| | | CUDA | 0.701 | 0.709 | 0.718 | 21% | 10% |
| | 720-5 | Vulkan | 1.011 | 1.020 | 1.023 | 21% | 13% |
| | | CUDA | 0.958 | 0.971 | 0.976 | 22% | 13% |
| | 1080-5 | Vulkan | 1.677 | 1.696 | 1.703 | 31% | 17% |
| | | CUDA | 1.588 | 1.606 | 1.614 | 32% | 18% |
| A40 (Ampere) | 360-4 | Vulkan | 0.514 | 0.518 | 0.521 | 23% | 4% |
| | | CUDA | 0.484 | 0.486 | 0.487 | 25% | 4% |
| | 480-4 | Vulkan | 0.584 | 0.588 | 0.590 | 22% | 6% |
| | | CUDA | 0.552 | 0.554 | 0.556 | 24% | 7% |
| | 720-4 | Vulkan | 0.722 | 0.726 | 0.729 | 23% | 11% |
| | | CUDA | 0.675 | 0.678 | 0.680 | 24% | 11% |
| | 720-5 | Vulkan | 0.965 | 0.971 | 0.974 | 24% | 13% |
| | | CUDA | 0.887 | 0.890 | 0.892 | 26% | 14% |
| | 1080-5 | Vulkan | 1.633 | 1.646 | 1.653 | 35% | 18% |
| | | CUDA | 1.493 | 1.504 | 1.510 | 38% | 19% |
| L40S (Ada) | 360-4 | Vulkan | 0.284 | 0.286 | 0.287 | in the cache | 3% |
| | | CUDA | 0.273 | 0.274 | 0.275 | in the cache | 4% |
| | 480-4 | Vulkan | 0.321 | 0.323 | 0.324 | in the cache | 6% |
| | | CUDA | 0.302 | 0.304 | 0.304 | in the cache | 6% |
| | 720-4 | Vulkan | 0.381 | 0.383 | 0.384 | in the cache | 10% |
| | | CUDA | 0.358 | 0.359 | 0.360 | in the cache | 11% |
| | 720-5 | Vulkan | 0.519 | 0.521 | 0.522 | in the cache | 12% |
| | | CUDA | 0.471 | 0.473 | 0.473 | in the cache | 14% |
| | 1080-5 | Vulkan | 0.849 | 0.854 | 0.857 | 5% | 17% |
| | | CUDA | 0.740 | 0.749 | 0.754 | 6% | 20% |

The L40S has a last cache of 96 MB, which holds a frame's maps. Largest differences, 720-5, Vulkan -> CUDA in us: the encoder 130 -> 107 on the Quadro, 113 -> 82 on the A40 and 48 -> 41 on the
L40S, the 8 ResConvs of block 4 195 -> 178, 164 -> 157 and 102 -> 96 (before the Quadro's went through group memory: now 156 and 164). The ResConvs of the small blocks 0 to 3 take 7, 20 and 16% longer than with Vulkan.
Blackwell (RTX PRO 6000) was tested for right pictures.
Opening takes 0.1 s, also the first time: the kernels are compiled already. With Vulkan the driver compiles them once, which takes about a second.

## How it is built

- The C++ of the Vulkan engine (`engine.cpp`, `network.cpp`, `weights.cpp` in `src/engine/vulkan`) is compiled a second time with another body of its class `Vulkan`: `src/engine/cuda/cuda.cpp`, on the driver's own
  functions (`driver.h`), which are looked up when it starts. `src/engine/loaded.cpp` opens the finished file and hands calls on through the C interface.
- Kernels: the same Slang files, translated to CUDA by `slangc` and compiled by `nvcc` for the four generations into one compressed block (`build.py`, `kernels.txt`). Written by hand: the convolutions (`conv.cu`)
  and the encoder (`encoder.cu`).
- No kernel takes more than 4096 bytes of parameters, and weights never go into them. **A driver forces this on us, it is not our choice.** NVIDIA's compiler allows 32764 bytes, and Linux takes them. On Windows
  (GeForce RTX 3070 Ti Laptop, driver 576.80, 2 January 2027) `cuModuleLoadData` refuses the whole file with error 200, `device kernel image is invalid`, if a single kernel has too many: 4112 bytes load, 8192 do not.
  The last convolution of block 4 had its 10416 bytes of weights there, so no kernel could be used, also in 0.2.3. They now lie in constant memory of the module (`<kernel>_weights`), on every system.
  `build.py` stops at a kernel with more. Speed on the Quadro RTX 6000 is the same within 2%.
- Building: `-DRIFE_CUDA=ON`. On Linux CMake downloads the compiler from NVIDIA, 84 MB, under NVIDIA's license; elsewhere `RIFE_NVCC` names one, or `RIFE_CUDA_KERNELS` a folder with the `kernels.cpp` made under Linux,
  which is the same for all systems. The release does the latter.
- `tests/test_cuda.py` compares every level with the network in fp32 and with Vulkan (`RIFE_GPU=<UUID> pytest -s tests/test_cuda.py` prints the table). `RIFE_BACKEND=cuda` runs all of `tests/test_engine.py` on it.

1080p at 480 lines, all approximations off, PSNR of the luma in dB, at the times 0.5 and 0.2, Quadro RTX 6000; a mark to pass, 60, and no measure of quality:

| level | Vulkan to fp32 | CUDA to fp32 | CUDA to Vulkan |
|---|---:|---:|---:|
| 0 | 65.0 / 64.5 | 64.9 / 64.4 | 70.3 / 71.0 |
| 1 | 65.0 / 64.8 | 65.0 / 64.7 | 71.6 / 71.4 |
| 2 | 65.0 / 64.8 | 65.0 / 64.7 | 71.6 / 71.4 |
| 3 | 65.0 / 64.7 | 65.0 / 64.7 | 71.6 / 71.9 |
| 4 | 65.0 / 64.7 | 65.0 / 64.7 | 71.6 / 71.9 |

## Where they differ

Vulkan has the order of the filter (Turing) and the steps for 24 channels from this engine ([vulkan.md](vulkan.md), "Matrix steps as NVIDIA's lanes hold them"). What is left:

- In the convolutions a lane loads its registers through pointers, in Vulkan the driver does it. In a small kernel of Vulkan with one ResConv the former took 22.6 instead of 23.2 us on the Quadro.
- Large convolutions go through group memory in both ([vulkan.md](vulkan.md), "Large layers on NVIDIA"), here in fixed shapes (`kShared` in `layers.cpp`).
- The encoder has the same plan in both, four layers in one launch.
- Everything that samples (lumas, coefficients, correction, output) is the same code and takes up to 25% longer with CUDA, the output in RGB with the original weights 1.8 to 1.9 times as long, on A40 and L40S the correction at 1/2 35 and 41%.
