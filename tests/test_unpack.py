"""The library's own reading of what CMake compresses, the kernels (src/engine/vulkan/unpack.cpp)"""

import ctypes as c
import lzma
import random

import pytest
from conftest import built


def unpacked(packed, size):
    out = (c.c_uint8 * size)()
    return bytes(out) if c.CDLL(str(built('rife_core'))).unpack_xz(packed, len(packed), out, size) else None


def words(n):
    """Like kernels: 32-bit words, most of them seen before, near or far"""
    r, all_ = random.Random(1), []
    while len(all_) < n:
        at = r.randrange(len(all_) + 1)
        all_ += all_[at : at + r.randrange(300)] + [r.randrange(1 << r.choice((4, 9, 32)))]
    return b''.join(w.to_bytes(4, 'little') for w in all_[:n])


@pytest.mark.parametrize('data', [bytes(100_000), words(700_000)], ids=['zeros', 'like kernels'])
def test_it_reads_what_xz_writes(data):
    assert unpacked(lzma.compress(data, preset=9), len(data)) == data
    odd = {'id': lzma.FILTER_LZMA2, 'preset': 6, 'lc': 1, 'lp': 2, 'pb': 0}
    assert unpacked(lzma.compress(data, filters=[odd]), len(data)) == data


def test_what_it_cannot_read_is_an_error():
    packed = lzma.compress(bytes(4000))
    assert unpacked(packed, 3996) is None and unpacked(packed, 4004) is None  # another size
    noise = random.Random(2).randbytes(4000)
    assert unpacked(lzma.compress(noise), 4000) is None  # xz stores it as it is
