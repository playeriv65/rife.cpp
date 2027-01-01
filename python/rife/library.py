"""The C interface, include/rife.h, through ctypes, with numpy planes."""

import ctypes as c
import sys
import sysconfig
import weakref
from collections.abc import Iterable
from os import PathLike
from types import TracebackType
from typing import Any

import numpy as np
import numpy.typing as npt


class Video(c.Structure):
    _fields_ = [
        (n, c.c_int)
        for n in (
            'width',
            'height',
            'bits',
            'subsample_x',
            'subsample_y',
            'rgb',
            'given_width',
            'given_height',
            'order',
        )
    ]

    def shapes(self) -> tuple[tuple[int, ...], ...]:
        """Rows and columns of the planes, or of the one that has all samples."""
        if self.order:
            return ((self.height, self.width, 3 if self.order in (1, 3) else 4),)
        half = (self.height + self.subsample_y >> self.subsample_y, self.width + self.subsample_x >> self.subsample_x)
        return (self.height, self.width), half, half

    @property
    def dtype(self) -> type[Any]:
        return {8: np.uint8, 32: np.float32}.get(self.bits, np.uint16)


class Frame(c.Structure):
    _fields_ = [
        ('id', c.c_uint64),
        ('plane', c.c_void_p * 3),
        ('stride', c.c_ssize_t * 3),
        ('full_range', c.c_int),
        ('chroma_location', c.c_int),
        ('buffer', c.c_void_p),
    ]


class Output(c.Structure):
    _fields_ = [
        ('plane', c.c_void_p * 3),
        ('stride', c.c_ssize_t * 3),
        ('milliseconds', c.c_double),
        ('buffer', c.c_void_p),
    ]


class MemoryInfo(c.Structure):
    """rife_memory_info: memory of the GPU that something else has made"""

    _fields_ = [
        ('kind', c.c_int),
        ('handle', c.c_ssize_t),
        ('fence', c.c_ssize_t),
        ('format', c.c_int),
        ('width', c.c_int),
        ('height', c.c_int),
        ('written', c.c_int),
        ('size', c.c_uint64),
        ('offset', c.c_uint64),
        ('stride', c.c_ssize_t),
        ('modifier', c.c_uint64),
    ]


class Shared(c.Structure):
    """rife_shared: one use of it. Its address goes into `buffer` of a frame or an output: keep it"""

    _fields_ = [('memory', c.c_void_p), ('slice', c.c_int), ('wait', c.c_uint64), ('signal', c.c_uint64)]


class Options(c.Structure):
    _fields_ = [
        ('model', c.c_char_p),
        ('gpu', c.c_int),
        ('network_height', c.c_int),
        ('realtime', c.c_int),
        ('cache', c.c_char_p),
        ('gpu_megahertz', c.c_int),
        ('off', c.c_int),
        ('output_filter', c.c_char_p),
        ('arithmetic', c.c_char_p),
        ('backend', c.c_char_p),
        ('npu_wait', c.c_char_p),
    ]


class Gpu(c.Structure):
    _fields_ = [
        *((n, c.c_char_p) for n in ('name', 'id', 'driver', 'kernels', 'kind', 'vulkan')),
        ('memory', c.c_uint64),
        ('missing', c.c_char_p),
    ]  # and more, which Python does not read


RGB, BGR = 1, 3  # rife_order
PARTS = {'shared_run': 1, 'local_correction': 2, 'correction': 4, 'sparse_motion': 8, 'all': 15}  # rife_part


class Change(c.Structure):
    _fields_ = [('cut', c.c_float), ('brightest', c.c_float)]


class _Compared(Change):
    """What rife_compare returns, for ctypes on Windows on ARM: it reads a structure of up to 8 bytes from the registers for integers, as x86 returns it, and ARM
    returns two floats in those for floats. With a third one it looks there"""

    _fields_ = [('unused', c.c_float)]


_COMPARED = _Compared if sysconfig.get_platform() == 'win-arm64' else Change


MOVES, STILL, CUT = range(3)  # rife_motion
FIRST, NEW, SECOND = range(3)  # rife_shown


def prepared(id: int) -> Frame:
    """The frame that Network.prepare was given with this number"""
    return Frame(id)


def frame(planes: Any, id: int = 0, full_range: int = 0, chroma_location: int = 0) -> Frame:
    """The planes are referenced, not copied: keep them."""
    planes = [planes] * 3 if isinstance(planes, np.ndarray) else planes
    pointers, strides = (
        (c.c_void_p * 3)(*(p.ctypes.data for p in planes)),
        (c.c_ssize_t * 3)(*(p.strides[0] for p in planes)),
    )
    return Frame(id, pointers, strides, full_range, chroma_location)


class Check(c.Structure):
    _fields_ = [
        ('model', c.c_char_p),
        ('kernels', c.c_char_p),
        ('result', c.c_char_p),
        ('db', c.c_double),
        ('detail', c.c_char_p),
    ]


class Wish(c.Structure):
    _fields_ = [('level', c.c_int), ('stays', c.c_int)]


PROCESSOR = -1  # in place of a GPU
WRONG_PICTURE = 5  # rife_status


