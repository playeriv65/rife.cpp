"""The pictures between two pictures, computed by the network RIFE on a GPU, with Vulkan or CUDA, or on the processor.

  import rife
  between = rife.Interpolator()
  middle = between(first, second)
  for picture in between.frames(pictures, factor=2.5):
      ...

A picture is an array [height, width, 3] in RGB with uint8, uint16, or floating point from 0 to 1. The new ones have the same type. Tensors of PyTorch are taken as
well and give tensors on the same device; those on an NVIDIA GPU stay there all the way (docs/cuda.md). This package does not need PyTorch."""

import functools
import itertools
import logging
import math
import operator
import os
import sys
import threading
import warnings
import weakref
from collections import deque
from collections.abc import Callable, Iterable, Iterator
from concurrent.futures import Future, ThreadPoolExecutor
from pathlib import Path
from typing import Any, Generic, NamedTuple, Protocol, TypeVar

import numpy as np
import numpy.typing as npt

from .library import (
    BACKEND,
    BGR,
    CUT,
    FIRST,
    MOVES,
    NEW,
    PARTS,
    PROCESSOR,
    RGB,
    SECOND,
    WRONG_PICTURE,
    Error,
    Frame,
    Library,
    Network,
    Video,
    frame,
    prepared,
)

__all__ = ['PARTS', 'Error', 'Interpolator', 'Picture', 'count', 'devices']

HERE = Path(__file__).parent
MODEL = HERE / 'rife-4.25-lite-enhanced-20261223.gguf'
IDS = itertools.count()


class Array(Protocol):
    """An array of numpy or a tensor of PyTorch: what comes out has the type of what went in"""

    @property
    def shape(self) -> Any: ...

    @property
    def dtype(self) -> Any: ...

    def __getitem__(self, index: Any, /) -> Any: ...  # a Picture has none: it is not taken for an array


T = TypeVar('T', bound=Array)


@functools.cache
def loaded(backend: str = BACKEND) -> Library:
    return Library(HERE / {'win32': 'rife.dll', 'darwin': 'librife.dylib'}.get(sys.platform, 'librife.so'), backend)


