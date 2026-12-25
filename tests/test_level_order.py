"""Which level is made ready next, of five"""

import ctypes as c

import pytest
from conftest import built

NONE = -1


@pytest.fixture(scope='module')
def core():
    return c.CDLL(str(built('rife_core')))


@pytest.mark.parametrize(
    ('asked', 'behind', 'ready', 'level'),
    [
        ([], [], [], NONE),
        ([], [3], [], NONE),
        ([4], [2, 3], [], 4),
        ([4], [2, 3], [4], 3),  # the next one if 4 is too slow
        ([2], [1, 0], [2, 1, 0], NONE),  # nobody has asked for the better ones
        ([4], [], [4], NONE),
        ([4, 1], [2], [], 1),  # the last request first
        ([4, 1], [2], [1], 4),  # then the others
        ([4], [0, 2], [0, 2, 4], NONE),
    ],
)
def test_the_next_level(core, asked, behind, ready, level):
    bits = lambda levels: sum(1 << x for x in levels)
    assert core.next_level(5, (c.c_int * len(asked))(*asked), len(asked), bits(behind), bits(ready)) == level
