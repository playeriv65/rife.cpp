"""The methods beside the network (RIFE_OPPONENTS), on scenes whose motion is known: is it found, and does nothing else of the picture change?"""

import ctypes as c
import os

import numpy as np
import pytest
from conftest import GPU, LAVAPIPE, built
from rife.library import Frame, Library, Output, Video, frame

pytestmark = [
    pytest.mark.engine,
    pytest.mark.skipif(not (GPU or LAVAPIPE), reason="needs Mesa's Vulkan for the CPU (lavapipe) or RIFE_GPU"),
]
METHODS = {'dis': 1, 'memc': 2}
H, W = 360, 640


class Area(c.Structure):
    _fields_ = [(name, c.c_int) for name in ('x', 'y', 'width', 'height')]


@pytest.fixture(scope='module', params=[''] if GPU else ['', 'shaderFloat16'], ids=lambda lacks: lacks and 'no fp16')
def kit(request):
    with pytest.MonkeyPatch.context() as environment:
        if request.param:
            environment.setenv('RIFE_LACKS', request.param)
        library = Library(
            built(('rife_faulty' if os.environ.get('RIFE_LACKS') else 'rife-kit') if GPU else 'rife_emulated')
        )
        pictures = [c.POINTER(Frame)] * 2
        library.lib.rife_interpolate_beside.argtypes = [
            c.c_void_p, *pictures, c.c_float, c.c_int, c.c_int, Area, c.POINTER(Output)
        ]  # fmt: skip
        yield library


def beside(network, method, a, b, t=0.5, area=(0, 0, W, H)):
    out, target = network.output()
    if network.lib.rife_interpolate_beside(network.handle, a, b, t, 0, METHODS.get(method, 9), Area(*area), target):
        raise network.library.error()
    return out


