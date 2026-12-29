"""The Python package around a stand-in for the network, which shows the nearer of the two pictures; test_library.py has the real one."""

import importlib.util
import sys
import types
from concurrent.futures import ThreadPoolExecutor

import check
import numpy as np
import pytest
import rife
import torch
from conftest import ABOUT, ROOT, random_state
from convert import layers, write

H, W = 90, 160
FILM_TO_60 = 60 / (24000 / 1001)


@pytest.fixture
def between(library, small_model, monkeypatch):
    monkeypatch.setattr(rife, 'loaded', lambda backend: library)
    return rife.Interpolator(small_model)


def picture(i, dtype=np.uint8):
    """Stripes that move by 3 pixels"""
    y, x = np.mgrid[:H, :W]
    p = np.stack([0.5 + 0.3 * np.sin((x - 3 * i) / 9 + c) * np.cos(y / 7) for c in range(3)], -1)
    return p.astype(dtype) if np.issubdtype(dtype, np.floating) else (p * np.iinfo(dtype).max).astype(dtype)


@pytest.mark.parametrize('dtype', [np.uint8, np.uint16, np.float16, np.float32, np.float64])
def test_the_result_has_the_type_of_the_pictures(between, dtype):
    a, b = picture(0, dtype), picture(1, dtype)
    for time, expected in ((0.2, a), (0.7, b)):
        made = between(a, b, time)
        assert made.dtype == dtype and made.shape == (H, W, 3)
        assert abs(made.astype(float) - expected).max() <= (1e-3 if np.issubdtype(dtype, np.floating) else 0)
    made = between(torch.from_numpy(a), torch.from_numpy(b), 0.7)
    assert made.dtype == torch.from_numpy(a).dtype and abs(made.double() - torch.from_numpy(b).double()).max() <= 1e-3


@pytest.mark.parametrize('factor, count', [(1, 5), (2, 9), (3, 13), (2.5, 11), (FILM_TO_60, 11), (1.75, 8)])
def test_frames_of_a_video(between, factor, count):
    pictures = [picture(i) for i in range(5)]
    made = list(between.frames(iter(pictures), factor))
    assert len(made) == count == rife.count(5, factor)
    for n, p in enumerate(made):
        np.testing.assert_array_equal(p, pictures[int(n / factor + 0.5)])
    assert list(between.frames([])) == [] and len(list(between.frames(pictures[:1], factor))) == 1


def test_cuts_are_kept(between):
    pictures = [picture(0), np.random.default_rng(0).integers(0, 255, (H, W, 3), np.uint8), picture(2)]
    for cuts, source in ((True, 0), (False, 1)):  # at 0.75
        np.testing.assert_array_equal(list(between.frames(pictures, 4, cuts))[3], pictures[source])


@pytest.mark.parametrize('shift', [(0, 19), (14, 14), (-10, 18)])
def test_fast_motion_is_no_cut(between, shift):
    """A camera that shakes by a fifth of the picture's height from one frame to the next"""
    coarse = torch.rand((1, 3, 16, 24), generator=torch.Generator().manual_seed(1))
    world = torch.nn.functional.interpolate(coarse, scale_factor=9, mode='bilinear')[0].permute(1, 2, 0).numpy()
    pictures = [world[y : y + H, x : x + W] for y, x in ((24, 24), (24 + shift[0], 24 + shift[1]))]
    np.testing.assert_array_equal(list(between.frames(pictures, 4))[3], pictures[1])


def test_pictures_of_a_stream(library, small_model, monkeypatch, tmp_path):
    """One after the other in the same memory, in BGR as OpenCV has them: each goes to the GPU once, and the result into memory that is there already"""
    monkeypatch.setattr(rife, 'loaded', lambda backend: library)
    monkeypatch.setenv('RIFE_STUB_LOG', str(tmp_path / 'log'))
    between, memory, out = rife.Interpolator(small_model), np.empty((H, W, 3), np.uint8), np.empty((H, W, 3), np.uint8)
    held = None
    for i in range(3):
        memory[:] = picture(i)
        now = rife.Picture(memory, bgr=True)
        memory[:] = 0
        for time, nearer in ((1 / 3, i - 1), (2 / 3, i)) if held else ():
            assert between(held, now, time, out=out) is out
            np.testing.assert_array_equal(out, picture(nearer))
        held = now
    frames = [line.split()[1:3] for line in (tmp_path / 'log').read_text().splitlines() if line.startswith('frame')]
    first = int(frames[0][0])
    assert now.kind[-1] == 3  # RIFE_BGR: the network sees the brightness, so red has to be red
    assert frames == [[str(first + a), str(first + a + 1)] for a in (0, 0, 1, 1)]


