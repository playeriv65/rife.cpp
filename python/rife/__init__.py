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

from .library import PARTS, Error, Library, Video, frame

__all__ = ['PARTS', 'QUALITIES', 'Error', 'Interpolator', 'count', 'devices']

HERE = Path(__file__).parent
MODEL = HERE / 'rife-4.25.lite-exits.gguf'
QUALITIES = ('fastest', 'fast', 'balanced', 'high', 'best')
NEAR = 1e-3  # of the time between two pictures: the picture itself is taken
CUT, SAME = 0.7, 1  # limits for rife_compare, src/core/compare.h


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
    """A picture as the library reads it"""

    def __init__(self, source, id):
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
        self.planes = np.ascontiguousarray(np.moveaxis(array, 2, 0))
        self.kind = (array.shape[1], array.shape[0], 8 * array.itemsize)
        self.frame = frame(list(self.planes), id, full_range=1)

    def like(self, planes):
        """New planes with the type of this picture"""
        out = np.stack(planes, -1)
        if self.floating:
            out = (out / np.float32(65535)).astype(self.dtype, copy=False)
        return self.torch.from_numpy(out).to(self.source.device) if self.torch else out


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
        self.ids = itertools.count()

    def __call__(self, first, second, time=0.5):
        """The picture at `time`: 0 is the first, 1 the second one"""
        return self._between(self._take(first), self._take(second), time)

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
                b = self._take(source)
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

    def _take(self, source):
        return Picture(source, next(self.ids))

    def _shown(self, a, b, t, cuts):
        if t < NEAR:
            return a.source
        if a.kind == b.kind:
            change = loaded().compare(Video(*a.kind, 0, 0, 1), a.frame, b.frame)
            if change.brightest < SAME or (cuts and change.cut > CUT):
                return a.source
        return self._between(a, b, t)

    def _between(self, a, b, time):
        if a.kind != b.kind:
            raise ValueError('the two pictures differ in size or type')
        with self.lock:
            if self.kind != a.kind:
                self.network = None  # frees the memory of the last one first
                self.network, self.kind = loaded().open(self.model, Video(*a.kind, 0, 0, 1), **self.options), a.kind
            network = self.network
        return a.like(network.interpolate(a.frame, b.frame, time, max(0, network.levels() - 1 - self.below_best)))
