"""The backend for CUDA, which is a second library (src/engine/loaded.cpp): how it is found and called, with the stand-in for the network; and on a GPU, whether it makes
the same pictures as Vulkan and PyTorch. All tests of test_engine.py run with it too: RIFE_GPU=<UUID> RIFE_BACKEND=cuda."""

import ctypes
import json
import shutil
import subprocess
import sys
import warnings
from types import SimpleNamespace

import numpy as np
import pytest
import rife
import torch
from conftest import BUILD, GPU, ROOT, built
from reference import ALL_PARTS, Reference
from rife.library import Error, Library, Video, frame
from test_engine import pictures, psnr, rgb

MAIN, SECOND = ('rife.dll', 'rife-cuda.dll') if sys.platform == 'win32' else ('librife.so', 'librife-cuda.so')
VIDEO = (64, 48, 8, 0, 0, 1)


@pytest.fixture
def alone(tmp_path):
    """The stand-in without the second library"""
    return shutil.copy(built('rife_stub_shared'), tmp_path / MAIN)


@pytest.fixture
def both(alone):
    shutil.copy(built('rife_stub_cuda'), alone.parent / SECOND)
    return alone


def test_the_second_library_is_missing(alone, small_model):
    script = f"""
import sys
sys.path.insert(0, {str(ROOT / 'python')!r})
from rife.library import Error, Library, Video
Library({str(alone)!r}).open({str(small_model)!r}, Video{VIDEO})  # the other backend does not need it
library = Library({str(alone)!r}, 'cuda')
for call in (library.gpus, lambda: library.open({str(small_model)!r}, Video{VIDEO})):
    try:
        call()
    except Error as e:
        print(e)
"""  # in a process of its own: a library that is loaded already is found by its name
    said = subprocess.run([sys.executable, '-c', script], capture_output=True, text=True, check=True).stdout
    assert said.count(f'{SECOND}, which is not beside') == 2, said


def test_a_backend_that_does_not_exist(alone, small_model):
    with pytest.raises(Error, match='"metal" is neither vulkan nor cuda'):
        Library(alone, 'metal').open(small_model, Video(*VIDEO))


def test_every_call_reaches_the_second_library(both, small_model, tmp_path, monkeypatch):
    log = tmp_path / 'log'
    monkeypatch.setenv('RIFE_STUB_LOG', str(log))
    library = Library(both, 'cuda')
    assert library.gpus() == Library(both).gpus()
    a, b = (np.full((3, 48, 64), value, np.uint8) for value in (10, 200))
    frames = frame(list(a), 1), frame(list(b), 2)
    with library.open(small_model, Video(*VIDEO)) as network:
        assert network.levels() == 2 and network.ready(1) and network.pick_level(1e9, 1) == 1
        assert (np.stack(network.interpolate(*frames, 0.9)) == 200).all() and network.milliseconds >= 0
        assert (np.stack(network.passed(frames[0])) == 10).all()
        assert network.compare(*frames).brightest == library.compare(network.video, *frames).brightest
        network.set_gap(0.5)
    lines = log.read_text().splitlines()
    assert sum(line.startswith('open') for line in lines) == 1 and 'gap 0.50' in lines and lines[-1].startswith('close')


def test_an_error_of_the_second_library(both, small_model):
    with pytest.raises(Error, match='GPU 7 does not exist'):
        Library(both, 'cuda').open(small_model, Video(*VIDEO), gpu=7)


@pytest.mark.skipif(sys.platform != 'linux', reason='tests ELF symbol binding')
def test_cuda_opens_when_the_main_library_is_global(both, small_model):
    script = f"""
import ctypes
import resource
import sys

resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
sys.path.insert(0, {str(ROOT / 'python')!r})
from rife.library import Library, Video

path = {str(both)!r}
ctypes.CDLL(path, mode=ctypes.RTLD_GLOBAL)
with Library(path, 'cuda').open({str(small_model)!r}, Video{VIDEO}):
    pass
"""
    result = subprocess.run(
        [sys.executable, '-X', 'faulthandler', '-c', script], capture_output=True, text=True, timeout=30
    )
    assert result.returncode == 0, result.stderr


class OnCard(torch.Tensor):
    """In the memory of the computer, where the stand-in can read it, and says that it is on a GPU"""

    is_cuda, card = True, 0
    device = property(lambda self: torch.device('cuda', self.card))


