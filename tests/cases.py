"""The networks and pictures that every engine computes: Vulkan, CUDA, Metal and the processor in test_engine.py, the browser in test_web.py. One list and one reference,
so that nothing is made for one engine and forgotten in another. What an engine does not have yet stands in EXCEPTIONS and nowhere else."""

import functools
import inspect
import tempfile
from pathlib import Path
from typing import NamedTuple

import numpy as np
import pytest
import torch
from conftest import ABOUT, random_state
from convert import layers, write
from reference import ALL_PARTS, Flow, Reference

# Of what the network reads only the luma has full resolution; and every block reads means over the pixels of its grid
LUMA_ONLY = {'feature_stride': 2, 'image_stem': True, 'output_stride': 4}
AVERAGED = {**LUMA_ONLY, 'area_inputs': True}


class Case(NamedTuple):
    structure: dict  # of `untrained`
    h: int
    w: int
    lines: int = 0  # network_height
    yuv: bool = False  # 4:2:0, limited range, colours in the middle of 2 x 2 pixels; else R, G, B
    limit: float = 55  # dB to the reference, the same for every engine


# Frames that are the network's picture, that do not fill it, and larger ones
CASES = {
    'lite, whole': Case({}, 128, 256),
    'lite': Case({}, 101, 203),
    'lite, reduced': Case({}, 513, 300, 120, yuv=True),
    'luma only': Case(LUMA_ONLY, 101, 203),
    'luma only, reduced': Case(LUMA_ONLY, 513, 300, 120, yuv=True),
    'averages': Case(AVERAGED, 101, 203),
    'averages, reduced': Case(AVERAGED, 513, 300, 120, yuv=True),
    'wider filter': Case({**AVERAGED, 'reduction_width': 1.2}, 513, 300, 120),
    'rgb': Case({'colours': 3}, 101, 203),
    'rgb, reduced': Case({'colours': 3}, 513, 300, 120, yuv=True),
}
PARTS_OFF = ALL_PARTS, 0  # the network alone, and with all parts of the engine
CALLS = [(level, t) for level in (0, 1) for t in (0.5, 0.2)]

# (engine, case): 'what is missing, since when'. Engines: vulkan, cuda, metal, processor, webgpu. The case has to fail there: once it works, its line goes
EXCEPTIONS = {}


def untrained(path, push=0, seed=0, structure=None, **options):
    """The architecture of 4.25.lite, with fewer and dilated ResConvs. `push`: a motion along x that it always adds, in 1 / 32 pixels. `structure`: random_state"""
    structure = {'resconvs': 3, **(structure or {})}  # of the last block
    for key in OF_THE_FILE:
        if key in structure:
            options[key] = structure.pop(key)
    dilations = [[1, 2, 3]] * 4 + [[1] * structure.pop('resconvs')]
    tensors = layers(random_state((192, 128, 96, 64, 24), [len(d) for d in dilations], seed, **structure))
    flow = tensors['block.0.last.bias'].view(13, 4)
    flow[0] -= push / 2
    flow[2] += push / 2
    levels = [(0, 3), (0, 4)]
    write(path, tensors, 'untrained', [32, 16, 8, 4, 1], dilations, 'bspline9', levels, **ABOUT, **options)
    return path


FOLDER = tempfile.TemporaryDirectory()  # of the model files
# Kinds of network: options of convert.write, and all others of random_state
OF_THE_FILE = 'area_inputs', 'reduction_width'
KINDS = {*OF_THE_FILE, *inspect.signature(random_state).parameters} - {'widths', 'resconvs', 'seed'}


def pictures(n, h, w, grain=0.0):
    """Smooth pictures that move by (3, -5) pixels, uint8 [3, h, w]. grain: with this much noise, which moves with them: then every tap of a filter counts"""
    g = torch.Generator().manual_seed(1)
    big = torch.nn.functional.interpolate(
        torch.rand(1, 3, h // 16 + 8, w // 16 + 8, generator=g), size=(h + 64, w + 64), mode='bicubic'
    )
    big = big + grain * (torch.rand(big.shape, generator=g) - 0.5)
    big = (big.clamp(0, 1) * 255).round().byte()[0].numpy()
    return [np.ascontiguousarray(big[:, 3 * i : 3 * i + h, 60 - 5 * i : 60 - 5 * i + w]) for i in range(n)]


def psnr(made, expected, most):
    """Of planes with codes up to `most` against planes from 0 to 1"""
    errors = [(m.astype(float) - np.round(e.numpy() * most)).ravel() for m, e in zip(made, expected, strict=True)]
    return 10 * np.log10(most**2 / max((np.concatenate(errors) ** 2).mean(), 1e-9))


def as_video(planes):
    """The same as limited-range planes with colour of half the size"""
    r, g, b = planes
    return [(16 + r * (219 / 255)).astype(np.uint8), *(np.ascontiguousarray(x[::2, ::2]) for x in (g, b))]


def frames(case):
    return [as_video(p) if case.yuv else list(p) for p in pictures(2, case.h, case.w)]


@functools.cache
def model_of(name):
    return untrained(Path(FOLDER.name) / f'{name}.gguf', structure=CASES[name].structure)


@functools.cache
def expected(name, off, half):  # half: for the cache, Flow.HALF is one thing on GPUs and another on the processor
    case = CASES[name]
    a, b = ([torch.from_numpy(p) / 255 for p in film] for film in frames(case))
    options = {'lines': case.lines, 'rgb': not case.yuv, 'chroma_location': 1, 'off': off}
    return [Reference(model_of(name)).planes(a, b, t, level, **options) for level, t in CALLS]


def compare(request, engine, name, make):
    """make(model file, case, frames, PARTS_OFF): the new frames of CALLS for each of these parts; once more for every other way in which the engine can compute them"""
    if missing := EXCEPTIONS.get((engine, name)):
        request.node.add_marker(pytest.mark.xfail(strict=True, reason=missing))
    case = CASES[name]
    runs = list(make(model_of(name), case, frames(case), PARTS_OFF))
    assert runs and len(runs) % len(PARTS_OFF) == 0
    for i, made in enumerate(runs):
        off = PARTS_OFF[i % len(PARTS_OFF)]
        db = [psnr(m, e, 255) for m, e in zip(made, expected(name, off, Flow.HALF), strict=True)]
        print(engine, name, i, *(f'{v:.2f}' for v in db))
        assert min(db) > case.limit, (i, off, dict(zip(CALLS, db, strict=True)))


WIDTHS = (482, 854, 1366, *range(2, 67))


def width_model(path):
    """A small B-spline network for the many sizes of coefficient images."""
    write(path, layers(random_state((32, 16), 2)), 'small', [4, 2], output_filter='bspline9', levels=[(0, 1)], **ABOUT)
    return path


def width_frames(w, bits, sub):
    most = 2**bits - 1
    return [
        [
            np.ascontiguousarray(np.rint(p[::step, ::step] * (most / 255)), dtype=np.uint8 if bits == 8 else np.uint16)
            for p, step in zip(picture, (1, 1 + sub, 1 + sub), strict=True)
        ]
        for picture in pictures(2, 16, w)
    ]


def check_width(net, films, made, bits, rgb):
    most = 2**bits - 1
    a, b = ([torch.from_numpy(p.astype(np.float32)) / most for p in f] for f in films)
    expected = net.planes(a, b, rgb=rgb, full_range=True, bits=bits, off=ALL_PARTS)
    assert psnr(made, expected, most) > 52, (a[0].shape, bits, rgb)
