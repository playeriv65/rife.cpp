"""Two pictures and the one between them that PyTorch computes with fp32, for RifeTests.swift: swift/Tests/expected.py <model.gguf> <folder>

<folder>/<format>.raw holds all three, without space between the rows: BGRA, or Y and then U and V in turns."""

import sys
from pathlib import Path

import numpy as np
import torch

ROOT = Path(__file__).resolve().parents[2]
sys.path += [str(ROOT / folder) for folder in ('tests', 'tools', 'python')]
from reference import Reference  # noqa: E402
from test_engine import pictures, untrained  # noqa: E402

W, H = 482, 270  # rows of a pixel buffer end with unused bytes at this width


def main():
    model, out = sys.argv[1], Path(sys.argv[2])

    def between(a, b, model=model, **options):
        network = Reference(model)
        network.levels = [(0, 4)]
        made = network.planes(*([torch.from_numpy(p) / 255 for p in x] for x in (a, b)), 0.5, 0, shared=True, **options)
        return [(p.clamp(0, 1) * 255).round().byte().numpy() for p in made]

    a, b = (list(p) for p in pictures(2, H, W, grain=0.1))
    opaque = np.full((H, W), 255, np.uint8)
    colours = untrained(out / 'colours.gguf', structure={'colours': 3})  # a network that sees RGB
    for name, path in (('BGRA', model), ('colours', colours)):
        frames = [np.stack([*x[::-1], opaque], -1) for x in (a, b, between(a, b, path, rgb=True, full_range=True))]
        (out / f'{name}.raw').write_bytes(b''.join(x.tobytes() for x in frames))

    a, b = ([y, *(c[::2, ::2].copy() for c in uv)] for y, *uv in (a, b))
    for name, options in (('420v', {}), ('420f', {'full_range': True, 'chroma_location': 1})):
        frames = [y.tobytes() + np.stack([u, v], -1).tobytes() for y, u, v in (a, b, between(a, b, **options))]
        (out / f'{name}.raw').write_bytes(b''.join(frames))


if __name__ == '__main__':
    main()
