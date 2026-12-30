"""Frames in video memory that another program on the same GPU has made (rife_shared). tests/other_device.cpp is that program, a Vulkan device of its own; with an
NVIDIA GPU CUDA is another one. On the GPU that RIFE_GPU names, or on Mesa's Vulkan for the CPU, whose driver has no fences for others."""

import ctypes as c
import os
import threading
import time

import numpy as np
import pytest
from conftest import GPU, built
from rife.library import Error, Frame, Library, MemoryInfo, Output, Shared, Video, frame
from test_engine import untrained

pytestmark = pytest.mark.engine

OPAQUE_FD, DMA_BUF = 1, 2
ROWS, RGBA8, BGRA8, RGB10A2, RGBA16F, NV12, P010 = range(7)
W, H = 200, 104
# format: VkFormat; bytes of a texel, negative: of a sample in planes of luma and colour
VULKAN = {
    ROWS: (0, 0),
    RGBA8: (37, 4),
    BGRA8: (44, 4),
    RGB10A2: (64, 4),
    RGBA16F: (97, 8),
    NV12: (1000156003, -1),
    P010: (1000156013, -2),
}


class Other:
    def __init__(self, gpu):
        self.lib = c.CDLL(str(built('other_device')))
        self.lib.other_open.restype, self.lib.other_error.restype = c.c_void_p, c.c_char_p
        self.lib.other_write.restype = self.lib.other_read.restype = c.c_bool
        self.device = c.c_void_p(self.lib.other_open(gpu))
        assert self.device, self.lib.other_error()
        self.fence, self.value = self.lib.other_fence(self.device), 0

    def memory(self, format, w=W, h=H, size=0, kind=OPAQUE_FD):
        """Its number here, and what an importer has to know of it"""
        file, bytes = c.c_int(), c.c_uint64()
        n = self.lib.other_memory(
            self.device, *VULKAN[format], w, h, c.c_size_t(size), kind == DMA_BUF, c.byref(file), c.byref(bytes)
        )
        if not n and kind == DMA_BUF:
            pytest.skip(f'the driver of this GPU gives no dma-buf away: {self.lib.other_error()}')
        assert n, self.lib.other_error()
        info = MemoryInfo(kind, file.value, self.fence, format, w, h, 1, bytes.value)
        return n, info

    def write(self, memory, data, gate=0):
        """The value that the fence will have then. Without a fence it is written when this returns"""
        self.value += 1
        data = np.ascontiguousarray(data)
        assert self.lib.other_write(
            self.device,
            memory,
            data.ctypes.data_as(c.c_void_p),
            c.c_uint64(gate if self.fence else 0),
            c.c_uint64(self.value),
        ), self.lib.other_error()
        if self.fence:
            return self.value
        self.lib.other_wait(self.device)
        return 0

    def let(self, gate):
        self.lib.other_let(self.device, c.c_uint64(gate))

    def read(self, memory, like, value):
        out = np.empty_like(like)
        assert self.lib.other_read(self.device, memory, out.ctypes.data_as(c.c_void_p), c.c_uint64(value))
        return out

    def signal(self):
        """The value for an output"""
        self.value += bool(self.fence)
        return self.value if self.fence else 0

    def close(self):
        if self.fence:
            os.close(self.fence)
        self.lib.other_close(self.device)


@pytest.fixture
def gpu():
    return Library(built('rife')).gpu(GPU) if GPU else 0


@pytest.fixture
def other(gpu):
    device = Other(gpu)
    yield device
    device.close()


def shared_frame(use, id):
    return Frame(id, buffer=c.addressof(use))