@pytest.mark.parametrize('made, source', [(np.float32, np.float16), (np.float16, np.float32), (np.uint8, np.uint8)])
def test_large_arrays_are_copied_in_pieces(made, source):
    a = (np.random.default_rng(0).random((1081, 1920, 3)) * (1 if np.issubdtype(source, np.floating) else 255)).astype(source)  # fmt: skip
    for given in (a, a[::-1, ::2], a[:0]):
        np.testing.assert_array_equal(rife.copy(np.empty(given.shape, made), given), given.astype(made))


def test_only_a_picture_that_is_kept_is_copied():
    a = picture(0, np.float32)
    assert rife.Picture.lent(a).on_host is a
    assert not np.shares_memory(rife.Picture(a).on_host, a)
    for given in (a[:, ::-1], a.astype(np.float16)):  # not as the library reads it
        np.testing.assert_array_equal(rife.Picture.lent(given).on_host, given.astype(np.float32))


@pytest.mark.parametrize('dtype', [np.uint8, np.float16])
def test_the_result_may_replace_a_picture(between, dtype):
    a, b = picture(0, dtype), picture(1, dtype)
    assert between(a, b, 0.7, out=a) is a
    np.testing.assert_array_equal(a, b)


def test_the_size_may_change(between):
    a, b = picture(0), picture(1)
    for size in (90, 64, 90):
        assert between(a[:size], b[:size]).shape == (size, W, 3)


def test_level(library, small_model, monkeypatch, tmp_path):
    monkeypatch.setattr(rife, 'loaded', lambda backend: library)
    monkeypatch.setenv('RIFE_STUB_LOG', str(tmp_path / 'log'))
    for level in ('smooth', 'balanced', 'quality', 'all/0', 'all/4'):
        rife.Interpolator(small_model, level)(picture(0), picture(1))
    levels = [line.split()[6] for line in (tmp_path / 'log').read_text().splitlines() if line.startswith('frame')]
    assert levels == ['0', '0', '1', '0', '1']


def test_parts_of_the_engine_can_be_turned_off(library, small_model, monkeypatch, tmp_path):
    monkeypatch.setattr(rife, 'loaded', lambda backend: library)
    monkeypatch.setenv('RIFE_STUB_LOG', str(tmp_path / 'log'))
    rife.Interpolator(small_model, off=['all', 'correction'], output_filter='bilinear')(picture(0), picture(1))
    assert ', off 15, filter bilinear' in (tmp_path / 'log').read_text()


def test_refused(between, small_model):
    a = picture(0)
    for first, second, message in (
        (a, a[:50], 'differ in size'),
        (a[..., 0], a, r'not \[90, 160\]'),
        (a.astype(int), a, 'int64'),
    ):
        with pytest.raises(ValueError, match=message):
            between(first, second)
    for out in (
        np.empty((H, W, 3), np.uint16),
        np.empty((H, W + 1, 3), np.uint8),
        np.empty((H, W, 6), np.uint8)[..., ::2],
    ):
        with pytest.raises(ValueError, match='out'):
            between(a, a, out=out)
    with pytest.raises(rife.Error, match='"medium" is no level'):
        rife.Interpolator(small_model, 'medium')(a, a)
    with pytest.raises(ValueError, match='less than 1'):
        list(between.frames([a], 0.5))
    with pytest.raises(rife.Error, match='cannot open it'):
        rife.Interpolator('none.gguf')(a, a)


def test_the_node_for_comfyui(library, small_model, monkeypatch):
    """With as much of ComfyUI as it uses"""
    monkeypatch.setattr(rife, 'loaded', lambda backend: library)
    monkeypatch.setattr(rife.Interpolator.__init__, '__defaults__', (small_model, 'best', 0, (), None, None, 'vulkan'))
    seen = []
    management = types.ModuleType('comfy.model_management')
    management.get_torch_device = lambda: torch.device('cpu')
    management.free_memory = lambda bytes, device: seen.append(device)
    management.soft_empty_cache = management.throw_exception_if_processing_interrupted = lambda: None
    utils = types.ModuleType('comfy.utils')
    utils.ProgressBar = lambda total: types.SimpleNamespace(update=seen.append)
    comfy = types.ModuleType('comfy')
    comfy.model_management, comfy.utils = management, utils
    for module in (comfy, management, utils):
        monkeypatch.setitem(sys.modules, module.__name__, module)
    spec = importlib.util.spec_from_file_location('rife_node', ROOT / 'comfyui/__init__.py')
    node = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(node)
    cls = node.NODE_CLASS_MAPPINGS['RifeCpp']
    images = torch.stack([torch.from_numpy(picture(i, np.float32)) for i in range(4)])
    values = {k: v[1]['default'] for k, v in cls.INPUT_TYPES()['required'].items() if k != 'images'}
    (out,) = cls().run(images, **{**values, 'factor': 2.5})
    assert out.shape == (8, H, W, 3) and out.dtype == torch.float32
    assert abs(out[4] - images[2]).max() < 1e-4  # at 1.6
    assert len(seen) == 1 + 8


