# The engine for CUDA

The same network with the same model files, levels, options and pictures as [the one for Vulkan](vulkan.md), for NVIDIA GPUs only. Vulkan is the default.

| | |
|---|---|
| ask for it | C: `rife_options.backend = "cuda"`; program: `backend=cuda`; Python: `rife.Interpolator(backend='cuda')`; ComfyUI: `backend` of the node. The plugin for VapourSynth and the players use Vulkan |
| needed | an NVIDIA GPU from the generation Turing on (GeForce RTX 20, Quadro RTX, T4) and NVIDIA's driver; no CUDA toolkit |
| file | `librife-cuda.so` or `rife-cuda.dll`, 2.1 MB, beside the library or the program. It is opened when somebody asks for CUDA; without it everything else works as before |
| compiled for | Turing (sm_75), Ampere and Ada (sm_80), Hopper (sm_90), Blackwell (sm_120). Volta has other matrix steps and runs with Vulkan |

Where CUDA cannot run, opening fails and says why: no file, no driver, no such GPU, a GPU that is too old, a file of another version. It never goes over to Vulkan by itself.
`gpu` counts the GPUs as CUDA does, without those that `CUDA_VISIBLE_DEVICES` hides; `rife device.list backend=cuda` lists them, with the same `uuid` as `rife device.list`.
Not there: models with the arithmetic `int8`, and `rife_interpolate_beside`.

## Frames in the memory of CUDA

The planes of a frame and of an output may be pointers into the memory of CUDA, any mixture of the two. They must be on the GPU of the network, with rows from top to bottom, and everything that writes a frame must
be finished before the call; the output is finished when the call returns. Then nothing goes through the memory of the computer. In Python tensors of PyTorch do it by themselves:

```python
between = rife.Interpolator(backend='cuda')
middle = between(first, second)  # tensors [height, width, 3] on cuda:0; so is the result
```

## Speed

1080p with 8 bits, a new frame and one output frame, time on the GPU in ms, `bench` and `bench_cuda` in turn (Vulkan, CUDA, CUDA, Vulkan) on the same clip, 9,000 to 42,000 frames each, 2026-12-24.
Shares: of the memory bandwidth and of the matrix arithmetic that `bench/probe` reaches on that card, counted by `bench/budget.py`.

| card | level | | mean | P95 | P99 | memory | arithmetic |
|---|---|---|---:|---:|---:|---:|---:|
| Quadro RTX 6000 (Turing) | 480 lines, block 3 | Vulkan | 0.679 | 0.690 | 0.693 | 18% | 5% |
| | | CUDA | 0.597 | 0.606 | 0.615 | 20% | 6% |
| | 720 lines, block 3 | Vulkan | 0.914 | 0.923 | 0.925 | 16% | 8% |
| | | CUDA | 0.765 | 0.777 | 0.782 | 19% | 10% |
| | 720 lines, block 4 | Vulkan | 1.441 | 1.455 | 1.462 | 15% | 11% |
| | | CUDA | 1.029 | 1.042 | 1.049 | 21% | 15% |
| A40 (Ampere) | 480 lines, block 3 | Vulkan | 0.614 | 0.618 | 0.619 | 21% | 6% |
| | | CUDA | 0.551 | 0.554 | 0.555 | 24% | 7% |
| | 720 lines, block 3 | Vulkan | 0.745 | 0.751 | 0.753 | 22% | 10% |
| | | CUDA | 0.682 | 0.686 | 0.688 | 24% | 11% |
| | 720 lines, block 4 | Vulkan | 1.101 | 1.109 | 1.114 | 21% | 15% |
| | | CUDA | 0.895 | 0.900 | 0.902 | 26% | 18% |
| L40S (Ada) | 480 lines, block 3 | Vulkan | 0.332 | 0.335 | 0.336 | in the cache | 6% |
| | | CUDA | 0.306 | 0.307 | 0.308 | in the cache | 6% |
| | 720 lines, block 3 | Vulkan | 0.402 | 0.405 | 0.407 | in the cache | 10% |
| | | CUDA | 0.376 | 0.387 | 0.395 | in the cache | 10% |
| | 720 lines, block 4 | Vulkan | 0.591 | 0.595 | 0.597 | in the cache | 14% |
| | | CUDA | 0.493 | 0.502 | 0.510 | in the cache | 16% |

The L40S has a last cache of 96 MB, which holds a frame's maps. Largest differences, 720 lines and block 4, Vulkan -> CUDA in us: the 8 ResConvs of block 4 418 -> 180 on the Quadro, 261 -> 156 on the A40 and
152 -> 98 on the L40S, the encoder 159 -> 108, 113 -> 82 and 50 -> 43. The ResConvs of the small blocks 0 to 3 take 14% (A40) and 10% (L40S) longer than with Vulkan.
Blackwell (RTX PRO 6000) was tested for right pictures, Hopper has not been tried.
Opening takes 0.1 s, also the first time: the kernels are compiled already. With Vulkan the driver compiles them once, which takes about a second.

## How it is built

- The C++ of the Vulkan engine (`engine.cpp`, `network.cpp`, `weights.cpp` in `src/engine/vulkan`) is compiled a second time with another body of its class `Vulkan`: `src/engine/cuda/cuda.cpp`, on the driver's own
  functions (`driver.h`), which are looked up when it starts. `src/engine/loaded.cpp` opens the finished file and hands calls on through the C interface.
- Kernels: the same Slang files, translated to CUDA by `slangc` and compiled by `nvcc` for the four generations into one compressed block (`build.py`, `kernels.txt`). Written by hand: the convolutions (`conv.cu`)
  and the encoder (`encoder.cu`).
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

## Why the convolutions are faster, and what Vulkan could take over

- **All channels of a pixel lie side by side**, and no map is copied for its borders. Then the 16 bytes that a lane loads are next to those of its neighbours. `network.cpp` can lay out maps like this already
  (`Device::interleaved`); the matrix kernels in Slang would need to read them. To be tried in Vulkan.
- **Every lane loads its own registers of the matrix step.** NVIDIA's steps say which lane holds which value, so a load goes straight into place. `VK_KHR_cooperative_matrix` leaves that to the driver:
  a kernel can only load whole matrices. Not possible in Vulkan with this extension.
- **The matrix step of 16 x 16 x 8 on Turing**, for which a wave waits for half as much at a time. The kernels for Vulkan use 16 x 16 x 16.
- **The encoder** has the same plan as in Vulkan, four layers in one launch; what differs are the loads into registers.
- Everything that samples (lumas, coefficients, correction, output) is the same code and takes up to 25% longer, on A40 and L40S the correction at 1/2 35 and 41%.