def picture(format, w, h, seed):
    """What the host path is given, and the same as it lies in shared memory"""
    random = np.random.default_rng(seed)
    if format in (NV12, P010):
        kind, most = (np.uint8, 255) if format == NV12 else (np.uint16, 1023)
        y, u, v = (random.integers(0, most + 1, s, kind) for s in ((h, w), (h // 2, w // 2), (h // 2, w // 2)))
        return [y, u, v], pack_planes(format, [y, u, v])
    if format == RGB10A2:
        rgb = [random.integers(0, 1024, (h, w), np.uint16) for _ in range(3)]
        return rgb, pack_planes(format, rgb)
    if format == RGBA16F:
        half = random.random((h, w, 4)).astype(np.float16)
        half[..., 3] = 1
        return [half.astype(np.float32)], half
    pixels = random.integers(0, 256, (h, w, 4), np.uint8)
    pixels[..., 3] = 255
    return [pixels], pixels


def pack_planes(format, planes):
    if format == RGB10A2:
        r, g, b = (p.astype(np.uint32) for p in planes)
        return r | g << 10 | b << 20 | np.uint32(3 << 30)
    y, u, v = (p << 6 if format == P010 else p for p in planes)
    return np.concatenate([y.ravel(), np.stack([u, v], -1).ravel()])


VIDEOS = {
    RGBA8: (8, 0, 0, 1, 0, 0, 2),
    BGRA8: (8, 0, 0, 1, 0, 0, 4),
    RGB10A2: (10, 0, 0, 1),
    RGBA16F: (32, 0, 0, 1, 0, 0, 2),
    NV12: (8, 1, 1, 0),
    P010: (10, 1, 1, 0),
}


@pytest.mark.parametrize(('format', 'colours'), [*((f, 1) for f in VIDEOS), (BGRA8, 3), (NV12, 3)])
def test_textures_give_the_pictures_of_the_host_path(other, gpu, small_model, tmp_path, format, colours):
    """In and out, also for a network that sees RGB. The other program writes late: only the fence says when. Its handles are closed after the import"""
    larger = 16 if format == BGRA8 else 0  # than the frame, as those of decoders are
    video = Video(W, H, *VIDEOS[format])
    model = small_model if colours == 1 else untrained(tmp_path / 'rgb.gguf', structure={'colours': colours})
    with Library(built('rife')).open(model, video, gpu=gpu, cache=tmp_path) as network:
        (a, a_there), (b, b_there) = (picture(format, W, H, seed) for seed in range(2))
        expected = network.interpolate(frame(a, 1), frame(b, 2), 0.4)

        uses, numbers = [], []
        for _ in range(3):
            number, info = other.memory(format, W + larger, H + larger)
            numbers.append(number), uses.append(Shared(network.import_memory(info)))
            os.close(info.handle)
        if larger:
            a_there, b_there = (np.pad(x, ((0, larger), (0, larger), (0, 0))) for x in (a_there, b_there))
        for use, number, data in zip(uses, numbers, (a_there, b_there), strict=False):
            other.write(number, np.zeros_like(data))  # an old picture
            use.wait = other.write(number, data, gate=1)
        uses[2].wait = other.write(numbers[2], np.zeros_like(a_there), gate=1)
        uses[2].signal = other.signal()
        out = Output(buffer=c.addressof(uses[2]))
        later = threading.Timer(0.2, other.let, [1])
        later.start()
        start = time.monotonic()
        frames = shared_frame(uses[0], 3), shared_frame(uses[1], 4)
        assert not network.lib.rife_interpolate_one_of(
            network.handle, *map(c.byref, frames), c.c_float(0.4), 1, 0, c.byref(out)
        ), network.library.error()
        assert time.monotonic() - start > 0.15 or not other.fence
        later.join()

        made = other.read(numbers[2], a_there, uses[2].signal)
        if larger:
            assert not made[H:].any() and not made[:, W:].any()
            made = made[:H, :W]
        if format == RGBA16F:  # the driver rounds
            assert np.abs(made[..., :3].astype(np.float32) - expected[0][..., :3]).max() <= 2**-11
        else:
            right = expected[0] if format in (RGBA8, BGRA8) else pack_planes(format, expected)
            np.testing.assert_array_equal(made, right)


@pytest.mark.parametrize(
    ('kind', 'bits', 'order', 'given'),
    [(OPAQUE_FD, 8, 1, (0, 0)), (DMA_BUF, 32, 1, (0, 0)), (OPAQUE_FD, 8, 4, (320, 200))],
)
def test_rows_give_the_pictures_of_the_host_path(other, gpu, small_model, tmp_path, kind, bits, order, given):
    """As tensors have them, with an offset and longer rows; and frames that are scaled down first"""
    video = Video(W, H, bits, 0, 0, 1, *given, order)
    w, h, samples = given[0] or W, given[1] or H, 3 if order == 1 else 4
    offset, row = 512, w * samples + 16

    def there(pixels):
        rows = np.zeros((h, row), video.dtype)
        rows[: pixels.shape[0], : pixels.shape[1] * samples] = pixels.reshape(pixels.shape[0], -1)
        return np.concatenate([np.zeros(offset, np.uint8), rows.view(np.uint8).ravel()])

    random = np.random.default_rng(0)
    a, b = (random.integers(0, 256, (h, w, samples)).astype(video.dtype) for _ in range(2))
    if bits == 32:  # also halfway between two of the 65536 codes
        a, b = ((2 * x + 1) * np.float32(0.5 / 65535) for x in (a * 257, b * 256))
    with Library(built('rife')).open(small_model, video, gpu=gpu, cache=tmp_path) as network:
        (expected,) = network.interpolate(frame([a] * 3, 1), frame([b] * 3, 2), 0.4)
        uses, numbers = [], []
        for x in (a, b, np.zeros_like(a)):
            data = there(x)
            number, info = other.memory(ROWS, size=data.nbytes, kind=kind)
            info.offset, info.stride = offset, row * video.dtype().nbytes
            uses.append(Shared(network.import_memory(info), wait=other.write(number, data))), numbers.append(number)
            os.close(info.handle)
        uses[2].signal = other.signal()
        out, frames = Output(buffer=c.addressof(uses[2])), (shared_frame(uses[0], 3), shared_frame(uses[1], 4))
        failed = network.lib.rife_interpolate_one_of(
            network.handle, *map(c.byref, frames), c.c_float(0.4), 1, 0, c.byref(out)
        )
        assert not failed, network.library.error()
        made = other.read(numbers[2], data, uses[2].signal)[offset:].view(video.dtype).reshape(h, row)
        np.testing.assert_array_equal(made[:H, : W * samples].reshape(H, W, samples), expected)


def test_a_fence_that_never_comes(other, gpu, small_model, tmp_path):
    """The call ends with an error, and the network goes on"""
    if not other.fence:
        pytest.skip('this driver gives no fence away')
    (a, there), (b, _) = (picture(BGRA8, W, H, seed) for seed in range(2))
    with Library(built('rife')).open(small_model, Video(W, H, *VIDEOS[BGRA8]), gpu=gpu, cache=tmp_path) as network:
        number, info = other.memory(BGRA8)
        use = Shared(network.import_memory(info), wait=other.write(number, there) + 5)
        os.close(info.handle)
        start = time.monotonic()
        with pytest.raises(Error, match='has not reached 6'):
            network.interpolate(shared_frame(use, 1), frame(b, 2))
        assert 1.5 < time.monotonic() - start < 10
        use.wait = 1
        expected = network.interpolate(frame(a, 3), frame(b, 4))
        np.testing.assert_array_equal(network.interpolate(shared_frame(use, 1), frame(b, 2)), expected)


def test_a_call_that_fails_leaves_nothing_behind(other, gpu, small_model, tmp_path):
    """Its first frame is in place when the output is refused, but the GPU never gets it: the next call takes it again"""
    (a, there), (b, _) = (picture(BGRA8, W, H, seed) for seed in range(2))
    with Library(built('rife')).open(small_model, Video(W, H, *VIDEOS[BGRA8]), gpu=gpu, cache=tmp_path) as network:
        expected = network.interpolate(frame(a, 3), frame(b, 4))
        network.interpolate(frame(b, 5), frame(b, 6))
        _, info = other.memory(BGRA8)
        info.written = 0
        refused = Output(buffer=c.addressof(use := Shared(network.import_memory(info))))
        os.close(info.handle)
        frames = frame(a, 1), frame(b, 2)
        assert network.lib.rife_interpolate_one_of(
            network.handle, *map(c.byref, frames), c.c_float(0.5), 1, 0, c.byref(refused)
        )
        assert use.memory
        np.testing.assert_array_equal(network.interpolate(*frames), expected)


def test_what_cannot_be_imported(other, gpu, small_model, tmp_path):
    with Library(built('rife')).open(small_model, Video(W, H, *VIDEOS[BGRA8]), gpu=gpu, cache=tmp_path) as network:
        _, info = other.memory(BGRA8)
        for change, said in (
            ({'format': NV12}, '4:2:0'),
            ({'width': W - 1}, 'smaller than the frame'),
            ({'kind': DMA_BUF}, 'only have rows'),
            ({'kind': DMA_BUF, 'format': ROWS, 'stride': W * 4, 'modifier': 1}, 'linear'),
            ({'kind': 3}, 'no shared memory of this kind'),
        ):
            wrong = MemoryInfo.from_buffer_copy(info)
            for name, value in change.items():
                setattr(wrong, name, value)
            with pytest.raises(Error, match=said):
                network.import_memory(wrong)
        freed = Shared(network.import_memory(info))
        network.free_memory(freed.memory)
        with pytest.raises(Error, match='not imported for this network'):
            network.passed(shared_frame(freed, 1))
        os.close(info.handle)
        info.handle = 10**6
        with pytest.raises(Error, match='not open'):
            network.import_memory(info)


class Cuda:
    """Memory that CUDA has made and gives away, and a fence of the other program"""

    def __init__(self, fence=None):
        self.lib, self.stream = c.CDLL('libcuda.so.1'), c.c_void_p()
        context, self.fence = c.c_void_p(), c.c_void_p()
        self('cuInit', 0)
        self('cuDevicePrimaryCtxRetain', c.byref(context), 0)
        self('cuCtxPushCurrent_v2', context)
        self('cuStreamCreate', c.byref(self.stream), 0)
        if fence is None:
            return
        TIMELINE_FD = 9
        what = (c.c_uint32 * 24)(TIMELINE_FD, 0, os.dup(fence))  # CUDA_EXTERNAL_SEMAPHORE_HANDLE_DESC
        self('cuImportExternalSemaphore', c.byref(self.fence), what)

    def __call__(self, name, *args):
        failed = getattr(self.lib, name)(*args)
        assert not failed, f'{name}: {failed}'

    def memory(self, bytes):
        """Address, descriptor, size"""
        size = -(-bytes // (2 << 20)) * (2 << 20)
        there, address, file = c.c_uint64(), c.c_uint64(), c.c_int()
        PINNED, FD, DEVICE, READ_WRITE = 1, 1, 1, 3
        self('cuMemCreate', c.byref(there), c.c_size_t(size), (c.c_int * 8)(PINNED, FD, DEVICE, 0), c.c_uint64(0))
        self('cuMemAddressReserve', c.byref(address), c.c_size_t(size), c.c_size_t(0), c.c_uint64(0), c.c_uint64(0))
        self('cuMemMap', address, c.c_size_t(size), c.c_size_t(0), there, c.c_uint64(0))
        self('cuMemSetAccess', address, c.c_size_t(size), (c.c_int * 3)(DEVICE, 0, READ_WRITE), c.c_size_t(1))
        self('cuMemExportToShareableHandle', c.byref(file), there, FD, c.c_uint64(0))
        return address, file.value, size

    def meet(self, does, value):  # Signal or Wait, in the order of the stream
        params = (c.c_uint64 * 18)(value)
        self(f'cu{does}ExternalSemaphoresAsync', c.byref(self.fence), params, 1, self.stream)

    def allocated(self, data, pitch):
        """An array in memory of cuMemAlloc, as programs have it, with a pitch"""
        address = c.c_uint64()
        self('cuMemAlloc_v2', c.byref(address), c.c_size_t(pitch * data.shape[0]))
        self('cuMemcpy2D_v2', self.rows(data, address, pitch, to_device=True))
        return address

    @staticmethod
    def rows(data, address, pitch, to_device):
        HOST, DEVICE = 1, 2
        host = (0, 0, HOST, data.ctypes.data, 0, 0, data.strides[0])
        device = (0, 0, DEVICE, 0, address.value, 0, pitch)
        ends = (*host, *device) if to_device else (*device, *host)
        return (c.c_uint64 * 16)(*ends, data[0].nbytes, data.shape[0])


@pytest.mark.skipif(not GPU, reason='needs RIFE_GPU')
def test_memory_of_cuda(other, gpu, small_model, tmp_path, monkeypatch):
    """CUDA writes late, in a stream that nobody waits for, and waits for the output in the same way"""
    video, bytes = Video(W, H, 32, 0, 0, 1, 0, 0, 1), W * H * 12
    a, b = ((np.random.default_rng(seed).integers(0, 256, (H, W, 3)) / 255).astype(np.float32) for seed in range(2))
    monkeypatch.setenv('CUDA_VISIBLE_DEVICES', GPU)  # the caller may have hidden all of them
    cuda = Cuda(other.fence)
    late = c.CFUNCTYPE(None, c.c_void_p)(lambda _: time.sleep(0.2))
    with Library(built('rife')).open(small_model, video, gpu=gpu, cache=tmp_path) as network:
        (expected,) = network.interpolate(frame([a] * 3, 1), frame([b] * 3, 2), 0.4)
        uses, there = [], []
        for _ in range(3):
            address, file, size = cuda.memory(bytes)
            info = MemoryInfo(OPAQUE_FD, file, other.fence, ROWS, size=size, stride=W * 12)
            uses.append(Shared(network.import_memory(info), wait=1)), there.append(address)
            os.close(file)
        uses[2].signal = 2
        cuda('cuLaunchHostFunc', cuda.stream, late, None)
        for address, data in zip(there, (a, b), strict=False):
            cuda('cuMemcpyHtoDAsync_v2', address, data.ctypes.data_as(c.c_void_p), c.c_size_t(bytes), cuda.stream)
        cuda.meet('Signal', 1)
        out, frames = Output(buffer=c.addressof(uses[2])), (shared_frame(uses[0], 3), shared_frame(uses[1], 4))
        failed = network.lib.rife_interpolate_one_of(
            network.handle, *map(c.byref, frames), c.c_float(0.4), 1, 0, c.byref(out)
        )
        assert not failed, network.library.error()
        made = np.empty_like(a)
        cuda.meet('Wait', 2)
        cuda('cuMemcpyDtoHAsync_v2', made.ctypes.data_as(c.c_void_p), there[2], c.c_size_t(bytes), cuda.stream)
        cuda('cuStreamSynchronize', cuda.stream)
        np.testing.assert_array_equal(made, expected)


@pytest.mark.skipif(not GPU, reason='needs RIFE_GPU')
@pytest.mark.parametrize(
    'kind', [(8, 0, 0, 1, 0, 0, 4), (32, 0, 0, 1, 0, 0, 1), (8, 1, 1, 0), (10, 1, 1, 0), (8, 0, 0, 1, 2 * W, 2 * H, 1)]
)
def test_addresses_of_cuda(gpu, small_model, tmp_path, monkeypatch, kind):
    """In `plane`, as the backend cuda takes them: any memory of CUDA, with rows of any length, in and out"""
    monkeypatch.setenv('CUDA_VISIBLE_DEVICES', GPU)
    cuda, video = Cuda(), Video(W, H, *kind)
    given = Video(video.given_width or W, video.given_height or H, *kind[:4], 0, 0, video.order)
    random = np.random.default_rng(0)

    def picture():
        if video.bits == 32:
            return [(random.integers(0, 256, s) / 255).astype(np.float32) for s in given.shapes()]
        planes = [random.integers(0, 1 << video.bits, s, video.dtype) for s in given.shapes()]
        if video.order == 4:
            planes[0][..., 3] = 255
        return planes

    def there(planes, id=0):
        kept, pitches = [], [p[0].nbytes + 64 for p in planes]
        for p, pitch in zip(planes, pitches, strict=True):
            kept.append(cuda.allocated(p, pitch))
        missing = (0,) * (3 - len(planes))
        return (
            kept,
            pitches,
            (c.c_void_p * 3)(*(a.value for a in kept), *missing),
            (c.c_ssize_t * 3)(*pitches, *missing),
        )

    a, b = picture(), picture()
    with Library(built('rife')).open(small_model, video, gpu=gpu, cache=tmp_path) as network:
        expected = network.interpolate(frame(a, 1), frame(b, 2), 0.4)
        frames = [Frame(id, *there(planes)[2:]) for id, planes in ((3, a), (4, b))]
        made = [np.zeros_like(p) for p in expected]
        kept, pitches, planes, strides = there(made)
        out = Output(planes, strides)
        failed = network.lib.rife_interpolate_one_of(
            network.handle, *map(c.byref, frames), c.c_float(0.4), 1, 0, c.byref(out)
        )
        assert not failed, network.library.error()
        for p, address, pitch, right in zip(made, kept, pitches, expected, strict=True):
            cuda('cuMemcpy2D_v2', cuda.rows(p, address, pitch, to_device=False))
            np.testing.assert_array_equal(p, right)
        with pytest.raises(Error, match='only a frame in the memory of the computer can be prepared'):
            network.prepare(frames[0], 0)