def test_the_processor_is_the_last_device(library, small_model, monkeypatch):
    monkeypatch.setattr(rife, 'loaded', lambda backend: library)
    assert [d.name for d in rife.devices()] == ['stub', 'old', 'stub processor']
    assert rife.Interpolator(small_model).options['gpu'] == 0
    a, b = picture(0), picture(1)
    np.testing.assert_array_equal(rife.Interpolator(small_model, device=-1)(a, b, 0.7), b)


def test_the_processor_replaces_a_gpu_with_wrong_pictures(library, tmp_path, monkeypatch, caplog):
    monkeypatch.setattr(rife, 'loaded', lambda backend: library)
    path = tmp_path / 'checked.gguf'
    write(path, layers(random_state((32, 16), 2)), 'checked', [4, 2], check=check.packed(check.frame(0)), **ABOUT)
    monkeypatch.setenv('XDG_CACHE_HOME', str(tmp_path)), monkeypatch.setenv('LOCALAPPDATA', str(tmp_path))
    monkeypatch.setenv('RIFE_STUB_FAULTS', 'plain=wrong')
    a, b = picture(0), picture(1)
    np.testing.assert_array_equal(rife.Interpolator(path)(a, b, 0.7), b)
    assert [r.getMessage().endswith('the processor computes: stub processor') for r in caplog.records] == [True]
    with pytest.raises(rife.Error, match='wrong pictures'):
        rife.Interpolator(path, device=0)(a, b, 0.7)


def logged(path, *kinds):
    return [line.split() for line in path.read_text().splitlines() if line.split()[0] in kinds]


@pytest.fixture
def log(monkeypatch, tmp_path):
    monkeypatch.setenv('RIFE_STUB_LOG', str(tmp_path / 'log'))
    return tmp_path / 'log'


@pytest.mark.parametrize('dtype', [np.uint8, np.uint16, np.float16, np.float32])
@pytest.mark.parametrize('tensors', [False, True])
def test_a_picture_goes_straight_to_the_network(between, log, dtype, tensors):
    """The memory of the caller is free again at once, and nothing stays on the side of Python"""
    memory, last = np.empty((H, W, 3), dtype), None
    for i in range(4):
        memory[:] = picture(i, dtype)
        now = between.picture(torch.from_numpy(memory) if tensors else memory, bgr=True)
        memory[:] = 0
        assert 'on_host' not in vars(now) and now.kind[-1] == 3
        for time, nearer in ((0.3, i - 1), (0.7, i)) if last else ():
            made = between(last, now, time)
            assert (
                isinstance(made, torch.Tensor) == tensors
                and abs(np.asarray(made) - picture(nearer, dtype)).max() <= 1e-3
            )
        last = now
    del last, now
    prepared, released = ([x[1] for x in logged(log, kind)] for kind in ('prepare', 'release'))
    assert len(prepared) == 4 and prepared == released


def test_prepared_and_other_pictures_may_be_mixed(between):
    a, b = picture(0), picture(1)
    for first, second in ((between.picture(a), b), (a, between.picture(b)), (between.picture(a), rife.Picture(b))):
        np.testing.assert_array_equal(between(first, second, 0.3), a)
        np.testing.assert_array_equal(between(first, second, 0.7), b)


def test_pictures_keep_their_network_when_the_size_changes(between, log):
    a, b = between.picture(picture(0)), between.picture(picture(1))
    np.testing.assert_array_equal(between(picture(0)[:64], picture(1)[:64], 0.7), picture(1)[:64])
    np.testing.assert_array_equal(between(a, between.picture(picture(2)), 0.7), picture(2))
    np.testing.assert_array_equal(between(a, b, 0.7), picture(1))
    assert len(logged(log, 'open')) == 2
    del a, b
    between(picture(0)[:64], picture(1)[:64])
    assert logged(log, 'close')


def test_a_picture_of_another_interpolator_is_refused(between, small_model):
    other = rife.Interpolator(small_model).picture(picture(0))
    with pytest.raises(ValueError, match='another Interpolator'):
        between(other, picture(1))


def test_pictures_from_several_threads(between):
    def compute(i):
        a, b = (between.picture(picture(k)) for k in (i, i + 1))
        return between(a, b, 0.3), between(a, b, 0.7)

    with ThreadPoolExecutor(6) as threads:
        for i, made in enumerate(threads.map(compute, range(24))):
            for k in range(2):
                np.testing.assert_array_equal(made[k], picture(i + k))