@pytest.fixture
def on_card(both, monkeypatch):
    monkeypatch.setattr(rife, 'loaded', lambda backend: Library(both, backend))
    monkeypatch.setattr(torch.cuda, 'synchronize', lambda gpu: None)
    monkeypatch.setattr(torch.version, 'cuda', '13.0')
    monkeypatch.setattr(torch.cuda, 'get_device_properties', lambda gpu: SimpleNamespace(uuid=str(gpu)))

    def pictures(card):
        made = [torch.full((48, 64, 3), value, dtype=torch.uint8).as_subclass(OnCard) for value in (10, 200)]
        for picture in made:
            picture.card = card
        return made

    return pictures


def used(between, a, b):
    """The backend that has computed, and what Python warned of in two calls"""
    with warnings.catch_warnings(record=True) as said:
        warnings.simplefilter('always')
        for _ in range(2):
            assert (np.asarray(between(a, b, 0.9, out=torch.zeros(48, 64, 3, dtype=torch.uint8))) == 200).all()
    return between.library.backend, [str(w.message) for w in said]


@pytest.mark.parametrize('named, card, backend, warning', [
    ({}, 0, 'cuda', None),
    ({}, 1, 'vulkan', 'not on that GPU'),  # one that the engine does not run on
    ({}, 7, 'vulkan', 'not on that GPU'),  # as without the second library: an error instead of a GPU
    ({'backend': 'vulkan'}, 0, 'vulkan', None),  # its memory is read there too
    ({'device': 0}, 0, 'vulkan', None),
    ({'device': 0}, 1, 'vulkan', 'not on that GPU'),
])  # fmt: skip
def test_tensors_on_a_gpu_choose_the_backend(on_card, small_model, named, card, backend, warning):
    used_backend, said = used(rife.Interpolator(small_model, **named), *on_card(card))
    assert used_backend == backend
    assert len(said) == bool(warning) and all(warning in text for text in said)


def test_a_missing_model_is_named_with_cuda_too(on_card):
    with pytest.raises(Error, match='cannot open it'):
        rife.Interpolator('none.gguf')(*on_card(0))


def test_tensors_of_rocm_are_not_for_cuda(on_card, small_model, monkeypatch):
    monkeypatch.setattr(torch.version, 'cuda', None)
    assert used(rife.Interpolator(small_model), *on_card(0)) == ('vulkan', [])


def test_the_first_picture_chooses_for_good(on_card, small_model):
    between, there = rife.Interpolator(small_model), on_card(0)
    here = [torch.tensor(np.asarray(picture)) for picture in there]
    assert used(between, *here) == ('vulkan', [])
    assert used(between, *there) == ('vulkan', [])  # on the GPU of the network


needs_a_gpu = pytest.mark.skipif(
    not (GPU and list(BUILD.rglob(SECOND))), reason='needs RIFE_GPU and a build with RIFE_CUDA'
)


@pytest.mark.engine
@needs_a_gpu
def test_both_backends_make_the_same_pictures(tmp_path, capsys):
    """Every level of a model against the network in PyTorch with fp32, and against each other: dB of all samples of a frame at two times"""
    model = ROOT / 'models/rife-4.25-lite-enhanced-20261223.gguf'
    if not model.is_file():
        pytest.skip('needs the released model in models/')
    h, w = 1080, 1920
    a, b = pictures(2, h, w)
    network_in_torch = Reference(model)
    rows = []
    libraries = [Library(built('rife'), backend) for backend in ('vulkan', 'cuda')]
    networks = [
        x.open(model, Video(w, h, 8, 0, 0, 1), gpu=x.gpu(GPU), cache=tmp_path, network_height=480, off=ALL_PARTS)
        for x in libraries
    ]
    for level in range(networks[0].levels()):
        for t in (0.5, 0.2):
            vulkan, cuda = (np.stack(x.interpolate(rgb(a, 1), rgb(b, 2), t, level)) for x in networks)
            expected = network_in_torch.planes(
                *(torch.from_numpy(x) / 255 for x in (a, b)), t, level, 480, rgb=True, off=ALL_PARTS
            )
            each = 10 * np.log10(255**2 / max(((vulkan.astype(float) - cuda) ** 2).mean(), 1e-9))
            rows.append((level, t, psnr(vulkan, expected, 255), psnr(cuda, expected, 255), each))
    table = '\n'.join(
        ['level    t  Vulkan-fp32  CUDA-fp32  CUDA-Vulkan']
        + ['{:5} {:4} {:12.1f} {:10.1f} {:12.1f}'.format(*row) for row in rows]
    )
    with capsys.disabled():
        print(f'\n{table}')
    assert min(min(row[3:]) for row in rows) >= 60, table


