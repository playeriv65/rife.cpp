"""The pictures between two pictures, computed by the network RIFE on a GPU with Vulkan.

  import rife
  between = rife.Interpolator()
  middle = between(first, second)
  for picture in between.frames(pictures, factor=2.5):
      ...

A picture is an array [height, width, 3] in RGB with uint8, uint16, or floating point from 0 to 1. The new ones have the same type. Tensors of PyTorch are taken as
well and give tensors; this package does not need PyTorch."""

import functools
import itertools
import math
import operator
import sys
import threading
from collections import deque
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import NamedTuple

import numpy as np

from .library import BGR, PARTS, RGB, Error, Library, Video, frame

__all__ = ['PARTS', 'QUALITIES', 'Error', 'Interpolator', 'Picture', 'count', 'devices']

HERE = Path(__file__).parent
MODEL = HERE / 'rife-4.25.lite-exits.gguf'
QUALITIES = ('fastest', 'fast', 'balanced', 'high', 'best')
NEAR = 1e-3  # of the time between two pictures: the picture itself is taken
CUT, SAME = 0.7, 1  # limits for rife_compare, src/core/compare.h
IDS = itertools.count()


@functools.cache
def loaded():
    return Library(HERE / {'win32': 'rife.dll', 'darwin': 'librife.dylib'}.get(sys.platform, 'librife.so'))


class Device(NamedTuple):
    name: str
    uuid: str


def devices():
    """The GPUs, the best one first; their places in the list are what `Interpolator(device=...)` takes"""
    return [Device(*gpu) for gpu in loaded().gpus()]


def count(pictures, factor):
    """How many pictures `Interpolator.frames` makes of so many"""
    return max(0, math.ceil((pictures - 1 + NEAR) * factor))


class Picture:
    """A copy of a picture for an Interpolator, which takes it to the GPU once, however often it is used. `bgr`: blue comes first, as in OpenCV"""

    def __init__(self, source, bgr=False):
        self.source = source
        torch = sys.modules.get('torch')
        self.torch = torch if torch and isinstance(source, torch.Tensor) else None
        array = source.detach().cpu().numpy() if self.torch else np.asarray(source)
        self.dtype = array.dtype
        self.floating = np.issubdtype(array.dtype, np.floating)
        if array.ndim != 3 or array.shape[2] != 3 or not (self.floating or array.dtype in (np.uint8, np.uint16)):
            raise ValueError(
                f'a picture is [height, width, 3] with uint8, uint16 or floating point, not {list(array.shape)} with {array.dtype}'
            )
        if self.floating:
            array = np.rint(np.clip(array, 0, 1) * np.float32(65535)).astype(np.uint16)
        self.array = np.array(array, order='C')
        self.kind = (array.shape[1], array.shape[0], 8 * array.itemsize, 0, 0, 1, 0, 0, BGR if bgr else RGB)
        self.frame = frame([self.array], next(IDS), full_range=1)

    def filled(self, compute, out=None):
        """A picture like this one, in the memory of `out` if that is given. `compute` gets an array for its samples"""
        made = out.numpy() if out is not None and self.torch else out
        if made is not None and not (
            made.dtype == self.dtype and made.shape == self.array.shape and made.flags.c_contiguous
        ):
            raise ValueError(f'out is not in one piece with {list(self.array.shape)} of {self.dtype}')
        if self.floating:
            samples = np.empty(self.array.shape, np.uint16)
            compute(samples)
            made = np.divide(samples, np.float32(65535), out=made).astype(self.dtype, copy=False)
        else:
            made = np.empty(self.array.shape, self.dtype) if made is None else made
            compute(made)
        if out is not None:
            return out
        return self.torch.from_numpy(made).to(self.source.device) if self.torch else made


class Interpolator:
    """`model`: a GGUF file for rife.cpp. `quality`: one of QUALITIES. `device`: a place in devices(). The network is loaded for the size and type of the first pictures, and
    again when they change. Several threads may use one Interpolator.

    `off`, `output_filter` and `arithmetic` are for studying the engine, docs/levels.md: names of PARTS to leave out, the filter that samples the pictures,
    and "int8" for a network in 8 bit, if the model holds one."""

    def __init__(self, model=MODEL, quality='best', device=0, off=(), output_filter=None, arithmetic=None):
        if quality not in QUALITIES:
            raise ValueError(f'quality is one of {", ".join(QUALITIES)}, not {quality}')
        parts = functools.reduce(operator.or_, (PARTS[name] for name in off), 0)
        self.model, self.options = (
            model,
            {'gpu': device, 'off': parts, 'output_filter': output_filter, 'arithmetic': arithmetic},
        )
        self.below_best = len(QUALITIES) - 1 - QUALITIES.index(quality)
        self.network, self.kind, self.lock = None, None, threading.Lock()

    def __call__(self, first, second, time=0.5, out=None):
        """The picture at `time`: 0 is the first, 1 the second one. `out`: memory for it, an array like them. Who wants several pictures between the same two, or has a stream of
        them, gives each as a Picture"""
        first, second = (p if isinstance(p, Picture) else Picture(p) for p in (first, second))
        return self._between(first, second, time, out)

    def frames(self, pictures, factor=2, cuts=True):
        """The pictures of an iterable with new ones in between, `factor` times as many: number n, from 0 on, is at n / factor, up to the last one. Any factor from 1 on, as 60 /
        23.976. Across a cut the picture before it stays, unless `cuts` is False."""
        if factor < 1:
            raise ValueError(f'factor is {factor}, less than 1')
        n = 0
        a = None
        with ThreadPoolExecutor(3) as threads:  # one copies in, one computes, one copies out
            waiting = deque()
            for i, source in enumerate(pictures):
                b = Picture(source)
                while a is not None and (t := n / factor - (i - 1)) < 1 - NEAR:
                    waiting.append(threads.submit(self._shown, a, b, t, cuts))
                    n += 1
                    if len(waiting) > 3:
                        yield waiting.popleft().result()
                a = b
            while waiting:
                yield waiting.popleft().result()
        if a is not None and n / factor - i < NEAR:
            yield a.source

    def _shown(self, a, b, t, cuts):
        if t < NEAR:
            return a.source
        if a.kind == b.kind:
            change = loaded().compare(Video(*a.kind), a.frame, b.frame)
            if change.brightest < SAME or (cuts and change.cut > CUT):
                return a.source
        return self._between(a, b, t)

    def _between(self, a, b, time, out=None):
        if a.kind != b.kind:
            raise ValueError('the two pictures differ in size or type')
        with self.lock:
            if self.kind != a.kind:
                self.network = None  # frees the memory of the last one first
                self.network, self.kind = loaded().open(self.model, Video(*a.kind), **self.options), a.kind
            network = self.network
        level = max(0, network.levels() - 1 - self.below_best)
        return a.filled(lambda made: network.interpolate(a.frame, b.frame, time, level, [made]), out)