class Error(RuntimeError):
    code = 0  # rife_status


BACKEND = 'metal' if sys.platform == 'darwin' else 'vulkan'  # what the library of this system computes with


class Library:
    """`backend`: what computes, vulkan or cuda, on a Mac metal or vulkan"""

    def __init__(self, path: str | PathLike[str], backend: str = BACKEND) -> None:
        lib = self.lib = c.CDLL(str(path))
        self.backend = backend
        its = f'_{backend}' if backend in ('cuda', 'vulkan') else ''
        self.gpu_count, self.describe_gpu = (
            getattr(lib, f'rife{its}_gpu_count'),
            getattr(lib, f'rife_describe{its}_gpu'),
        )
        self.describe_gpu.restype = c.POINTER(Gpu)
        for name in ('error', 'version'):
            getattr(lib, f'rife_{name}').restype = c.c_char_p
        lib.rife_kernels.restype, lib.rife_kernels.argtypes = c.c_char_p, [c.c_void_p]
        lib.rife_checks.argtypes = [c.POINTER(Gpu), c.c_char_p, c.POINTER(c.POINTER(Check))]
        lib.rife_open.restype = lib.rife_open_sized.restype = c.c_void_p
        lib.rife_open_sized.argtypes = [c.POINTER(Options), c.c_size_t, c.POINTER(Video)]
        lib.rife_compare.restype = _COMPARED
        lib.rife_motion_of.argtypes = [Change]
        lib.rife_shown_at.argtypes = [c.c_double] * 3
        lib.rife_compare_on_gpu.argtypes = [c.c_void_p, c.POINTER(Frame), c.POINTER(Frame), c.POINTER(Change)]
        lib.rife_pass.argtypes = [c.c_void_p, c.POINTER(Frame), c.POINTER(Output)]
        lib.rife_level_milliseconds.restype = c.c_double
        lib.rife_levels.argtypes = lib.rife_close.argtypes = [c.c_void_p]
        lib.rife_find_level.restype, lib.rife_find_level.argtypes = Wish, [c.c_void_p, c.c_char_p]
        lib.rife_level_name.restype, lib.rife_level_name.argtypes = c.c_char_p, [c.c_void_p, c.c_int]
        lib.rife_level_ready.argtypes = [c.c_void_p, c.c_int]
        lib.rife_level_kernels.argtypes = [c.c_void_p, c.c_int, c.POINTER(c.c_int), c.POINTER(c.c_int)]
        lib.rife_pick_level.argtypes = [c.c_void_p, c.c_double, Wish]
        lib.rife_level_milliseconds.argtypes = [c.c_void_p, c.c_int]
        lib.rife_set_gap.argtypes = [c.c_void_p, c.c_float]
        lib.rife_prepare.argtypes = [c.c_void_p, c.POINTER(Frame), c.c_int]
        lib.rife_release.restype, lib.rife_release.argtypes = None, [c.c_void_p, c.c_uint64]
        lib.rife_import_memory.restype, lib.rife_import_memory.argtypes = (
            c.c_void_p,
            [c.c_void_p, c.POINTER(MemoryInfo)],
        )
        lib.rife_free_memory.restype, lib.rife_free_memory.argtypes = None, [c.c_void_p, c.c_void_p]
        pictures = [c.POINTER(Frame), c.POINTER(Frame)]
        lib.rife_interpolate_one_of.argtypes = [
            c.c_void_p,
            *pictures,
            c.c_float,
            c.c_int,
            c.c_int,
            c.POINTER(Output),
        ]

    def version(self) -> str:
        return str(self.lib.rife_version().decode())

    def error(self) -> Error:
        e = Error(self.lib.rife_error().decode())
        e.code = self.lib.rife_error_code()
        return e

    def gpus(self) -> list[tuple[str, str]]:
        """Names and UUIDs, the best one first"""
        count = self.gpu_count()
        if count < 0:
            raise self.error()
        found = [self.describe_gpu(i).contents for i in range(count)]
        return [(gpu.name.decode(), gpu.id.decode()) for gpu in found]

    def gpu(self, uuid: str) -> int:
        """Index of the GPU with this UUID, written as by nvidia-smi"""
        return [id for _, id in self.gpus()].index(uuid.removeprefix('GPU-'))

    def checks(self, gpu: int, cache: str | PathLike[str] | None = None) -> list[tuple[Any, ...]]:
        """What is known of the GPU: model, kernels, result, dB, detail"""
        found = c.POINTER(Check)()
        n = self.lib.rife_checks(self.describe_gpu(gpu), cache and str(cache).encode(), c.byref(found))

        def text(x: Check, *names: str) -> tuple[str, ...]:
            return tuple(getattr(x, name).decode() for name in names)

        return [(*text(x, 'model', 'kernels', 'result'), x.db, *text(x, 'detail')) for x in found[:n]]

    def compare(self, video: Video, a: Frame, b: Frame) -> Change:
        change: Change = self.lib.rife_compare(c.byref(video), c.byref(a), c.byref(b))
        return change

    def open(
        self,
        model: str | PathLike[str],
        video: Video,
        gpu: int = 0,
        network_height: int = 0,
        realtime: bool = False,
        cache: str | PathLike[str] | None = None,
        off: int = 0,
        output_filter: str | None = None,
        arithmetic: str | None = None,
        npu_wait: str | None = None,
    ) -> 'Network':
        encoded = [str(s).encode() if s else None for s in (cache, output_filter, arithmetic)]
        options = Options(
            str(model).encode(),
            gpu,
            network_height,
            realtime,
            encoded[0],
            0,
            off,
            encoded[1],
            encoded[2],
            self.backend.encode(),
            npu_wait.encode() if npu_wait is not None else None,
        )
        return Network(self, options, video)


