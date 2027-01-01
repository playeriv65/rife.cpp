# GPU and Hexagon DSP together (Snapdragon)

An Android build with `-DRIFE_HEXAGON=ON` (on Linux x86-64; CMake downloads the compiler for the DSP, 195 MB, 510 MB unpacked, or takes the one at `RIFE_HEXAGON_LLVM`) computes the network's convolutions on the compute DSP and samples on the GPU: luma picture, inputs of the blocks (that of
block 4 with its first convolution), output frame. The library tries the program matching the device and checks its output before use. Without the option nothing of
this is compiled. It computes networks of the present structure ([model_file.md](model_file.md)): features at half resolution, a block 4 with an image stem and its flow and mask on the grid of its
ResConvs, any number of ResConvs up to 8, inputs from means or not. Others run on the GPU alone. `librife.so` and `librife_program.so` support Android devices with 16 KB pages. The DSP loader uses 4 KB pages for `librife_dsp_v*.so` (see `cmake/hexagon.cmake`). Put these files beside the library. An app also needs
`<uses-native-library android:name="libcdsprpc.so" android:required="false"/>`. Code: `src/engine/vulkan/hexagon`, the program for the DSP in `dsp/`. Written for and measured on the OnePlus 15
(SM8850, Hexagon v81, Adreno 840); the DSP library runs in an unsigned process, no root. First version, probes and the attempt to do everything on the DSP: repository RIFE, branch `task/hexagon`,
docs/hexagon.md.

## Choosing the faster network

A level with shared buffers that fits on Hexagon starts with just the combined picture check. The first level that needs the GPU alone
or times both paths checks the GPU alone before use. The two paths can share a device when both pass with the same GPU kernels.
If the GPU needs different kernels, it finishes the film alone with the ones that passed. For each eligible level that needs CPU copies the engine
uploads one pair, primes both encoders and measures the wall time of encoding one new frame, estimating flow and making the middle
picture. The time includes CPU copies, FastRPC and fences. After one warm-up per path it alternates the starting order for three pairs,
and uses Hexagon for this level only if its median is lower. Each size has separate network maps for the two paths.
Real-time preparation can make this choice on its grey frames. Otherwise the first interpolation does it. The choice lasts for this
open network. After an interpolation, `rife_kernels` reports the path that ran. Before the first one it reports the available kernels.
`rife_tune` chooses GPU tile sizes independently.

## FastRPC on older phones

The allocator signatures come from Qualcomm's public [inc/rpcmem.h](https://github.com/qualcomm/fastrpc/blob/cee3789f0dad7238908acf3c6fded7d17a71ba6a/inc/rpcmem.h#L158-L171).
Both return `void*` and take an `int` heap and `uint32_t` flags. Use `rpcmem_alloc2` (`size_t` bytes) if present. Only when the symbol is absent, use
`rpcmem_alloc` (`int` bytes) if the size rounded up to a page fits.