def texture(seed, h, w):
    """Smooth, with details of 4 to 32 pixels, 0 to 1"""
    g = np.random.default_rng(seed)
    v = np.zeros((h, w))
    for size in (4, 8, 16, 32):
        coarse = g.random((h // size + 2, w // size + 2))
        y, x = np.arange(h) / size, np.arange(w) / size
        i, j = y.astype(int), x.astype(int)
        fy, fx = (y - i)[:, None], x - j
        v += (coarse[i][:, j] * (1 - fx) + coarse[i][:, j + 1] * fx) * (1 - fy)
        v += (coarse[i + 1][:, j] * (1 - fx) + coarse[i + 1][:, j + 1] * fx) * fy
    return (v - v.min()) / (v.max() - v.min())


def scene(at, h=H, w=W, kind='420', bits=8, full=False):
    """The background moves by (9, -4) pixels a frame, and a square in front of it by (-14, 6). at: time, a multiple of 1 / 2 for whole pixels"""
    x, y = round(18 * at / 2), round(-8 * at / 2)
    back = texture(1, h + 128, w + 128)[64 - y : 64 - y + h, 64 - x : 64 - x + w].copy()
    top, left = h // 3 + round(6 * at), w // 2 - round(14 * at)
    side = h // 3
    back[top : top + side, left : left + side] = texture(2, side, side)
    lowest, span = (0, 255) if full else (16, 219)
    luma = (lowest + span * back) * 2 ** (bits - 8)
    dtype = np.uint16 if bits > 8 else np.uint8
    if kind == 'rgb':
        return [np.round(luma).astype(dtype)] * 3
    half = luma[: h // 2 * 2, : w // 2 * 2].reshape(h // 2, 2, w // 2, 2).mean((1, 3))
    return [np.round(p).astype(dtype) for p in (luma, half, half)]


def apart(made, truth, bits):
    """Grey levels of 8 bits, without the edge that comes into the picture"""
    return [
        np.abs(m.astype(float) - t)[24:-24, 24:-24].mean() / 2 ** (bits - 8) for m, t in zip(made, truth, strict=True)
    ]


@pytest.mark.parametrize('method', METHODS)
@pytest.mark.parametrize('kind, bits', [('420', 8), ('420', 10), ('rgb', 8)])
def test_the_motion_is_found(kit, small_model, method, kind, bits):
    rgb = kind == 'rgb'
    a, truth, b = (scene(t, kind=kind, bits=bits, full=rgb) for t in (0, 1, 2))
    mixed = apart([(x.astype(float) + y) / 2 for x, y in zip(a, b, strict=True)], truth, bits)
    with kit.open(small_model, Video(W, H, bits, 1 - rgb, 1 - rgb, rgb)) as network:
        made = beside(network, method, frame(a, 1, full_range=rgb), frame(b, 2, full_range=rgb))
    for plane, (error, without) in enumerate(zip(apart(made, truth, bits), mixed, strict=True)):
        assert error < 0.2 * without, (plane, error, without)


@pytest.mark.parametrize(
    'area', [(322, 34, 201, 160), (322, 0, W - 322, H)]
)  # the second: the network makes only the rest
@pytest.mark.parametrize('method', METHODS)
def test_only_the_area_changes(kit, small_model, method, area):
    films = scene(0), scene(2)
    a, b = (frame(film, i + 1) for i, film in enumerate(films))
    x, y, w, h = area
    with kit.open(small_model, Video(W, H, 8, 1, 1)) as network:
        plain, whole = network.interpolate(a, b, level=0), beside(network, method, a, b)
        made = beside(network, method, a, b, area=area)
    for plane, (m, p, o) in enumerate(zip(made, plain, whole, strict=True)):
        s = 1 if plane else 0
        part = np.s_[y >> s : (y + h) >> s, x >> s : (x + w + s) >> s]
        # The same picture, though MEMC counts its most common vectors in and around the area
        assert (np.abs(m[part].astype(int) - o[part]) > 1).mean() < 0.01
        o[part] = p[part]
        assert (m[part] != p[part]).mean() > 0.3
        m[part] = p[part]
        np.testing.assert_array_equal(m, p)


def test_methods_and_times_do_not_disturb_each_other(kit, small_model):
    """A player asks for several times in turn, may change the method between two of them, and comes back after a jump"""
    films = [scene(t) for t in (0, 2, 4)]
    frames = [frame(film, i + 1) for i, film in enumerate(films)]
    ask = [('dis', 0, 0.4), ('memc', 0, 0.4), ('dis', 0, 0.8), ('dis', 1, 0.2), ('memc', 0, 0.8), ('dis', 0, 0.4)]
    with kit.open(small_model, Video(W, H, 8, 1, 1)) as network:
        got = [beside(network, method, frames[n], frames[n + 1], t) for method, n, t in ask]
    for (method, n, t), made in zip(ask, got, strict=True):
        with kit.open(small_model, Video(W, H, 8, 1, 1)) as network:
            for x, y in zip(made, beside(network, method, frames[n], frames[n + 1], t), strict=True):
                np.testing.assert_array_equal(x, y)


@pytest.mark.parametrize('method', METHODS)
def test_vectors_in_disorder_do_not_change_the_picture(kit, small_model, method):
    """In noise the vectors that land on a block of the new frame are many and all different, and arrive in another order every time"""
    g = np.random.default_rng(0)
    films = [[g.integers(16, 236, p.shape, np.uint8) for p in scene(0)] for _ in range(2)]
    a, b = (frame(film, i + 1) for i, film in enumerate(films))
    with kit.open(small_model, Video(W, H, 8, 1, 1)) as network:
        want, _, *more = (beside(network, method, a, b, t) for t in (0.4, 0.8, 0.4, 0.4, 0.4))
    for made in more:
        for x, y in zip(made, want, strict=True):
            np.testing.assert_array_equal(x, y)


def test_a_field_of_the_frames_before_helps_no_less(kit, small_model):
    frames = [scene(t) for t in (0, 2, 4)]
    with kit.open(small_model, Video(W, H, 8, 1, 1)) as network:
        for n in range(2):
            made = beside(network, 'memc', frame(frames[n], n + 1), frame(frames[n + 1], n + 2))
    mixed = [(x.astype(float) + y) / 2 for x, y in zip(*frames[1:], strict=True)]
    assert apart(made, scene(3), 8)[0] < 0.2 * apart(mixed, scene(3), 8)[0]


@pytest.mark.parametrize('method', METHODS)
@pytest.mark.parametrize('w, h', [(64, 48), (130, 74), (854, 90)])
def test_small_pictures(kit, small_model, method, w, h):
    still = scene(0, h, w)
    with kit.open(small_model, Video(w, h, 8, 1, 1)) as network:
        made = beside(network, method, frame(still, 1), frame(still, 2), area=(0, 0, w, h))
    for x, y in zip(made, still, strict=True):
        assert np.abs(x.astype(int) - y).max() <= 1


def test_what_cannot_be_is_refused(kit, small_model):
    films = scene(0), scene(2)
    a, b = (frame(film, i + 1) for i, film in enumerate(films))
    with kit.open(small_model, Video(W, H, 8, 1, 1)) as network:
        with pytest.raises(Exception, match='no such method'):
            beside(network, 'svp', a, b)
        for area in ((0, 0, 0, H), (-2, 0, 8, 8)):
            with pytest.raises(Exception, match='area'):
                beside(network, 'dis', a, b, area=area)