class OnGpu:
    """An array in the memory of CUDA, as library.py reads arrays"""

    driver = None

    def __init__(self, array):
        if OnGpu.driver is None:
            OnGpu.driver, context, device = ctypes.CDLL('libcuda.so.1'), ctypes.c_void_p(), ctypes.c_int()
            self.driver.cuInit(0)
            self.driver.cuDeviceGet(ctypes.byref(device), 0)
            self.driver.cuDevicePrimaryCtxRetain(ctypes.byref(context), device)
            self.driver.cuCtxPushCurrent_v2(context)
        self.array, self.ctypes, self.strides = array, self, array.strides
        address = ctypes.c_uint64()
        assert not self.driver.cuMemAlloc_v2(ctypes.byref(address), ctypes.c_size_t(array.nbytes))
        self.data = address.value
        where = ctypes.c_uint64(self.data), array.ctypes.data_as(ctypes.c_void_p), ctypes.c_size_t(array.nbytes)
        assert not self.driver.cuMemcpyHtoD_v2(*where)

    def back(self):
        made = np.empty_like(self.array)
        where = made.ctypes.data_as(ctypes.c_void_p), ctypes.c_uint64(self.data), ctypes.c_size_t(made.nbytes)
        assert not self.driver.cuMemcpyDtoH_v2(*where)
        return made

    def __del__(self):
        self.driver.cuMemFree_v2(ctypes.c_uint64(self.data))


@pytest.mark.engine
@needs_a_gpu
@pytest.mark.parametrize('video', [(203, 101, 8, 1, 1), (203, 101, 10, 1, 0), (203, 101, 8, 0, 0, 1, 300, 150), (203, 101, 32, 0, 0, 1, 0, 0, 1)])  # fmt: skip
def test_frames_in_the_memory_of_cuda(tmp_path, small_model, video):
    """Give what frames in the memory of the computer give, and stay there: planes, scaled down, samples of a pixel side by side"""
    library, video = Library(built('rife'), 'cuda'), Video(*video)
    given = Video(video.given_width, video.given_height, 8, 0, 0, 1) if video.given_width else video
    random = np.random.default_rng(0)
    a, b = (
        [
            (random.random(shape) * (1 if video.bits == 32 else (1 << video.bits) - 1)).astype(video.dtype)
            for shape in given.shapes()
        ]
        for _ in range(2)
    )
    with library.open(small_model, video, gpu=library.gpu(GPU), cache=tmp_path) as network:
        expected = network.interpolate(frame(a, 1), frame(b, 2), 0.4)
        change = network.compare(frame(a, 1), frame(b, 2))
        there = [[OnGpu(plane) for plane in planes] for planes in (a, b, [np.zeros_like(p) for p in expected])]
        frames = frame(there[0], 3), frame(there[1], 4)
        network.interpolate(*frames, 0.4, out=there[2])
        for made, right in zip(there[2], expected, strict=True):
            np.testing.assert_array_equal(made.back(), right)
        for made, right in zip(network.interpolate(*frames, 0.4), expected, strict=True):  # in there, out here
            np.testing.assert_array_equal(made, right)
        assert network.compare(*frames).cut == change.cut
        upwards = frame(there[0], 5)
        upwards.stride[0] *= -1
        with pytest.raises(Error, match='top to bottom'):
            network.interpolate(upwards, frames[1])


@pytest.mark.engine
@needs_a_gpu
def test_the_program_with_cuda(tmp_path):
    program = built('rife', program=True)
    listed = json.loads(
        subprocess.run([program, 'device.list', 'backend=cuda'], capture_output=True, check=True).stdout
    )
    assert GPU.removeprefix('GPU-') in [item['uuid'] for item in listed['items']]
    hidden = subprocess.run(
        [program, 'device.list', 'backend=cuda'], capture_output=True, text=True, env={'CUDA_VISIBLE_DEVICES': ''}
    )
    assert hidden.returncode and 'CUDA' in hidden.stdout + hidden.stderr


@pytest.mark.engine
@needs_a_gpu
def test_what_cuda_does_not_have(small_model):
    library = Library(built('rife'), 'cuda')
    with pytest.raises(Error, match='does not exist, there are'):
        library.open(small_model, Video(*VIDEO), gpu=99)
