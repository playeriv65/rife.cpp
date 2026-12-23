# rife-cpp

New pictures between the pictures of a video, computed by the network RIFE. Runs on any GPU with Vulkan 1.3 (NVIDIA, AMD, Intel); no CUDA, no PyTorch, nothing to compile. The model is in the package.

```python
import rife

between = rife.Interpolator()  # quality='fastest' ... 'best', device=0
middle = between(first, second)  # arrays [height, width, 3] in RGB: uint8, uint16, or floats from 0 to 1
later = between(first, second, time=0.75)

for picture in between.frames(pictures, factor=2.5):  # a whole video, 24 to 60 frames per second; cuts are kept
    ...
```

Tensors of PyTorch work as well and give tensors. `rife.devices()` lists the GPUs.

Apache-2.0; the weights are MIT, from [Practical-RIFE](https://github.com/hzwer/Practical-RIFE) with copyright by hzwer.
