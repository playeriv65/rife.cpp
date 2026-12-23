"""The choice of a level while a film with 24 frames per second plays at 60, on GPUs that only exist here."""

import ctypes as c
from collections import Counter

import pytest
from conftest import built

BUDGET = 0.7 * 1000 / 48  # ms per new frame, of which there are 48 in a second


class Gpu:
    """alone: ms of a new frame at every level with the highest clock; the second one between the same two frames takes a third, up to level `shared`. The clock is
    such that the GPU is busy for 60% of the time, but not below `slowest`"""

    def __init__(self, alone, slowest=1.0, shared=4):
        self.alone, self.slowest, self.shared, self.clock, self.others = alone, slowest, shared, 1.0, 1.0
        self.busy = []

    def frame(self, level, second, now):
        work = self.alone[level] / (3 if second and level <= self.shared else 1) * self.others
        self.busy = [(t, x) for t, x in self.busy if now - t < 0.3] + [(now, work)]
        ms = work / self.clock
        self.clock = min(1, max(self.slowest, sum(x for _, x in self.busy) / 300 / 0.6))
        return ms


@pytest.fixture(scope='module')
def core():
    lib = c.CDLL(str(built('rife_core')))
    lib.choice_new.restype = c.c_void_p
    lib.choice_new.argtypes = [c.POINTER(c.c_double), c.c_int]
    lib.choice_delete.argtypes = [c.c_void_p]
    lib.choice_pick.argtypes = [c.c_void_p, c.c_double, c.c_int, c.c_double]
    lib.choice_add.argtypes = [c.c_void_p, c.c_int, c.c_uint64, c.c_double, c.c_double]
    return lib


@pytest.fixture
def play(core):
    made = []

    def play(gpu, seconds, best=4, change=None):
        """Levels of the new frames, with their times"""
        choice = core.choice_new((c.c_double * len(gpu.alone))(*gpu.alone), len(gpu.alone))
        made.append(choice)
        used = []
        for n in range(int(seconds * 24)):
            for second in (False, True):
                now = (n + second / 2) / 24
                if change:
                    change(gpu, now)
                level = core.choice_pick(choice, BUDGET, best, now)
                core.choice_add(choice, level, n, gpu.frame(level, second, now), now)
                used.append((now, level))
        return used

    yield play
    for choice in made:
        core.choice_delete(choice)


def share(used, level, begin=0, end=1e9):
    levels = Counter(k for t, k in used if begin <= t < end)
    return levels[level] / sum(levels.values())


@pytest.mark.parametrize('slowest', [1, 0.5, 0.3])
def test_the_best_level_that_fits(play, slowest):
    """Level 3 takes 13.3 ms on the mean of a pair, level 4 takes 20. A clock that sinks hides that"""
    gpu = Gpu([8, 10, 14, 20, 30], slowest)
    used = play(gpu, 300)
    assert share(used, 3, 10) > 0.97
    assert share(used, 4) == 0  # not even tried: a third too slow


def test_a_level_that_just_fails_is_tried_less_and_less(play):
    used = play(Gpu([8, 10, 14, 20, 22], shared=3), 1800)  # 13.3 and 22, not the 14.7 that level 3 lets expect
    assert share(used, 3) > 0.98
    assert share(used, 4, 0, 60) > share(used, 4, 1200, 1800)
    assert share(used, 4, 1200, 1800) < 0.005


def test_another_program_uses_the_gpu(play):
    def change(gpu, now):
        gpu.others = 2.2 if 60 <= now < 120 else 1

    used = play(Gpu([8, 10, 14, 20, 30]), 200, change=change)
    assert share(used, 3, 10, 60) > 0.97
    assert share(used, 3, 64, 120) < 0.05  # 29
    assert share(used, 3, 150, 200) > 0.95


def test_a_pause_between_the_frames_of_a_pair(core):
    """Longer than times are kept: a player was paused, and goes on with the second new frame between the same two"""
    choice = core.choice_new((c.c_double * 2)(5, 10), 2)
    for pair in range(30):
        core.choice_add(choice, 0, pair, 5, pair / 24)
    for pause in (0, 60, 120):
        core.choice_add(choice, 0, 29, 5, 2 + pause)
        assert core.choice_pick(choice, BUDGET, 1, 2 + pause) in (0, 1)
    core.choice_delete(choice)


def test_limits(play):
    assert share(play(Gpu([1, 2, 3, 4, 5]), 60, best=2), 2) == 1
    assert share(play(Gpu([40, 50, 60, 70, 80]), 60), 0) == 1
