# What drivers demand of us

Two lists, kept apart. The first has what a specification or the maker's documentation says: the driver is right, and code that ignores it is our fault. The second has what no document announces or what contradicts one: there we give way to a driver, against our own choice.
An entry of the second names the device, the driver, what it does, and what we do about it. It moves or goes when the maker documents or repairs it. These rules hold on every GPU; no device is asked for by its name.

## Documented limits

| what | who says so | what we do |
|---|---|---|
| Push constants: Vulkan guarantees 128 bytes, [256 from Vulkan 1.4 on](https://docs.vulkan.org/spec/latest/appendices/versions.html). Samsung's driver has 128 | Vulkan | No kernel takes more than 128. Our convolutions once took 192, so 0.2.3 refuses such drivers. The tests run with the guaranteed minimum of every limit |
| Push constants may not be indexed with a number that differs between the lanes of a wave. NVIDIA and AMD let it pass, an Adreno 840 computes wrongly | Vulkan | No kernel does it |
| Parameters of a CUDA kernel: [32764 bytes from Volta, CUDA 12.1 and driver R530 on](https://developer.nvidia.com/blog/cuda-12-1-supports-large-kernel-parameters), 4096 before | NVIDIA | We stay at 4096, for the reason in the second list |
| A value that becomes fp16 may be cut off instead of rounded. NVIDIA cuts off | SPIR-V | The kernels declare `RoundingModeRTE` ([right numbers](vulkan.md#right-numbers)) |
| Matrices only have the shapes that the driver lists | Vulkan | One rule chooses from the list ([matrix steps](vulkan.md#channels-cut-into-matrix-steps)) |
| The driver chooses how many lanes a wave has unless it is asked. Samsung's Xclipse 940 takes 64, at half the speed | Vulkan | The engine asks for 32 there ([phones](android.md#phones-and-tablets-of-a-device-farm)) |
| A video buffer of Android names the ways in which it can be sampled. Linear filtering and colour between the pixels may be missing | Vulkan | The engine takes what the buffer offers; the samples are the same |
| Windows resets a GPU that does not answer for [2 seconds](https://learn.microsoft.com/windows-hardware/drivers/display/timeout-detection-and-recovery) | Microsoft | `VK_ERROR_DEVICE_LOST` is an error like any other |

## Unexpected behaviour

| device and driver | what it does | what we do |
|---|---|---|
| GeForce RTX 3070 Ti Laptop, Windows, 576.80 | `cuModuleLoadData` refuses the whole file of kernels with error 200, `device kernel image is invalid`, if one kernel has too many parameters: 4112 bytes load, 8192 do not. NVIDIA documents 32764. Linux takes them. Found on 2027-01-02, in 0.2.3 too | Weights lie in constant memory (`<kernel>_weights`) on every system. `build.py` stops at a kernel with more than 4096 bytes |
| Intel, Windows | [Can crash](https://www.intel.com/content/www/us/en/support/articles/000103625/graphics.html) if `vkGetPipelineCacheData` overlaps `vkCreateComputePipelines` | The cache is read while nothing compiles |
| Quadro RTX 6000, 550.120 | Multiplies fp16 pairs from uniform buffers wrongly, 40 dB | The kernels per pixel sum up in fp32 on NVIDIA (`FP32` in `common.slang`) |
| NVIDIA, 550.120 and 595.58 | Sums in arrays in nested loops of WGSL come out wrong | Slang unrolls these loops |
| L40S and H100, 580.196.11 | An image over the memory of a buffer stays as it was cleared, or its samples are wrong without `VK_IMAGE_USAGE_STORAGE_BIT` | Cleared through the buffer, and always with that usage ([images over a buffer](vulkan.md#images-over-the-memory-of-a-buffer)) |
| Adreno with matrix steps | Its compiler crashes at matrix kernels that went through `spirv-opt`, and fails at matrix loads across a loop iteration. fp16 members of uniform buffers are read wrongly, without an error | Kernels are compiled with `-O0`, and have neither |
| Adreno 840 | Reserves too little for an array in group memory whose length is computed from specialization constants | The length is a constant of its own |
| Adreno 732, 762.36 | Kernels with more than 8 KB of filter in a uniform buffer wrote nothing, without an error. A small kernel with 16 KB is right | These layers take launches of 8 or 16 output channels |
| Mali, r44p1 | Refuses a function that gets an array and changes it. Arm's offline compiler 2026.5 crashes there | No kernel has one |
| Arm | Gives a wrong pitch for a linear image with a single row | Such images have two rows |
| PowerVR, 25.1 | Crashes when it reads its own cache after `bench --tune` | The engine drops the file after such a start |
| Mesa 25.2 | Crashes in kernels whose first lane is idle. 23.2 and 26.2 run them | Ubuntu 24.04 needs another Mesa for the tests |
