# rife.cpp for ComfyUI

A node that gives a video more frames: `video` > `RIFE frame interpolation (rife.cpp)`. It takes and returns `IMAGE`; between N frames it computes new ones, (N - 1) * factor + 1 in all, like other nodes of this kind.
Any factor works: 3.75 makes 60 frames per second of 16.

1. Copy this folder to `ComfyUI/custom_nodes/rife-cpp`.
2. Install the Python package into the Python of ComfyUI: `python -m pip install rife_cpp-<version>-py3-none-<system>.whl`, from the releases, or [from the source code](../python/README.md).

It runs on the GPU that ComfyUI uses, with a current driver; tested on NVIDIA. If Vulkan does not have that GPU, it takes the first one. The model is in the package.
With `backend` set to `cuda` the same pictures, but for rounding, are computed through CUDA, on NVIDIA GPUs from the RTX 20 series on ([docs/cuda.md](../docs/cuda.md)).
