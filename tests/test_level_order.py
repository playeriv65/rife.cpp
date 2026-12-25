"""Which level is made ready next, of five"""

import ctypes as c

import pytest
from conftest import built

NONE, NOT_ASKED = -1, -2


@pytest.fixture(scope='module')
def core():
    return c.CDLL(str(built('rife_core')))


@pytest.mark.parametrize(
    ('asked', 'ready', 'level'),
    [
        ([], [], NOT_ASKED),
        ([4], [], 4),
        ([4], [4], 3),  # the next one if 4 is too slow
        ([2], [2, 1, 0], 3),
        ([4, 1], [], 1),  # the last request first
        ([4, 1], [1], 4),  # then the others
        ([4], [0, 1, 2, 3, 4], NONE),
    ],
)
def test_the_next_level(core, asked, ready, level):
    assert core.next_level(5, (c.c_int * len(asked))(*asked), len(asked), sum(1 << r for r in ready)) == level


def test_a_request_while_the_thread_looks_for_one(core):
    """The thread once took it for the end of its work: no level became ready, and a film had no new frames"""
    assert core.asked_while_looking(20000) == 0
