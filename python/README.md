# rife-cpp

New pictures between the pictures of a video, computed by the network RIFE: the Python package of [rife.cpp](https://github.com/playeriv65/rife.cpp). Runs on GPUs with a current driver, tested on NVIDIA and AMD, or on the processor; no PyTorch, nothing to compile. The model is in the package.

```python
import rife

between = rife.Interpolator()  # level='quality', the first GPU that works
middle = between(first, second)  # arrays [height, width, 3] in RGB: uint8, uint16, or floats from 0 to 1
later = between(first, second, time=0.75)

for picture in between.frames(pictures, factor=2.5):  # a whole video, 24 to 60 frames per second; cuts are kept
    ...
```

For Windows (x64 and ARM64), Linux (x64 and ARM64, glibc 2.28 or later) and, from the release after 0.2.3, macOS 13 or later on Apple processors; Python 3.10 or later:

```
python -m pip install rife-cpp
```

The files on PyPI carry [provenance](https://docs.pypi.org/attestations/): each was built and published by the release workflow of this repository. The same wheels are in the [releases](https://github.com/playeriv65/rife.cpp/releases/latest). From the source code, beside its folder:

```
curl -LO --output-dir rife.cpp/models https://github.com/playeriv65/rife.cpp/releases/download/models-20261230/rife-4.25-lite-enhanced-20261223.gguf
python -m pip install ./rife.cpp/python
```

In a stream every picture is used twice or more. `between.picture` copies it once, straight to where the GPU reads it, which starts on it while you do something else; `array` is free again when it returns. `bgr=True` is for pictures of OpenCV, and `out` for memory that is there already:

```python
now = between.picture(array, bgr=True)
between(before, now, 1 / 3, out=first)
between(before, now, 2 / 3, out=second)
```

The package has types, for mypy and editors. Free-threaded Python works, 3.14t and 3.15t (beta) on Linux, and the GIL stays off.

Pictures with 8 bits are the fastest. Floating point is computed with 16 bits. Memory that has been used before, as `out`, saves the time in which the system makes new one.

Any number of pictures may be alive; the GPU holds the last three, the others are in the computer's memory. `rife.Picture(array)` is a copy that no Interpolator has yet, for programs that make their pictures before it.

Tensors of PyTorch work as well and give tensors. On an NVIDIA GPU from the RTX 20 series on they stay there: without `backend` and `device` the first picture chooses, and a tensor on such a GPU takes the backend `cuda` on that GPU (x64). Everything else takes Vulkan. The choice stays: later pictures from the computer's memory or from another GPU are copied to it and their results back. Vulkan takes tensors on its own GPU there too, with one copy inside of it. Where they have to go through the computer's memory because the network is on another GPU, one warning says so.

`rife.devices()` lists the GPUs, and last the processor: `rife.Interpolator(device=-1)` computes with it, and so does an
Interpolator without `device` where no GPU runs the engine. A named `backend` or `device` is what computes.

`rife.Interpolator(backend='cuda')` computes the same pictures, but for rounding, through CUDA, on NVIDIA GPUs from the RTX 20 series on, on x64; `device` is then the number that CUDA gives the GPU.

Apache-2.0; the weights are MIT, from [Practical-RIFE](https://github.com/hzwer/Practical-RIFE) with copyright by hzwer.
