"""How the channels of a layer are cut into steps of the matrix units (steps.h), from the list of a driver"""

import ctypes as c

import pytest
from conftest import built

# M x N x K, and whether the sums are fp32, as the drivers list them
NVIDIA = [(16, n, k, fp32) for fp32 in (0, 1) for n, k in ((16, 16), (8, 16), (8, 8))]
AMD = [(16, 16, 16, 0), (16, 16, 16, 1)]
ADRENO = [(64, 64, 16, 0)]
ARC_A, XE2 = [(8, 8, 16, 1)], [(8, 16, 16, 1)]


def cut(listed, channels):
    """(M, N, whether the sums are fp32), and the input channels of every step"""
    lib, shape, steps = c.CDLL(str(built('rife_core'))), (c.c_int * 3)(), (c.c_int * 64)()
    flat = [int(v) for step in listed for v in step]
    n = lib.cut_into_steps((c.c_int * len(flat))(*flat), len(listed), channels, shape, steps)
    return tuple(shape), steps[:n]


@pytest.mark.parametrize(
    'listed, channels, shape, steps',
    [
        (NVIDIA, 24, (16, 8, 1), [16, 8]),
        (NVIDIA, 40, (16, 8, 1), [16, 16, 8]),
        (NVIDIA, 64, (16, 8, 1), [16] * 4),
        (NVIDIA, 8, (16, 8, 1), [8]),
        (NVIDIA, 20, (16, 8, 1), [16, 8]),  # padded by 4
        (NVIDIA, 28, (16, 8, 1), [16, 16]),
        (NVIDIA[:1] + NVIDIA[3:4], 24, (16, 16, 1), [16, 16]),
        ([(16, 8, 16, 1), *AMD], 24, (16, 16, 1), [16, 16]),  # the kernels of 16 x 8 need its step of 8 inputs too
        (AMD, 24, (16, 16, 1), [16, 16]),
        (AMD, 40, (16, 16, 1), [16] * 3),
        (ADRENO, 24, (64, 64, 0), [16, 16]),
        (ARC_A, 24, (8, 8, 1), [16, 16]),
        (XE2, 96, (8, 16, 1), [16] * 6),
        ([], 24, (0, 0, 0), [16, 16]),
        ([(16, 16, 32, 1)], 24, (0, 0, 0), [16, 16]),
    ],
)
def test_cut(listed, channels, shape, steps):
    assert cut(listed, channels) == (shape, steps)
