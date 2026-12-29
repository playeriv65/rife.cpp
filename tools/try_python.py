"""The installed Python package on two pictures that it makes itself; writes them, and what the first device of Vulkan (middle)
and the processor compute between them, as .ppm and .png for the other packages to compare with."""

import numpy as np
import rife
from PIL import Image

y, x = np.mgrid[:180, :320]


def picture(i):
    return np.stack([120 + 80 * np.sin((x - 4 * i) / 9 + c) * np.cos(y / 11) for c in range(3)], -1).astype(np.uint8)


made = {'a': picture(0), 'b': picture(1)}
for name, device in (('middle', 0), ('processor', -1)):
    made[name] = rife.Interpolator(device=device)(made['a'], made['b'])
    error = abs(made[name] - picture(0.5).astype(float)).max()
    print('Python', rife.devices()[device].name, 'largest error', error)
    assert error < 8
for name, p in made.items():
    for end in ('ppm', 'png'):
        Image.fromarray(p).save(f'{name}.{end}')
