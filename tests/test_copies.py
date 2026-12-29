"""Pictures on their way between the caller's memory and the engine's, src/engine/copies.h."""

import ctypes as c

import numpy as np
import pytest
from conftest import built


@pytest.fixture(scope='module')
def core():
    return c.CDLL(str(built('rife_core')))


def pointer(array):
    return c.c_void_p(array.ctypes.data)


@pytest.mark.parametrize('n', [65536, 13])  # and a rest behind the last eight
def test_floating_point_becomes_the_nearest_code(core, n):
    codes = np.arange(65536, dtype=np.uint16)[-n:]
    samples, back = np.empty(n, np.float32), np.empty(n, np.uint16)
    core.samples_of(pointer(codes), pointer(samples), c.c_int64(n))
    core.codes_of(pointer(samples), pointer(back), c.c_int64(n))
    np.testing.assert_array_equal(back, codes)
    assert samples[-1] == 1 and abs(samples - codes / 65535).max() < 1e-7
    between = np.random.default_rng(0).random(n, np.float32)
    core.codes_of(pointer(between), pointer(back), c.c_int64(n))
    np.testing.assert_array_equal(back, np.floor(between * np.float32(65535) + np.float32(0.5)))
    odd = np.resize(np.float32([-1, 2, np.nan, np.inf, -np.inf, 0]), n)
    core.codes_of(pointer(odd), pointer(back), c.c_int64(n))
    np.testing.assert_array_equal(back, np.resize([0, 65535, 0, 65535, 0, 0], n))


@pytest.mark.parametrize('rows, bytes, gap', [(1080, 5760, 0), (1080, 5760, 64), (3, 3 << 20, 0), (1, 100, 0)])
def test_rows_are_shared_by_threads(core, rows, bytes, gap):
    rng, callers = np.random.default_rng(0), 3
    source = rng.integers(0, 256, (rows, bytes + 2 * gap), np.uint8)
    made = np.full((callers, rows, bytes + gap), 7, np.uint8)
    strides = [c.c_int64(n) for n in (made.strides[1], source.strides[0], bytes)]
    core.copy_rows(pointer(made), strides[0], pointer(source), *strides[1:], rows, callers)
    for copy in made:
        np.testing.assert_array_equal(copy[:, :bytes], source[:, :bytes])
        assert (copy[:, bytes:] == 7).all()
