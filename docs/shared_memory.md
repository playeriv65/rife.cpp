# Frames in the memory of the GPU, for Vulkan on Linux

Players, capture programs and programs with networks have their pictures in video memory already. `rife_frame.shared` and `rife_output.shared` name such memory: the first kernel of a frame reads it, the last one of an
output writes it, and nothing is copied. On cards with memory of their own that is most of the time (measurements below). For CUDA alone the backend `cuda` is simpler: it takes pointers ([cuda.md](cuda.md)). Android has its own kind of
buffer ([android.md](android.md)).

| kind | made with |
|---|---|
| `RIFE_OPAQUE_FD` | Vulkan (`VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT`), or CUDA (`cuMemCreate`, `cuMemExportToShareableHandle`) |
| `RIFE_DMA_BUF` | any driver of Linux, rows only; tiled ones (a DRM modifier) are refused |

Tested on 2026-12-29: opaque descriptors of Vulkan and CUDA on a Quadro RTX 6000 (Linux, driver 550.120), dma-buf and opaque descriptors with Mesa's Vulkan for the CPU.

One new frame on that Quadro, from the call to its return, at the level `balanced` (ms, mean and 99th percentile, 2026-12-29):

| video | in the computer's memory | shared |
|---|---|---|
| 1080p BGRA8 | 3.85, 7.38 | 1.73, 2.15 |
| 1080p NV12 | 3.11, 3.51 | 1.53, 1.92 |
| 4K BGRA8 | 10.98, 11.96 | 2.90, 3.29 |
| 4K NV12 | 6.53, 7.27 | 2.48, 3.00 |

While other programs kept the processors busy, the way through the computer's memory took up to 1.8 times as long, the shared one up to 1.08 times.

```c
rife_memory_info info = {0};
info.kind = RIFE_OPAQUE_FD, info.format = RIFE_BGRA8, info.width = 1920, info.height = 1080, info.size = bytes_of_the_allocation;
info.handle = memory_fd, info.fence = semaphore_fd;  // both may be closed after the import
rife_memory* memory = rife_import_memory(r, &info);                            // once per texture; NULL: rife_error()

rife_shared use = {memory, wait};                                              // what writes the frame signals this value
rife_frame frame = {0};
frame.id = number, frame.shared = &use;
```

- **GPU**: that of the network must be the one that has the memory: `rife_gpu_id` is its UUID.
- **Fence**: one that counts, a timeline semaphore of Vulkan. The call begins when it has reached `wait` and gives an output the value `signal`. A
  frame may be written again when the call returns. The processor waits, for two seconds at most: work on the GPU that waits in vain could never be taken back.
- **State**: images are in `VK_IMAGE_LAYOUT_GENERAL` meanwhile, given away to `VK_QUEUE_FAMILY_EXTERNAL`. Images of Vulkan have optimal tiling and an
  allocation of their own (`VkMemoryDedicatedAllocateInfo`), buffers have none.
- **Outputs** in textures need `written`, and a texture that compute shaders may write.

`tests/test_shared_memory.py` compares every format with the way through the computer's memory, bit for bit (RGBA16F to one step of its 11 bits), with a writer that comes late.
