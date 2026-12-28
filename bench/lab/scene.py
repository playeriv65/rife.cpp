"""Two made-up frames of 1920 x 1080 for the package, so that nobody's film is in it: python bench/lab/scene.py <folder>, then bench/clip.py '<folder>/%d.ppm'

A textured ground that pans, a plate that turns and comes closer. Nothing thin or repeated: there rounding to fp16 alone moves the picture, and a right GPU would
look wrong."""

import math
import sys
from pathlib import Path

import numpy as np

sys.path.append(str(Path(__file__).resolve().parents[2] / 'tools'))
from check import noise

W, H = 1920, 1080


def texture(x, y, seed):
    x, y = np.round(x).astype(np.int64), np.round(y).astype(np.int64)
    layers = [(2, 96), (1, 21), (1, 6)]
    return sum(n * noise(x, y, cell, seed + i) for i, (n, cell) in enumerate(layers)) // 4


def frame(n):
    y, x = np.mgrid[0:H, 0:W].astype(np.float64)
    ground = np.stack([texture(x - 17 * n, y + 6 * n, 10 * c) for c in range(3)], 2)
    angle, size = math.radians(4 * n), 1 + 0.02 * n
    u, v = x - 760 - 26 * n, y - 520 + 11 * n
    p, q = (math.cos(angle) * u + math.sin(angle) * v) / size, (math.cos(angle) * v - math.sin(angle) * u) / size
    plate = np.stack([texture(p, q, 100 + 10 * c) for c in range(3)], 2)
    inside = (abs(p) < 330) & (abs(q) < 240)
    return np.where(inside[..., None], 255 - plate // 2, ground).astype(np.uint8)


if __name__ == '__main__':
    folder = Path(sys.argv[1])
    folder.mkdir(parents=True, exist_ok=True)
    for n in range(2):
        (folder / f'{n}.ppm').write_bytes(b'P6 %d %d 255\n' % (W, H) + frame(n).tobytes())