@functools.cache
def copying() -> ThreadPoolExecutor:
    """Threads for `copy`; more do not get more out of the memory"""
    return ThreadPoolExecutor(min(8, (os.cpu_count() or 2) // 2 or 1), 'rife-copy')


def copy(to: npt.NDArray[Any], source: npt.NDArray[Any]) -> npt.NDArray[Any]:
    """The array in the memory of another one of the same shape, and with its type: in pieces of about 1 MB on several threads"""
    rows = max(1, len(to) * 2**20 // max(1, to.nbytes, source.nbytes))
    pieces = [slice(n, n + rows) for n in range(0, len(to), rows)]
    if len(pieces) < 2:
        np.copyto(to, source, 'unsafe')
    else:
        list(copying().map(lambda piece: np.copyto(to[piece], source[piece], 'unsafe'), pieces))
    return to


class Device(NamedTuple):
    name: str
    uuid: str


def devices(backend: str = BACKEND) -> list[Device]:
    """The GPUs, the best one first; their places in the list are what `Interpolator(device=...)` takes with the same backend. The last one, -1, is the processor, if it can and
    nobody has named the backend that is a file of its own"""
    library = loaded(backend)
    processor = backend == BACKEND and library.describe_gpu(PROCESSOR).contents
    if not processor or processor.missing:
        return [Device(*gpu) for gpu in library.gpus()]
    found = library.gpus() if library.gpu_count() > 0 else []
    return [Device(*gpu) for gpu in found] + [Device(processor.name.decode(), processor.id.decode())]


def best_device(backend: str) -> int:
    library = loaded(backend)
    best: int = 0 if backend != BACKEND else library.lib.rife_best_gpu()
    if best == PROCESSOR:
        name = library.describe_gpu(best).contents.name.decode()
        logging.getLogger('rife').warning('no GPU here runs the engine; the processor computes: %s', name)
    return best


def cuda_lacks(gpu: int) -> str | None:
    """Why the backend cuda does not run on this GPU of CUDA, None if it does"""
    library = loaded('cuda')
    found = library.describe_gpu(gpu)
    if not found:
        return str(library.error())
    missing = found.contents.missing
    return missing.decode() if missing else None


def same_gpu(library: Library, gpu: int, torch: Any) -> int | None:
    """The place in devices() of a GPU as PyTorch counts them, None if the engine does not run there"""
    uuid = str(getattr(torch.cuda.get_device_properties(gpu), 'uuid', '')).removeprefix('GPU-')
    places = [i for i, (_, its) in enumerate(library.gpus()) if its == uuid]
    return places[0] if places and not library.describe_gpu(places[0]).contents.missing else None


def count(pictures: int, factor: float) -> int:
    """How many pictures `Interpolator.frames` makes of so many"""
    if not pictures:
        return 0
    last, shown_at = pictures - 1, loaded(BACKEND).lib.rife_shown_at
    n = math.ceil(last * factor)  # and the one at the last picture, if there is one
    return n + int(shown_at(last, last + 1, n / factor) == FIRST)


def done(value: T) -> Future[T]:
    future: Future[T] = Future()
    future.set_result(value)
    return future


class Picture(Generic[T]):
    """A copy of a picture for an Interpolator, which takes it to the GPU once, however often it is used. `bgr`: blue comes first, as in OpenCV. Where the Interpolator is known,
    its method `picture` is faster"""

    source: T
    network: Network | None = None  # that has the picture, for those of Interpolator.picture

    def __init__(self, source: T, bgr: bool = False) -> None:
        self._take(source, bgr, kept=True)

    @classmethod
    def lent(cls, source: T, bgr: bool = False) -> 'Picture[T]':
        """For one call, during which the source stays as it is: without a copy where its memory can be read as it lies there"""
        picture = cls.__new__(cls)
        picture._take(source, bgr, kept=False)
        return picture

    def _take(self, source: Any, bgr: bool, kept: bool) -> None:
        self.source = source
        torch: Any = sys.modules.get('torch')
        self.torch: Any = torch if torch and isinstance(source, torch.Tensor) else None
        # The GPU that a tensor is on, as PyTorch counts them, which is how the backend for CUDA does
        self.gpu: Any = source.device.index if self.torch and source.is_cuda else None
        self.id = next(IDS)
        if self.gpu is not None:
            self.floating, self.dtype, size = source.is_floating_point(), source.dtype, source.element_size()
            shape, right = source.shape, self.floating or source.dtype in (torch.uint8, torch.uint16)
        else:
            array = source.detach().numpy() if self.torch else np.asarray(source)
            self.floating, self.dtype, size = np.issubdtype(array.dtype, np.floating), array.dtype, array.dtype.itemsize
            shape, right = array.shape, self.floating or array.dtype in (np.uint8, np.uint16)
        if len(shape) != 3 or shape[2] != 3 or not right:
            raise ValueError(
                f'a picture is [height, width, 3] with uint8, uint16 or floating point, not {list(shape)} with {self.dtype}'
            )
        self.bits = 32 if self.floating else 8 * size
        self.sample = np.dtype(np.float32) if self.floating else np.dtype(f'u{size}')  # as the library has them
        self.shape = tuple(shape)
        if self.gpu is not None:
            self.on_gpu = source.detach().to(torch.float32 if self.floating else self.dtype, copy=kept).contiguous()
        else:
            as_it_is = not kept and array.dtype == self.sample and array.flags.c_contiguous
            self.on_host = array if as_it_is else copy(np.empty(array.shape, self.sample), array)
        self.kind = (self.shape[1], self.shape[0], self.bits, 0, 0, 1, 0, 0, BGR if bgr else RGB)

    @functools.cached_property
    def on_host(self) -> npt.NDArray[Any]:
        samples: npt.NDArray[Any] = self.on_gpu.cpu().numpy()
        return samples

    def frame(self, gpu: int | None) -> Frame:
        """For a network that reads the memory of this GPU, None: only of the computer"""
        if self.network:
            return prepared(self.id)
        if self.gpu is None or self.gpu != gpu:
            return frame([self.on_host], self.id, full_range=1)
        self.torch.cuda.synchronize(self.gpu)  # what PyTorch still computes for it
        return frame([Memory(self.on_gpu)], self.id, full_range=1)

    def prepare(self, network: Network, level: int) -> None:
        """Moves into the memory of the network, for as long as this picture lives"""
        network.prepare(self.frame(None), level)
        self.network = network
        weakref.finalize(self, network.release, self.id).atexit = False  # type: ignore[misc]
        del self.on_host  # of the caller, or a copy

    def filled(self, compute: Callable[[Any], object], gpu: int | None, out: Any = None) -> Any:
        """A picture like this one, in the memory of `out` if that is given. `compute` gets the memory for its samples"""
        if out is not None and not (
            out.dtype == (self.source.dtype if self.torch else self.dtype)
            and tuple(out.shape) == self.shape
            and (out.is_contiguous() if self.torch else out.flags.c_contiguous)
        ):
            raise ValueError(f'out is not in one piece with {list(self.shape)} of {self.dtype}')
        if self.gpu is not None and self.gpu == gpu:
            direct = out is not None and out.is_cuda and out.device.index == gpu and out.dtype == self.on_gpu.dtype
            samples = out if direct else self.torch.empty_like(self.on_gpu)
            compute(Memory(samples))
        else:
            direct = out is not None and not (self.torch and out.is_cuda) and self.sample == self.dtype
            samples = (out.numpy() if self.torch else out) if direct else np.empty(self.shape, self.sample)
            compute(samples)
            if not self.torch:
                if samples.dtype == self.dtype:
                    return samples
                return copy(np.empty(self.shape, self.dtype) if out is None else out, samples)
            samples = self.torch.from_numpy(samples)
        if out is not None:
            if not direct:
                out[...] = samples
            return out
        return samples.to(self.source)


class Memory:
    """What library.py reads of an array, for a tensor on a GPU"""

    def __init__(self, tensor: Any) -> None:
        self.ctypes = self
        self.data = tensor.data_ptr()
        self.strides = tuple(n * tensor.element_size() for n in tensor.stride())


class Interpolator:
    """`model`: a GGUF file for rife.cpp. `level`: "smooth", "balanced" or "quality", or the most lines that the network sees and the block after
    which it stops, such as "720-5" or "full-5". `device`: a place in devices(), -1 for the processor. The network is loaded for the size and type of the first pictures, and
    again when they change. Several threads may use one Interpolator.

    `backend`: "vulkan", or "cuda" for NVIDIA GPUs from the generation Turing on, where the package has the file for it (docs/cuda.md). On a Mac "metal", or "vulkan" with a layer over
    Metal (docs/metal.md). The pictures are the same.

    Without `backend` and `device` the first picture chooses, for good: a tensor on such a GPU takes "cuda" on that GPU. Everything else takes the first GPU that runs the engine, or
    else the processor. Tensors on the GPU of the network stay there with "vulkan" too. A warning says so, once, if they go through the memory of the computer.

    `off`, `output_filter` and `arithmetic` are for studying the engine, docs/levels.md: names of PARTS to leave out, the filter that samples the pictures,
    and "int8" for a network in 8 bit, if the model holds one."""

    def __init__(
        self,
        model: str | os.PathLike[str] = MODEL,
        level: str = 'quality',
        device: int | None = None,
        off: Iterable[str] = (),
        output_filter: str | None = None,
        arithmetic: str | None = None,
        backend: str | None = None,
        npu_wait: str | None = None,
    ) -> None:
        parts = functools.reduce(operator.or_, (PARTS[name] for name in off), 0)
        self.named = device is not None
        if backend and not self.named:
            device = best_device(backend)
        self.model, self.options = (
            model,
            dict[str, Any](
                gpu=device, off=parts, output_filter=output_filter, arithmetic=arithmetic, npu_wait=npu_wait
            ),
        )
        self.library = loaded(backend or BACKEND)
        self.gpu = device if backend == 'cuda' else None  # whose memory the network reads
        self.warned = False
        self.level = level
        self.network: Network | None = None
        self.lock = threading.Lock()
        self.networks: weakref.WeakValueDictionary[tuple[int, ...], Network] = (
            weakref.WeakValueDictionary()
        )  # by the kind of their pictures: the last one, and those that still have pictures

    def __call__(
        self, first: T | Picture[T], second: T | Picture[T], time: float = 0.5, out: T | None = None, outputs: int = 0
    ) -> T:
        """The picture at `time`: 0 is the first, 1 the second one. `out`: memory for it, an array like them. `outputs`: how many pictures there will
        be between the two, if you know: a single one is computed for its own time, several share work. Who wants several pictures between the same two, or has a stream of
        them, gives each as a Picture"""
        a, b = (p if isinstance(p, Picture) else Picture.lent(p) for p in (first, second))
        self._choose(a)
        return self._between(a, b, time, out, outputs)

    def picture(self, source: T, bgr: bool = False) -> Picture[T]:
        """The picture in the memory of the network, for several calls, as a stream has them: copied once, straight to where the GPU reads it, which begins to work on it at once.
        `source` is free again when this returns. `bgr`: blue comes first, as in OpenCV.

        Any number may be alive. The GPU holds the last three, and takes an older one again from the memory of the computer when a call needs it. When a picture is gone, the
        next one takes its memory. Pictures belong to this Interpolator, and those of a size or type that it has left keep their network until they are gone. A tensor that is on
        the GPU of the network is copied there"""
        picture = Picture.lent(source, bgr)
        self._choose(picture)
        if self.gpu is not None and picture.gpu == self.gpu:
            return Picture(source, bgr)
        network = self._opened(picture.kind)
        picture.prepare(network, network.find_level(self.level).level)
        return picture

    def frames(self, pictures: Iterable[T], factor: float = 2, cuts: bool = True) -> Iterator[T]:
        """The pictures of an iterable with new ones in between, `factor` times as many: number n, from 0 on, is at n / factor, up to the last one. Any factor from 1 on, as 60 /
        23.976. Across a cut the picture before it stays, unless `cuts` is False."""
        if factor < 1:
            raise ValueError(f'factor is {factor}, less than 1')
        n = 0
        a: Picture[T] | None = None
        shown_at = self.library.lib.rife_shown_at
        with ThreadPoolExecutor(3) as threads:  # one copies in, one computes, one copies out
            waiting: deque[Future[T]] = deque()
            for i, source in enumerate(pictures):
                b = self.picture(source)
                while a is not None and (shown := shown_at(i - 1, i, n / factor)) != SECOND:
                    t = n / factor - (i - 1)
                    outputs = 2 if NEW in [shown_at(i - 1, i, m / factor) for m in (n - 1, n + 1)] else 1  # or more
                    waiting.append(
                        threads.submit(self._shown, a, b, t, cuts, outputs) if shown == NEW else done(a.source)
                    )
                    n += 1
                    if len(waiting) > 6:  # with factor 2 half of them are there already
                        yield waiting.popleft().result()
                a = b
            while waiting:
                yield waiting.popleft().result()
        if a is not None and shown_at(i, i + 1, n / factor) == FIRST:
            yield a.source

    def _choose(self, picture: Picture[T]) -> None:
        """What computes, at the first picture and if nobody has named it. Warns once of tensors that have to leave their NVIDIA GPU"""
        nvidia = picture.gpu is not None and picture.torch.version.cuda  # None with ROCm, whose tensors say is_cuda too
        with self.lock:
            if self.options['gpu'] is None and nvidia and not cuda_lacks(picture.gpu):
                self.library, self.gpu = loaded('cuda'), picture.gpu
                self.options['gpu'] = picture.gpu
            decided = self.options['gpu'] is not None
            if self.library.backend == 'cuda' or decided and (self.warned or not nvidia or self.gpu == picture.gpu):
                return
            place = same_gpu(self.library, picture.gpu, picture.torch) if nvidia else None
            if not decided:
                self.options['gpu'] = best_device(BACKEND) if place is None else place
            if self.gpu is None and place is not None and place == self.options['gpu']:
                self.gpu = picture.gpu
            if not nvidia or self.gpu == picture.gpu:
                return
            self.warned = True
        warnings.warn(
            f'tensors on cuda:{picture.gpu} go through the memory of the computer and back: the network is not on that GPU',
            RuntimeWarning,
            stacklevel=3,
        )

    def _shown(self, a: Picture[T], b: Picture[T], t: float, cuts: bool, outputs: int) -> T:
        if a.kind == b.kind:
            if a.network or (self.gpu is not None and a.gpu == b.gpu == self.gpu):
                change = self._opened(a.kind).compare(a.frame(self.gpu), b.frame(self.gpu))
            else:
                change = self.library.compare(Video(*a.kind), a.frame(None), b.frame(None))
            if self.library.lib.rife_motion_of(change) not in ((MOVES,) if cuts else (MOVES, CUT)):
                return a.source
        return self._between(a, b, t, None, outputs)

    def _between(self, a: Picture[T], b: Picture[T], time: float, out: T | None, outputs: int) -> T:
        if a.kind != b.kind:
            raise ValueError('the two pictures differ in size or type')
        network = self._opened(a.kind)
        if not {a.network, b.network} <= {None, network}:
            raise ValueError('a picture belongs to another Interpolator')
        level = network.find_level(self.level).level
        frames = a.frame(self.gpu), b.frame(self.gpu)
        new: T = a.filled(lambda made: network.interpolate(*frames, time, level, [made], outputs), self.gpu, out)
        return new

    def _opened(self, kind: tuple[int, ...]) -> Network:
        with self.lock:
            if not (network := self.networks.get(kind)):
                self.network = None  # frees the memory of the last one first
                self.networks[kind] = network = self._open(Video(*kind))
            self.network = network
            return network

    def _open(self, video: Video) -> Network:
        try:
            return self.library.open(self.model, video, **self.options)
        except Error as e:
            if self.named or self.library.backend != BACKEND or e.code != WRONG_PICTURE:
                raise
            processor = self.library.describe_gpu(PROCESSOR).contents
            if processor.missing:
                raise
            logging.getLogger('rife').warning('%s; the processor computes: %s', e, processor.name.decode())
        self.options['gpu'], self.gpu = PROCESSOR, None
        return self.library.open(self.model, video, **self.options)
