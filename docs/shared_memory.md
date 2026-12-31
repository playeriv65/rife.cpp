# Frames in the memory of the GPU, for Vulkan

Players, capture programs and programs with networks have their pictures in video memory already. They hand them over as they are, in and out: nothing goes through the memory of the computer, whatever the format, the flags or
the maker of the GPU. Android has its own kind of buffer ([android.md](android.md)).

| what the program has | what it gives | copies inside of the GPU |
|---|---|---|
| texture of Direct3D 11 | `RIFE_D3D11_TEXTURE`, the `ID3D11Texture2D*`, and the slice of an array | none if it was made with `MISC_SHARED` and `MISC_SHARED_NTHANDLE`, else 1. NV12 and P010, as decoders leave them: 1 on AMD, 2 elsewhere |
| texture of Direct3D 12 | `RIFE_D3D12_RESOURCE`, the `ID3D12Resource*` and an `ID3D12Fence*` | none if its heap has `D3D12_HEAP_FLAG_SHARED`, else 1. NV12 and P010: none only on AMD |
| any address of CUDA, tensors of PyTorch | in `rife_frame.plane` and `rife_output.plane`, like memory of the computer | 1 |
| memory that Vulkan or CUDA exports | `RIFE_OPAQUE_FD` on Linux, `RIFE_OPAQUE_WIN32` on Windows | none |
| dma-buf of Linux, rows only | `RIFE_DMA_BUF`; tiled ones (a DRM modifier) are refused | none |

Formats of textures: RGBA8, BGRA8 (also sRGB and typeless, whose bits are taken as they are), RGB10A2, RGBA16F, NV12, P010. The library asks a texture of Direct3D for its size and format.

```c
rife_memory_info info = {0};
info.kind = RIFE_D3D11_TEXTURE, info.handle = (intptr_t)texture;
rife_memory* memory = rife_import_memory(r, &info);  // once for a texture or an array; NULL: rife_error()

rife_shared use = {memory, slice};
rife_frame frame = {0};
frame.id = number, frame.shared = &use;              // an output takes one too
```

- **GPU**: that of the network must be the one that has the memory: `options.gpu = rife_gpu_of_adapter(&desc.AdapterLuid)`, or compare `rife_gpu_id`, its UUID.
- **Direct3D 11** needs no fence. What the immediate context got before the call comes before the copy, and what it gets after the call comes after the new picture. The library uses that context during calls and switches on its protection for several threads (`ID3D11Multithread`). Windows 10 from version 1703 on.
- **Direct3D 12**: textures are in `D3D12_RESOURCE_STATE_COMMON` during the calls. `wait` is the value of the fence when a frame is written, `signal` the one that it gets when an output is there; without a fence frames are finished before the call and outputs when it returns.
- **CUDA addresses**: everything that writes a frame is finished before the call, and the output when it returns; the same as with the backend `cuda` ([cuda.md](cuda.md)). All of one network are in one context of CUDA.
- **Exported memory**: the fence is a timeline semaphore of Vulkan. Images are in `VK_IMAGE_LAYOUT_GENERAL`, given away to `VK_QUEUE_FAMILY_EXTERNAL`, have optimal tiling and an allocation of their own (`VkMemoryDedicatedAllocateInfo`); buffers have none. For rows, including linear dma-buf, the producer must use the same Vulkan device and driver
  (matching `deviceUUID` and `driverUUID`), release to `VK_QUEUE_FAMILY_EXTERNAL` before handing off a frame and acquire from it before reading the output.
  A zero modifier specifies the layout only. Finish writes before the call or supply the timeline semaphore and its value. Outputs in them need `written`.
- A frame may be written again when the call returns. The processor waits for fences, two seconds at most: work on the GPU that waits in vain could never be taken back.

## Speed and tests

Milliseconds with the pictures in the computer's memory, shared without a copy, and copied inside of the GPU: [numbers.md](numbers.md#frames-in-the-memory-of-the-gpu-ms).

Tested: on 2026-12-30 Direct3D 11 and 12 on a Radeon 780M (Windows, driver 26.12.1), every format shared and as a slice of an array without flags, in and out; CUDA and opaque descriptors on a Quadro RTX 6000 (Linux, driver 550.120); dma-buf with Mesa's Vulkan for the CPU.
`tests/test_shared_memory.py` and `bench/direct3d.cpp` compare every format with the way through the computer's memory, bit for bit (RGBA16F to one step of its 11 bits), with a writer that comes late. `direct3d MODEL` on Windows tests, `direct3d MODEL 1080 NV12` times.

NVIDIA's driver places the two planes of a texture of Direct3D otherwise than those of an image of Vulkan. So they are copied plane by plane into textures with one plane, which are the same everywhere; `RIFE_LACKS=planes` in a build with `RIFE_FAULTS`, or `direct3d MODEL planes`, does that on AMD too.
