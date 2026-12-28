"""Which outputs between two frames have a run of the network for their own time (src/core/intervals.h)"""

import ctypes as c

import pytest
from conftest import built

SHARED_RUN = 1  # rife_part
FAST, SLOW = 65, 63  # pixels of motion in a frame with 1080 lines


@pytest.fixture
def intervals():
    lib = c.CDLL(str(built('rife_core')))
    lib.intervals_new.restype = c.c_void_p
    lib.intervals_delete.argtypes = [c.c_void_p]
    lib.intervals_alone.argtypes = [c.c_void_p, c.c_uint64, c.c_uint64, c.c_float]
    lib.intervals_moved.argtypes = [c.c_void_p, c.c_uint64, c.c_uint64, c.c_double]
    lib.intervals_will_share.argtypes = [c.c_void_p, c.c_uint64]
    made = []

    def play(steps, *, off=0, realtime=True, size=(1920, 1080)):
        """steps: (a, b, time) of an output, or (a, b, 'moved', pixels), or (a, 'will share'). What the calls return"""
        i = lib.intervals_new(off, realtime, *size)
        made.append(i)

        def call(s):
            if s[1] == 'will share':
                return lib.intervals_will_share(i, s[0])
            return lib.intervals_moved(i, *s[:2], s[3]) if s[2] == 'moved' else lib.intervals_alone(i, *s)

        return [bool(call(s)) for s in steps]

    yield play
    for i in made:
        lib.intervals_delete(i)


@pytest.mark.parametrize(
    ('steps', 'given', 'alone'),
    [
        ([(1, 2, 0.4), (1, 2, 0.8)], {}, [False, False]),
        ([(1, 2, 0.4), (1, 2, 0.8)], {'off': SHARED_RUN}, [True, True]),
        (
            [(1, 2, 0.5), (2, 3, 0.4), (2, 3, 0.8), (3, 4, 0.2)],
            {},
            [False, True, True, False],
        ),  # after one with one output
        ([(1, 2, 0.5), (1, 2, 0.5), (2, 3, 0.4)], {}, [False, False, True]),  # the same output again is not another one
        ([(1, 2, 0.5), (5, 6, 0.4)], {}, [False, False]),  # a cut between them
        # In playback fast motion before speaks for more runs, also when the last one is not known yet
        ([(1, 2, 0.4), (1, 2, 0.8), (1, 2, 'moved', FAST), (2, 3, 0.4)], {}, [False, False, False, True]),
        ([(1, 2, 0.4), (1, 2, 0.8), (1, 2, 'moved', SLOW), (2, 3, 0.4)], {}, [False, False, False, False]),
        (
            [(1, 2, 0.4), (1, 2, 0.8), (1, 2, 'moved', FAST), (2, 3, 0.2), (2, 3, 0.6), (3, 4, 0.4)],
            {},
            [False, False, False, True, True, True],
        ),
        # A file looks at the interval itself
        ([(1, 2, 0.4), (1, 2, 'moved', FAST), (1, 2, 0.8)], {'realtime': False}, [False, True, True]),
        ([(1, 2, 0.4), (1, 2, 'moved', SLOW), (1, 2, 0.8)], {'realtime': False}, [False, False, False]),
        (
            [(1, 2, 0.4), (1, 2, 0.8), (1, 2, 'moved', FAST), (2, 3, 0.4)],
            {'realtime': False},
            [False, False, True, False],
        ),
        # Pixels of the frame, counted as if its shorter side had 1080
        ([(1, 2, 0.4), (1, 2, 'moved', FAST), (1, 2, 0.8)], {'realtime': False, 'size': (3840, 2160)}, [False] * 3),
        ([(1, 2, 0.4), (1, 2, 'moved', 33), (1, 2, 0.8)], {'realtime': False, 'size': (540, 960)}, [False, True, True]),
        # Two outputs that shared a run at the same time: both are made again
        (
            [(1, 2, 0.4), (1, 2, 0.8), (1, 2, 'moved', FAST), (1, 2, 'moved', FAST)],
            {'realtime': False},
            [False, False, True, True],
        ),
    ],
)
def test_who_has_a_run_of_its_own(intervals, steps, given, alone):
    assert intervals(steps, **given) == alone


@pytest.mark.parametrize(
    ('steps', 'given', 'shares'),
    [
        ([(1, 2, 0.4), (1, 2, 0.8), (2, 3, 0.2)], {}, True),
        ([(1, 2, 0.4), (1, 2, 0.8), (2, 3, 0.2)], {'off': SHARED_RUN}, False),
        ([(1, 2, 0.5), (2, 3, 0.5)], {}, False),  # one output each
        ([(1, 2, 0.4), (1, 2, 0.8)], {}, False),  # how many outputs the last one has is not known yet
        ([(1, 2, 0.4), (1, 2, 0.8), (1, 2, 'moved', FAST), (2, 3, 0.2)], {}, False),
        ([(1, 2, 0.4), (1, 2, 0.8), (2, 3, 0.2), (2, 3, 'moved', FAST)], {}, False),
        ([], {}, False),
    ],
)
def test_whether_the_next_interval_will_share_a_run(intervals, steps, given, shares):
    """Asked when its later frame has just arrived, while the one from 2 to 3 is still shown"""
    assert intervals([*steps, (3, 'will share')], **given)[-1] is shares


def test_backwards_before_the_motion_is_known(intervals):
    """Two intervals that each begin where the other one ends: looking for the last motion that is known once went in circles"""
    assert intervals([(1, 2, 0.4), (1, 2, 0.8), (2, 1, 0.4)]) == [False, False, False]


def test_an_interval_is_forgotten_after_eight_more(intervals):
    steps = [(0, 1, 0.5), *[(10 * k, 10 * k + 1, 0.5) for k in range(1, 9)], (1, 2, 0.4)]
    assert intervals(steps)[-1] is False
