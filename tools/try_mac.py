"""The installed Python package on a Mac, on two pictures that it makes itself, against what PyTorch computes (tests/reference.py): tools/try_mac.py <model.gguf> [vulkan]

Writes the pictures and the one between them as .ppm and .png, for the C library and the program to compare with. Needs torch, gguf and pillow beside the package."""

import sys
from pathlib import Path

import numpy as np
import rife
import torch
from PIL import Image

sys.path.append(str(Path(__file__).resolve().parents[1] / 'tests'))
from reference import Reference  # noqa: E402

y, x = np.mgrid[:270, :480]
a, b = (
    np.stack([120 + 80 * np.sin((x - 4 * i) / 9 + c) * np.cos(y / 11) for c in range(3)], -1).astype(np.uint8)
    for i in (0, 1)
)
network = Reference(sys.argv[1])
network.levels = [(0, 4)]
planes = ([torch.from_numpy(p[..., c].copy()) / 255 for c in range(3)] for p in (a, b))
right = network.planes(*planes, 0.5, 0, shared=True, rgb=True, full_range=True)
right = np.stack([(p.clamp(0, 1) * 255).round().byte().numpy() for p in right], -1)

for backend in ('metal', *sys.argv[2:]):
    made = rife.Interpolator(level='full-5', backend=backend)(a, b)
    db = 10 * np.log10(255**2 / max(np.mean((made - right.astype(float)) ** 2), 1e-9))
    print(f'Python, {backend} on {rife.devices(backend)[0].name}: {db:.1f} dB from PyTorch')
    assert db > 55

# What the C library and the program compute with what they choose by themselves
for name, picture in (('a', a), ('b', b), ('middle', rife.Interpolator()(a, b))):
    for end in ('ppm', 'png'):
        Image.fromarray(picture).save(f'{name}.{end}')
