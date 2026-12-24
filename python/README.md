# rife-cpp

New pictures between the pictures of a video, computed by the network RIFE. Runs on GPUs with Vulkan 1.3 and 16-bit floating point, tested on NVIDIA and AMD; no PyTorch, nothing to compile. The model is in the package.

```python
import rife

between = rife.Interpolator()  # quality='fastest' ... 'best', device=0
middle = between(first, second)  # arrays [height, width, 3] in RGB: uint8, uint16, or floats from 0 to 1
later = between(first, second, time=0.75)

for picture in between.frames(pictures, factor=2.5):  # a whole video, 24 to 60 frames per second; cuts are kept
    ...
```

In a stream every picture is used twice or more. As a `rife.Picture` it goes to the GPU once; `bgr=True` is for those of OpenCV, and `out` for memory that is there already:

```python
now = rife.Picture(array, bgr=True)
between(before, now, 1 / 3, out=first)
between(before, now, 2 / 3, out=second)
```

Tensors of PyTorch work as well and give tensors. `rife.devices()` lists the GPUs.

`rife.Interpolator(backend='cuda')` computes the same pictures through CUDA, on NVIDIA GPUs from the RTX 20 series on; `device` is then the number that CUDA gives the GPU. Tensors on that GPU stay there: nothing is copied to the computer's memory and back.

Apache-2.0; the weights are MIT, from [Practical-RIFE](https://github.com/hzwer/Practical-RIFE) with copyright by hzwer.