The engine checks the same capabilities on every device. With
[VK_EXT_external_memory_dma_buf](https://docs.vulkan.org/refpages/latest/refpages/source/VK_EXT_external_memory_dma_buf.html)
and VK_KHR_external_memory_fd, it checks that storage and transfer buffers allow a non-dedicated import, then tries cached and uncached system rpcmem.
The [fd properties](https://docs.vulkan.org/refpages/latest/refpages/source/vkGetMemoryFdPropertiesKHR.html) and the buffer must have a memory type in
common, excluding protected and lazily allocated types. The bench reports the external linear image query separately.
[FastRPC](https://github.com/qualcomm/fastrpc/blob/cee3789f0dad7238908acf3c6fded7d17a71ba6a/inc/remote.h#L1389-L1419)
takes a DMA buffer descriptor. Neither an [opaque Vulkan fd](https://docs.vulkan.org/refpages/latest/refpages/source/VkExternalMemoryHandleTypeFlagBits.html)
nor the [Android hardware buffer API](https://developer.android.com/ndk/reference/group/a-hardware-buffer) supplies that contract.

This experimental branch also attempts the DMA-BUF handle with VK_KHR_external_memory_fd alone, outside the advertised Vulkan contract.
Before the usual picture check the GPU writes a pattern to the first 16 KiB of the imported allocation. DSP DMA reads it into VTCM,
checks every byte and writes a different pattern back. A GPU copy reads the reply for comparison. The test repeats with changed
contents in both directions. A mismatch leaves the mapped allocation to the staged path.

Without a usable import, the CPU copies between rpcmem and host-visible, coherent Vulkan buffers. The GPU submits the input with a
[barrier](https://docs.vulkan.org/spec/latest/chapters/synchronization.html#synchronization-pipeline-barriers) for host access. The submitter
[waits for its fence](https://docs.vulkan.org/refpages/latest/refpages/source/vkWaitForFences.html) before the copy. Each DSP call covers one
encoder or one block and returns after the DMA workers finish. The submitter copies the result before submitting the next GPU commands.
For copies of at least 256 KiB the submitting thread and the idle FastRPC worker each copy half the bytes inside one CPU access interval.
Both finish before the next device starts. To reduce wake-up time on these short calls, the staged path requests
[RPC_POLL_QOS](https://github.com/qualcomm/fastrpc/blob/cee3789f0dad7238908acf3c6fded7d17a71ba6a/inc/remote.h#L250-L279)
with a 2000 µs polling interval. If the driver refuses, the bench reports the error and the session returns to
the shared path's adaptive latency request of 100 µs.

With shared memory, one FastRPC call covers the encoder and all blocks of a new frame. The GPU writes progress words and the host reads the DSP results.
The default `npu_wait=event` is fastest on the OnePlus 15. It holds the GPU in one command buffer while the NPU works.
Setting an event from the host while that buffer waits for it violates [VUID-vkSetEvent-event-09543](https://docs.vulkan.org/refpages/latest/refpages/source/vkSetEvent.html).
Choose `npu_wait=semaphore` for Vulkan-compliant waits or when sharing the GPU with a heavy workload such as game rendering.
It requires timeline semaphores and leaves the GPU available between batches. The copying path ignores this option.

The OnePlus 15 accepts linear images on the allocation even though its external image format query rejects them.

[FASTRPC_MAP_FD](https://github.com/qualcomm/fastrpc/blob/cee3789f0dad7238908acf3c6fded7d17a71ba6a/inc/remote.h#L685-L691) leaves cache maintenance
to the application. CPU copies and initialization use [DMA_BUF_IOCTL_SYNC](https://docs.kernel.org/driver-api/dma-buf.html#cpu-access-to-dma-buffer-objects),
including writes of the weights and description. The original shared path uses atomic accesses to progress words. The DSP moves map data by DMA between shared memory and VTCM. The bench reports the selected
path and, with `--wall` for staged runs, mean `cpu_copy_bytes` and `cpu_copy_ms` per new frame after warmup. These include layout padding and CPU
cache synchronization, excluding device waits.

Even [FastRPC v0.1.0](https://github.com/qualcomm/fastrpc/tree/v0.1.0/inc) declares both allocators and all the functions below. It gives no list of exports
by DSP generation. On a Galaxy S23 Ultra (v73, Android 14), `bench` found no `rpcmem_alloc2`.

| Calls in `libcdsprpc.so` | Evidence from that v73 run |
|---|---|
| `remote_handle_control`, `remote_session_control`, `remote_handle64_open`, `remote_handle64_control` | The engine identified v73, opened the unsigned program and enabled adaptive QoS. |
| `remote_handle64_invoke`, `remote_handle64_close` | The program passed startup and the matrix check. The driver logged the close. |
| `rpcmem_alloc`, `rpcmem_to_fd`, `fastrpc_mmap`, `fastrpc_munmap`, `rpcmem_free` | With the older allocator and two HVX workers the output check passed and all five blocks finished. Four workers stalled. |

At startup QuRT reports the number of hardware threads and of 128-byte HVX units. One thread drives HMX and three handle DMA.
The other workers number `min(HVX units, hardware threads - 4, MAX_HVX)`. Without both answers, a free HVX unit or at least five threads,
the DSP refuses the network. The startup log gives all three counts. On [the Galaxy S23](https://borowiecki.dev/pdf/2610.03283#page=3)
six hardware threads and four units leave two HVX workers. The OnePlus 15 has eight units and keeps eight workers if QuRT reports at least twelve threads.

Workers outrank the caller and wait for rows it produces. A worker in `pause(#8)` still occupies a hardware thread
([V73 manual](https://docs.alexrp.com/hexagon/hexagon_v73.pdf), pp. 317, 324). After a millisecond without progress it sleeps to let a producer run.
A flag, DMA transfer or job outstanding for three seconds ends the DSP process with a diagnostic. The idle pool sleeps on a futex between jobs.
The QTimer conversion of the firmware sets the deadlines and converts all three stage times, including time waiting for rows.

## Starting a frame

Each HexagonNetwork starts one FastRPC thread before the first submission. It sleeps on a condition variable between jobs. The submitter watches
for completion of each FastRPC call. The submission lock covers both sides. Closing the network joins the worker. No call stays open between frames.

At 1080p, 720-5, two 15 s runs per method on Snapdragon 8 Gen 2 gave means of 11.45/11.40 ms with a new thread per frame (P99 25.3/25.0 ms, 33/29 frames at least 1.8 times the median), 11.10/11.11 ms with FastRPC on the submitter (P99 12.0/12.0 ms, 0/0 slow frames) and 11.08/11.09 ms with the persistent thread (P99 12.0/12.0 ms, 1/0 slow frames), while on 8 Elite Gen 5 the faster persistent run took 4.58 ms, close to the per-frame thread (4.56/4.71 ms) and ahead of the submitter (4.84 ms).

## When it fails

The GPU works alone if FastRPC is unavailable or the matching program is missing. See the DSP feature in `device.describe`.
The engine checks the device before using each path.

- Open an unsigned DSP session and check a known fp16 matrix product with `rt_matrix_works`. Some devices silently return zeros.
  If a second network cannot acquire the DSP, the first keeps it.
- Check on-chip memory for each size. Sizes that do not fit run on the GPU. Check the GPU alone before using such a size or taking over a film, unless its result is cached.
  If it needs different kernels, the rest of the film uses those kernels on the GPU.
- Use the model’s stored test pictures and the same 50 dB threshold as for the GPU ([vulkan.md](vulkan.md)).
  The cache key includes the DSP generation and program hash. A wrong picture rules out that combination.
  The self-check tests correctness. Each eligible level with CPU copies compares speeds when it first runs.

The DSP runs in a separate process. Its death reaches the host as a FastRPC failure. A stalled setup job or stage call has a one-second timeout. Recovery asks FastRPC to terminate the remote process and relies on the driver to release the call.
If a call fails during playback, the engine logs the reason once (Android tag `rife`). The same detail appears in `rife_checks`
and the checks in `device.describe`. The failed interpolation waits for the GPU engine and runs again there, also in real time.
Readiness queries can return unavailable during replacement. The GPU finishes the film. The next film can try again until three losses.

`tests/test_checks.py` does all this with a stand-in for the engine. On a phone: a build of the program with `-DCMAKE_CXX_FLAGS=-DRIFE_FAULTS` ends the process on the DSP after as many calls as `RIFE_DSP_ENDS` says.

## In packages

`android/program.sh` packages all six DSP programs beside `librife.so`. Nothing in either comes from Qualcomm's Hexagon SDK, and none of its terms apply: a package with the DSP may be published
like one without, with the lines of [NOTICE](../NOTICE). GitHub can build it too, as every part is downloaded by version and hash.

## Open parts

`cmake/hexagon.cmake` downloads the first two; the rest is our own code, written from what the others show.

| part | what of it is in the package | license |
|---|---|---|
| [LLVM 23.1.6 for Hexagon](https://github.com/qualcomm/toolchain_for_hexagon/releases/tag/v23.1.6), built and published by Qualcomm: clang, lld, compiler-rt, headers of picolibc | the division and copy routines of compiler-rt | Apache-2.0 with LLVM Exceptions; picolibc: BSD and similar, only declarations are used |
| [fastrpc cee3789](https://github.com/qualcomm/fastrpc/tree/cee3789f0dad7238908acf3c6fded7d17a71ba6a), `inc/`: the interface of `libcdsprpc.so`, error numbers, log messages | types and macros | BSD-3-Clause |
| `dsp/calls.h`, `dsp/main.c`: the calls between library and DSP | instead of code that `qaic` would generate | ours |
| `dsp/firmware.h`: the functions of the phone's DSP software that are called | declarations | ours, from the sources below |

`libcdsprpc.so` and the system on the DSP belong to the phone; the program is linked against no library and finds their functions when it is loaded. Where their declarations come from:

| functions | source |
|---|---|
| single-page VTCM request and pointer on v68 | [kvark/npu 65ce672](https://github.com/kvark/npu/blob/65ce67282e794b7a55bdb98676a6712b156f3282/src/hexagon/program.rs#L59-L84) (MIT) |
| threads, HVX lock | [Halide f7a3db6](https://github.com/halide/Halide), src/runtime/mini_qurt.h (MIT) |
| thread number and priority, number of HVX units, on-chip memory | [lightforge-hvx 18022c0](https://github.com/LibreStatic/lightforge-hvx), dsp/ (MIT) |
| futex, hardware thread count, sleep, QTimer conversion | [llama.cpp b13852](https://github.com/ggml-org/llama.cpp/blob/b13852/ggml/src/ggml-hexagon/htp/main.c) (MIT). The Android Snapdragon release imports `qurt_sysenv_get_max_hw_threads`, `qurt_hvx_get_units`, `qurt_sleep` and `HAP_perf_qtimer_count_to_us` on all four targets. The [QuRT declaration](https://github.com/qualcomm/hexagon-hypervisor/blob/master/libs/qurt/include/qurt_event.h) (BSD-3-Clause-Clear) gives the output field as one unsigned int. |
| matrix unit, `HAP_power_set` with its 120 bytes, `HAP_mmap` | [freesched 212b6e1](https://github.com/freesilicon/freesched), src/ (Apache-2.0) |
| highest voltage level, 255 | [oxe](https://github.com/oxstack/oxe), npu/oxn/dsp/open_abi/resources.h (MIT) |
| `sysmon_set_dcvs_v3_protected_bus_corners`, on v79 and later | [lean-infer 883a5da](https://github.com/lfglabs-dev/lean-infer), c/linfer_cdsp_skel.c (MIT) |
| the matrix unit is switched on without a clock of its own | [hexagon-mlir f7012ac](https://github.com/qualcomm/hexagon-mlir), HMXPower.h (BSD-3-Clause), by Qualcomm |

## Which devices

The library looks for `librife_dsp_v<generation>.so` in the DSP search path. Each phone decides by the checks above.
Even two v73 chips can give different results. Running the v68, v69, v73, v75 and v79 programs on the same emulated v81 gives the same bytes as the v81 program. Changing the emulated CPU affects rounding (below).

To measure a phone with USB debugging and adb, run `./test_device.sh` in the folder made by `bench/test_device.sh pack`.
It checks the matrix product and pictures, then measures 24 to 60 playback, late frames, power and temperature.

| Hexagon | chips, on-chip memory [1] | fp16 matrix unit for a process without root | here |
|---|---|---|---|
| v81 | Snapdragon 8 Elite Gen 5 (SM8850) and 8 Gen 5 (SM8845), 8 MB | llama.cpp [2]; measured here on SM8850 | used |
| v79 | 8 Elite (SM8750), 8 MB | llama.cpp [2], with a log of a phone [3]; MNN [4] | measured on Galaxy S25 Ultra |
| v75 | 8 Gen 3 (SM8650), 8 MB | llama.cpp [2], MNN [4] | measured on Galaxy S24 Ultra |
| v73 | 8 Gen 2 (SM8550), 8 MB | llama.cpp [2], MNN [4]: "8 Gen 2 or higher" | measured on Galaxy S23 Ultra |
| v73 | 7+ Gen 3 (SM7675), 4 MB | none: products return zeros, and nothing reports it (measured on a Xiaomi Pad 7) | no: the first product is checked |
| v73 | 8s Gen 3 (SM8635), 4 MB | reported wrong by users of llama.cpp [5], while its developers and those of ONNX Runtime [6] expect it to work | check on device |
| v69 | 8 Gen 1 and 8+ Gen 1 (SM8450, SM8475), 8 MB | [SM8450 measured without root](https://github.com/ggml-org/llama.cpp/pull/34082) | built, awaiting a phone test |
| v68 | 888 (SM8350), 4 MB | [OnePlus 9 measurements](https://github.com/kvark/npu/blob/65ce67282e794b7a55bdb98676a6712b156f3282/docs/backends.md#L188-L244) show fp16 HMX products and fp16 stores in an unsigned process; HVX also has fp16 | built, awaiting a phone test |

The table [1] does not have the 8s Gen 4 (SM8735). Phones with a chip of another maker have no such DSP.

[1] Generation and memory per chip: [ExecuTorch, qc_schema.py](https://github.com/pytorch/executorch/blob/main/backends/qualcomm/serialization/qc_schema.py). Names of the chips:
[Wikipedia](https://en.wikipedia.org/wiki/List_of_Qualcomm_Snapdragon_systems_on_chips). Memory sizes checked on 2026-12-31.
[2] [llama.cpp dcd387a](https://github.com/ggml-org/llama.cpp/tree/dcd387a412ca54e172a8d60eb71ef6753850c8ca/ggml/src/ggml-hexagon): `CMakeLists.txt` builds v73, v75, v79, v81; `ggml-hexagon.cpp` turns on unsigned processes
(`DSPRPC_CONTROL_UNSIGNED_MODULE`); `htp/hmx-utils.h` multiplies fp16 tiles.
[3] The same, docs/backend/snapdragon/README.md.
[4] [MNN b94c7d2](https://github.com/alibaba/MNN/tree/b94c7d2/source/backend/hexagon): `README.md` builds v73, v75, v79; `htp-ops-lib/README.md` on fp16; `htp-ops-lib/src/host/session.c` has the
unsigned process as an option.

[5] [llama.cpp issue 31645](https://github.com/ggml-org/llama.cpp/issues/31645): wrong with the matrix unit, right with `GGML_HEXAGON_NHMX=0`.
[6] [onnxruntime-qnn issue 1284](https://github.com/onnxruntime/onnxruntime-qnn/issues/1284): "The SocModel doesn't support FP16".

### Snapdragon 888 (v68)

The [OnePlus 9 run](https://github.com/kvark/npu/blob/65ce67282e794b7a55bdb98676a6712b156f3282/docs/backends.md#L188-L244)
used an unsigned process, four HVX contexts and a 4 MiB page. We used the instruction forms and measurements from
[kvark/npu (MIT)](https://github.com/kvark/npu/blob/65ce67282e794b7a55bdb98676a6712b156f3282/LICENSE) and wrote our own code.

- [Deep loads](https://github.com/kvark/npu/blob/65ce67282e794b7a55bdb98676a6712b156f3282/src/hexagon/matmul_hmx.rs#L538-L569)
  use up to 32 tiles per packet, both controls `2048 * N - 1`. Our longest takes 18 in one packet. v69 takes 16 then 2.
- [Conversion](https://github.com/kvark/npu/blob/65ce67282e794b7a55bdb98676a6712b156f3282/src/hexagon/hmx.rs#L47-L78)
  uses `bias = mxmem` (low bits 0x3ff) with 32 zero words for unit scale, then `:after.hf` with control 2047 and an explicit clear.
  v69 omits the bias load and passes 0 to the store. v73 loads 32 words of 0x3c00 with `mxmem2`.
- The HVX fp16 operations are the same as on v69 (LLVM below). [User DMA starts at v68](https://doc.rust-lang.org/stable/core/arch/hexagon/scalar/fn.Q6_dmstart_A.html).
  We use the v69 short 2D descriptor, 16-bit strides, no bypass. The [OnePlus setup](https://github.com/kvark/npu/blob/65ce67282e794b7a55bdb98676a6712b156f3282/src/hexagon/program.rs#L275-L365)
  uses the single-page VTCM calls without the `_v2` suffix and HMX power request 13. We use these on v68 and keep our compute client, HVX power,
  DCVS v3 and sleep votes as on v69 (bus 2, core 4 by default). The S21 firmware, DMA, actual clocks and permission to open the session still need a phone test.

At 1920×1080 the published model rounds both sides up to multiples of 128. The plan includes all five blocks even when inference stops after four.
Of 4096 KiB, 228 KiB go to zeros, scales, scratch and a guard tile. The largest single filter needs 648 KiB in the weight ring.

| Level | Network | Peak maps, KiB | Weight ring, KiB | Tile products, one encoder and four blocks |
|---|---|---:|---:|---:|
| 360-4 | 640×384 | 2024 | 1844 | 67,794 |
| 480-4 | 896×512 | 2320 | 1548 | 101,144 |
| 720-4 | 1280×768 | 2942 | 926 | 216,276 |

At 720-4 the original fourth block needed 3600 KiB of maps, leaving only 268 KiB for filters. On v68 the nine moving maps each keep 7 rows
instead of 10 at dilation 1 (the next layer follows four rows behind and reads one more on either side). The raw and unpacked outputs keep 12 and 24
instead of 16 and 32. The fourth block now takes 2894 KiB and the fifth sets the peak. No image split, extra product or extra transfer.
There is less room to run ahead before waiting for a reader. The smaller pictures use whole maps as before.
720-5 uses the same allocation. At 1080-5 the maps alone need 4230 KiB, so the engine runs that level on the GPU.

With the QEMU harness below and 4 MiB, all three `CALL_FITS` requests and the matrix check passed.
The 512×32 and 512×128 outputs matched v81 byte for byte on the same emulated CPU. On the respective CPUs they matched v69's outputs.
We also ran the fourth block alone at 1280×768 (58,464 products) against v81 with 8 MiB on the same CPU. The outputs matched byte for byte.

### Snapdragon 8 Gen 1 and 8+ Gen 1 (v69)

[log2's code and measurements](https://github.com/ggml-org/llama.cpp/pull/34082) on Android 16 show four 128-byte HVX units and one fp16 HMX on SM8450.
The [v69 changes](https://github.com/ggml-org/llama.cpp/pull/36159/files) give the differences used in `dsp/rt.h`:

- HMX multiplies the same 32 by 32 fp16 tiles. A deep load takes at most 16. For N tiles the activation control is `(N * 2048) | 0x7c`, the weight control
  `N * 2048 - 1`. A row of three taps at 192 channels takes 16 tiles then two, with one conversion of the accumulated sums to fp16 at the end.
- The store `:after.hf` already has unit scale. Loading the v73 scale table with `bias = mxmem2` clips values near ±2. Our convolution bias is added later by HVX.
  DMA uses the short descriptor with both bypass bits clear. The workers already lock HVX and the session keeps VTCM.
- [LLVM's HVX intrinsics](https://github.com/llvm/llvm-project/blob/eca170c14ea99c4722742ca3eed28e061855a92b/clang/lib/Headers/hvx_hexagon_protos.h#L3807-L4322)
  put every floating-point operation in `biased` and `leaky` at v68: add and multiply fp16 into qf16, convert back to fp16 and take the maximum.
  The [signed integer conversions](https://github.com/llvm/llvm-project/blob/eca170c14ea99c4722742ca3eed28e061855a92b/clang/lib/Headers/hvx_hexagon_protos.h#L4589-L4635)
  between i16 and fp16 or i32 and fp32 need v73. We use none of them.

We ran the unmodified DSP libraries in [QEMU](https://github.com/qemu/qemu/commit/a8576ec53c3204c6335270e7b71270da272bf56a) with a harness that models firmware, DMA and HMX.
It checks the control words, tile limit, scale loads and DMA flags. The host releases each block’s input after the preceding output.
With synthetic inputs and weights (seed 12345), both matrix checks passed. On the same emulated v81 the encoder and all block outputs matched byte for byte
at 512×32 (three blocks) and 512×128 (five blocks, 34,519 tile products including the matrix check). The longest loads were 16 and 18 tiles respectively for the two programs.
On their respective CPUs the maximum absolute differences were 0.0009765625 and 0.00390625. In the five-block case 171,577 of 222,336 fp16 values differed,
mean absolute difference 0.000105, all finite. An isolated HVX add followed by conversion from qf16 reproduced the rounding difference:
fp16 bits `347a + 0fa0` gave `347b` on v69 and v73, `347c` on v81.

The phone must advertise `UNSIGNED_PD_SUPPORT` and actually open the session. The non-root SM8450 run used the
[unsigned loader](https://github.com/ggml-org/llama.cpp/blob/6ea86e84164929ef675bc0dbbfaef131f9117427/ggml/src/ggml-hexagon/ggml-hexagon.cpp#L2344-L2348).
The Galaxy S22 firmware and SM8475 still need the startup checks.

As of 2026-12-31, [llama.cpp](https://github.com/ggml-org/llama.cpp/blob/6ea86e84164929ef675bc0dbbfaef131f9117427/ggml/src/ggml-hexagon/CMakeLists.txt#L130-L134)
builds v73, v75, v79, v81 and v85. PR 36159 was closed for splitting. [MNN](https://github.com/alibaba/MNN/blob/87c05ce6f7c765d676e4f3c01582791f2a75b204/docs/inference/npu.md#L46-L52)
lists v69 for QNN and [requires v73](https://github.com/alibaba/MNN/blob/87c05ce6f7c765d676e4f3c01582791f2a75b204/source/backend/hexagon/htp-ops-lib/README.md#L5) for its own kernels.
[ExecuTorch](https://github.com/pytorch/executorch/blob/7899b1abb3600f9cde714508b4146264a5907e77/backends/qualcomm/serialization/qc_schema.py#L95-L97)
targets both v69 chips through QNN with 8 MB of VTCM and [offers fp16](https://github.com/pytorch/executorch/blob/7899b1abb3600f9cde714508b4146264a5907e77/backends/qualcomm/utils/utils.py#L1135-L1147).
[ONNX Runtime's QNN provider](https://github.com/onnxruntime/onnxruntime-qnn/blob/0ea261c21faf20cd281988455de342bf2cbe6092/docs/execution_providers/QNN-ExecutionProvider.md#L222-L247)
accepts HTP 68 and 69. QAIRT 2.35 and later use fp16 for floating-point operations where the SoC supports floating-point models.

## Not started: 8 bits for the chips without fp16

The matrix unit of the 7+ Gen 3 multiplies 8-bit integers right, byte for byte what an SM8850 returns. Measured on the Xiaomi Pad 7 in a process without root, at voltage level 2 and at the highest one: 6.0 and
10.4 T multiply-adds per second, DMA from memory 30 to 50 and 61 to 66 GB/s, 4 MB of on-chip memory, 4 HVX threads with together 81 and 144 G multiply-adds of fp16 per second.

What the network would take with the arithmetic int8 (its format: branch `task/int8`), calculated and not tried: 1080p, 24 to 60, per source frame, whole tiles, voltage level 2, and two products for the 16-bit
filters of the blocks 0 and 1.

| | products | GPU: sampling and output, measured | with 0.5 to 1.5 ms for HVX and DMA | the GPU alone today |
|---|---:|---:|---:|---:|
| 480-4 | 1.1 ms | 4.3 ms | 6 ms | 30 ms |
| 720-4 | 2.4 ms | about 5 ms | 9 ms | 56 ms |

The blocks 0 and 1 in fp16 on HVX would take 3 ms at 480 lines instead of 0.1.

## Speed

The published model (`rife-4.25-lite-enhanced` of 2026-12-23), 1080p, bear of DAVIS, on 2026-12-28, the same minutes for both; DSP at voltage level 2; its full-load rows are from 2026-12-30 except for 720-5 with the persistent thread (faster of two 15 s runs on 2026-12-31). The pictures: luma 63.5 dB against PyTorch, 62.7 to
63.2 with the GPU alone.

ms from the submission to the end of the work. At full load it is one new frame with one output, and the GPU runs at 1225 MHz; "24 to 60" is `bench --play 24` with the GPU at 700 MHz at most, all the
work between two frames of the film, for which there are 41.7 ms (480 of them, 240 at 360-4; none was late):

| level | | mean | P90 | P95 | P99 | max |
|---|---|---:|---:|---:|---:|---:|
| 360-4, full load | GPU alone | 3.05 | 3.31 | 3.56 | 6.48 | 10.2 |
| | GPU and DSP | **2.39** | 2.60 | 2.64 | 2.74 | 4.2 |
| 720-4, full load | GPU alone | 5.29 | 5.67 | 8.04 | 8.58 | 9.9 |
| | GPU and DSP | **3.60** | 3.79 | 3.85 | 3.95 | 4.2 |
| 720-5, full load | GPU alone | 7.64 | 9.99 | 10.3 | 10.9 | 12.5 |
| | GPU and DSP | **4.58** | 4.80 | 4.82 | 4.84 | 6.54 |
| 360-4, 24 to 60 | GPU alone | 10.6 | 13.1 | 14.0 | 16.4 | 24.3 |
| | GPU and DSP | **7.0** | 7.3 | 7.6 | 9.4 | 16.3 |
| 720-4, 24 to 60 | GPU alone | 14.8 | 18.2 | 19.3 | 22.0 | 28.2 |
| | GPU and DSP | **8.5** | 8.8 | 9.0 | 11.3 | 20.6 |
| 720-5, 24 to 60 | GPU alone | 20.3 | 23.2 | 23.7 | 26.6 | 27.9 |
| | GPU and DSP | **10.1** | 10.4 | 10.6 | 12.8 | 18.1 |

(P90 to P99 of "24 to 60": the worse one of two times 10 s.) The processor works 80 to 160 ms per second instead of 30 to 50: a thread waits for the DSP. A network with means as inputs and 4 ResConvs
in block 4, not the published one: 3.72 and 4.79 ms at full load, 720-4 and 720-5.

At 4K with 1080 lines and a network with means as inputs and 4 ResConvs in block 4, at full load, one new frame with one output, 2026-12-29:

| block | | mean | P90 | P95 | P99 | max |
|---|---|---:|---:|---:|---:|---:|
| 3 | GPU alone | 12.2 | 14.5 | 14.8 | 15.4 | 16.8 |
| | GPU and DSP | **9.0** | 9.1 | 9.1 | 9.3 | 9.6 |
| 4 | GPU alone | 15.3 | 17.7 | 18.0 | 18.9 | 20.2 |
| | GPU and DSP | **10.7** | 10.8 | 11.0 | 13.1 | 14.9 |

## Power

At the pace of a film, 24 to 60, W above the black screen alone, which took 0.57 to 0.87 W: `bench/energy.sh`, on the battery, 25 to 30 s per case, two passes in opposite order (in brackets), 2026-12-28 and 29. ms per source
frame, of which there are 41.7; none was late. 720 lines: 1080p, the published model; 1080 lines: 4K, the other network:

| level | GPU at most | | W | mean | P90 | P95 | P99 | max |
|---|---:|---|---:|---:|---:|---:|---:|---:|
| 360-4 | 700 MHz | GPU alone | 0.51 (0.59, 0.43) | 10.5 | 12.8 | 13.8 | 15.8 | 29.5 |
| | | GPU and DSP | 0.55 (0.54, 0.57) | 7.0 | 7.3 | 7.6 | 9.4 | 16.1 |
| 720-4 | 700 MHz | GPU alone | 0.67 (0.68, 0.66) | 15.0 | 17.8 | 18.8 | 20.7 | 29.5 |
| | | GPU and DSP | 0.73 (0.78, 0.68) | 8.5 | 8.8 | 8.9 | 10.0 | 17.4 |
| | 1200 MHz | GPU alone | 1.48 (1.42, 1.54) | 8.6 | 11.7 | 12.4 | 15.2 | 29.0 |
| | | GPU and DSP | 1.16 (1.04, 1.27) | 5.5 | 5.9 | 6.1 | 7.2 | 16.5 |
| 720-5 | 700 MHz | GPU alone | 1.10 (1.09, 1.10) | 20.1 | 23.0 | 23.4 | 25.0 | 31.5 |
| | | GPU and DSP | 0.96 (1.00, 0.93) | 10.1 | 10.4 | 10.9 | 12.6 | 19.0 |
| | 1200 MHz | GPU alone | 2.32 (2.27, 2.36) | 11.2 | 14.0 | 14.7 | 17.3 | 29.3 |
| | | GPU and DSP | 1.44 (1.36, 1.52) | 6.9 | 7.2 | 7.4 | 8.9 | 21.4 |
| 1080-4, 4K | 700 MHz | GPU alone | 2.30 (2.33, 2.28) | 30.2 | 33.5 | 34.3 | 36.5 | 37.6 |
| | | GPU and DSP | 2.12 (2.14, 2.11) | 20.7 | 21.6 | 22.4 | 24.2 | 25.3 |
| | 1200 MHz | GPU alone | 3.96 (3.84, 4.08) | 16.8 | 19.6 | 21.0 | 23.0 | 40.7 |
| | | GPU and DSP | 3.21 (3.24, 3.17) | 12.4 | 12.6 | 12.9 | 14.4 | 25.9 |

- At 700 MHz the DSP saves little power: 13% at 720-5, 8% at 4K, nothing at 720-4 and 360-4, where the difference is that of the passes. At 1200 MHz it saves 19 to 38%.
- 700 MHz takes less than 1200 MHz at every level, with the DSP or without it.
- What the DSP always gives is time: 26 to 50% less in the mean, 34 to 53% at P99.

## What was decided by measurements

- **Voltage level of the DSP**: 2 (SVS) for the bus and 4 (nominal) for the core, whose clock the matrix unit follows. With the core at level 2 as well it runs at 806 MHz instead of 1248, and a frame takes 15 to 25% longer. A vote for a clock
  of the matrix unit alone raises the core to the same 1248 MHz and gives the same times. A level for `bench --corner` is that of the bus, the core has two more. With level 0, the highest for both, the whole phone takes half as
  much power again for a sixth less time; level 1 takes more at 1080p and as much at 4K, and is slower.
- **B-spline and not Catmull-Rom**, though it takes 0.2 W more at 1080p and 0.6 to 1.2 W at 4K: its pictures are better ([levels.md](levels.md)).
- **Maps between the blocks in fp16.** With 8 bits the GPU samples half the bytes, which gains 2% of a frame.
- **The units stay on between two frames.** Switching them off costs 0.7 ms (clock votes) or 2.1 ms (matrix unit, whose memory is then empty) per frame and makes the chip no cooler.

## How it works

- Without a shared buffer, each GPU input ends a command buffer. The DSP worker runs the corresponding stage between submissions.
  With a shared buffer the last block consumes groups of rows as the GPU produces them.
- `HexagonNetwork` overrides `features`, `coarse_block` and `full_resolution_block` of `Network`. The GPU still computes flow correction and output.
  When linear images can share the DMA buffer they alias the maps directly. With separate images the GPU copies luma to a buffer and copies
  features and block results back into the linear images. Where the blocks read means, the GPU computes them after the DSP encoder returns.

## Convolutions on the matrix unit (HMX)

12.5 T fp16 multiply-adds per second at 1786 MHz (the GPU has 3.6); 2.5 ns per product of 32 pixels x 32 x 32 channels, 7 ns more per output tile; 8 MB of on-chip memory; DMA 80 GB/s.

- **Layout.** A row of a feature map is cut into 32 segments; a tile holds the same pixel of every segment, 32 channels each. So the neighbours of a tile's pixels are the tiles next to it: all taps of a
  3x3 filter are aligned tiles, the three of a row lie behind each other and are one product. Only at the segments' ends a lane has to move by one; HVX writes these columns next to the row.
- Layers with 16 channels fill half a tile: two neighbouring pixels are one of 32 channels. Stored shifted by a pixel, a 3x3 filter needs 6 products instead of 9. The first layer has 7 filters for the 7
  positions of its window in a tile of 32 columns. The residual of a ResConv is a 1 on the filter's diagonal. `filters.h`; `tests/test_hexagon_filters.py` checks them without a phone.
- Encoder, full-resolution block and coarse blocks with 48 rows or more advance all layers together, a few rows apart, so a map needs the memory of 9 to 16 rows. The filters stream through what the maps
  leave over, in the order of the layers.
- One thread drives HMX, up to eight run HVX (bias, leaky ReLU, layout), three DMA. Each has its own list, made once at load; a row has flags that say what is done, there are no barriers.
- What cost the most time until it was found: scalar code between two products counts in full; the load that confirms a finished row stops the thread for 0.2 us, so it is done every 8 rows; HVX
  work listed too early makes all threads sit in front of a row that is not there yet; HVX loops over two maps need four vectors from load to store by hand, else the compiler fills no latency.

A picture must be 512 to about 2000 columns wide with its padding, and its maps and the largest layer must fit the on-chip memory. `Hexagon::fits` asks the DSP; pictures without room are computed by the
GPU alone. In 8 MB there is room for 1080 lines of a 4K video (16:9), tried with the network with means. With the longer row buffers on v69 and later, in 4 MB, tried on the OnePlus 15 with `bench --on-chip`, the published model at 1080p has room at 360 lines, at the same speed (2.43 ms
per new frame and output, P99 2.77), and none at 720 lines: those need 6 MB (3.71 ms at 720-4 and 5.14 at 720-5, as with 8 MB). `bench` then says `"room": false` and computes with the GPU alone.

## Where the instructions are documented

Qualcomm's HMX manual is not used: its terms exclude this use. Everything comes from code with an open license or from measurements.

| use | source |
|---|---|
| v68 converted stores and controls | kvark/npu (MIT), linked above |
| HMX instructions and their syntax for newer chips | LLVM, clang/lib/Headers/hmx_hexagon_protos.h (Apache-2.0) |
| their encodings, which `rt.h` writes as numbers: the released LLVM 23 does not know HMX yet | LLVM, llvm/lib/Target/Hexagon/HexagonDepInstrInfo.td at 68cfe8c439c0 (Apache-2.0) |
| tile layout of maps and filters, `:deep` products over several tiles, scale table with `mxmem2`, `mxmem(...):after.hf = acc` | ggml, src/ggml-hexagon/htp/hmx-utils.h (MIT) |
| the store without `:retain` clears the sums | the two forms in LLVM's header; the results stay right |
| after a pause clear twice and load the scales twice | MNN, im2col_convolution_fp16.cc (Apache-2.0) |
| `syncht` between HVX stores and an HMX read or a DMA transfer | MNN, `hmx_store_fence`; without it before DMA rows went wrong |
| descriptor of a 2D DMA transfer, `dmstart`, `dmlink`, `dmpoll` | ggml, dma-queue.h |
| a load of the last tile returns when HMX has written all rows before it; HMX without power loses the on-chip memory; rates | own probes |

HVX traps: LLVM turns a loop that copies vectors into a call to `memcpy`, which reads the on-chip memory a register at a time: a row of luma took 27,500 cycles instead of 650, so the build has `-fno-builtin`;
a difference near zero that stays in the qf16 format becomes garbage two operations later, so every result goes back to fp16; `-fno-strict-aliasing`, because vectors and scalars share memory;
a dma-buf is imported without a dedicated allocation (with one the driver refuses it).