class Network:
    """One network on one GPU for one kind of video. Closed when nobody holds it any more"""

    def __init__(self, library: Library, options: Options, video: Video) -> None:
        self.library, self.lib, self.video = library, library.lib, video
        self.handle = self.lib.rife_open_sized(c.byref(options), c.sizeof(options), c.byref(video))
        if not self.handle:
            raise library.error()
        self.close = weakref.finalize(self, self.lib.rife_close, self.handle)

    def __enter__(self) -> 'Network':
        return self

    def __exit__(
        self, type: type[BaseException] | None, value: BaseException | None, traceback: TracebackType | None
    ) -> None:
        self.close()

    def compare(self, a: Frame, b: Frame) -> Change:
        change = Change()
        if self.lib.rife_compare_on_gpu(self.handle, c.byref(a), c.byref(b), c.byref(change)):
            raise self.library.error()
        return change

    def levels(self) -> int:
        return int(self.lib.rife_levels(self.handle))

    def kernels(self) -> str:
        return str(self.lib.rife_kernels(self.handle).decode())

    def ready(self, level: int) -> bool:
        """Whether its kernels are compiled; if not, they are next"""
        ready = self.lib.rife_level_ready(self.handle, level)
        if ready < 0:
            raise self.library.error()
        return bool(ready)

    def level_kernels(self, level: int) -> tuple[int, int]:
        """How many of its kernels are compiled, and how many it has; 0 and 0 before anybody has asked for it"""
        done, needed = c.c_int(), c.c_int()
        if self.lib.rife_level_kernels(self.handle, level, c.byref(done), c.byref(needed)):
            raise self.library.error()
        return done.value, needed.value

    def level_name(self, level: int) -> str:
        return str(self.lib.rife_level_name(self.handle, level).decode())

    def find_level(self, name: str) -> Wish:
        """The level that a name means here, and whether it stays when the GPU is too slow for it"""
        wish: Wish = self.lib.rife_find_level(self.handle, name.encode())
        if wish.level < 0:
            raise self.library.error()
        return wish

    def pick_level(self, milliseconds: float, level: int, stays: bool = False) -> int:
        return int(self.lib.rife_pick_level(self.handle, milliseconds, Wish(level, stays)))

    def level_milliseconds(self, level: int) -> float:
        """What a new frame of the level takes; 0 before it is ready"""
        return float(self.lib.rife_level_milliseconds(self.handle, level))

    def set_gap(self, gap: float) -> None:
        if self.lib.rife_set_gap(self.handle, gap):
            raise self.library.error()

    def output(self, out: Iterable[Any] | None = None) -> tuple[list[Any], Output]:
        out = list(out or [np.empty(s, self.video.dtype) for s in self.video.shapes()])
        return out, Output(
            (c.c_void_p * 3)(*(p.ctypes.data for p in out)), (c.c_ssize_t * 3)(*(p.strides[0] for p in out))
        )

    def passed(self, a: Frame) -> list[npt.NDArray[Any]]:
        out, target = self.output()
        if self.lib.rife_pass(self.handle, c.byref(a), c.byref(target)):
            raise self.library.error()
        return out

    def prepare(self, a: Frame, level: int) -> None:
        """Copies the frame, whose memory is free again. From then on it is `prepared(id)`, until it is released"""
        if self.lib.rife_prepare(self.handle, c.byref(a), level):
            raise self.library.error()

    def release(self, id: int) -> None:
        self.lib.rife_release(self.handle, id)

    def import_memory(self, info: MemoryInfo) -> int:
        memory = self.lib.rife_import_memory(self.handle, c.byref(info))
        if not memory:
            raise self.library.error()
        return int(memory)

    def free_memory(self, memory: int) -> None:
        self.lib.rife_free_memory(self.handle, memory)

    def interpolate(
        self,
        a: Frame,
        b: Frame,
        t: float = 0.5,
        level: int | None = None,
        out: Iterable[Any] | None = None,
        outputs: int = 0,
    ) -> list[Any]:
        """`out`: arrays for the planes, else new ones. `outputs`: how many there will be between the two, 0 if nobody knows"""
        out, target = self.output(out)
        level = self.levels() - 1 if level is None else level
        if self.lib.rife_interpolate_one_of(self.handle, c.byref(a), c.byref(b), t, level, outputs, c.byref(target)):
            raise self.library.error()
        self.milliseconds = target.milliseconds  # of the GPU, for the last frame
        return out
