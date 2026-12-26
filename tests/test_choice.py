"""The choice of a level while a film with 24 frames per second plays at 60, on GPUs that only exist here."""

import ctypes as c
from collections import Counter
from itertools import pairwise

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
    lib.choice_new.argtypes = [c.POINTER(c.c_double), c.c_int, c.POINTER(c.c_int), c.c_int, c.c_int]
    lib.choice_delete.argtypes = [c.c_void_p]
    lib.choice_pick.argtypes = [c.c_void_p, c.c_double, c.c_int, c.c_double]
    lib.choice_add.argtypes = [c.c_void_p, c.c_int, c.c_uint64, c.c_double, c.c_double]
    lib.choice_turn.argtypes = [c.c_void_p, c.c_int, c.c_double]
    lib.choice_ready.argtypes = [c.c_void_p, c.c_int, c.c_double]
    lib.choice_milliseconds.argtypes = [c.c_void_p, c.c_int]
    lib.choice_milliseconds.restype = c.c_double
    return lib


def new_choice(core, alone, automatic=None, used=-1):
    automatic = automatic or range(len(alone))
    return core.choice_new(
        (c.c_double * len(alone))(*alone), len(alone), (c.c_int * len(automatic))(*automatic), len(automatic), used
    )


@pytest.fixture
def play(core):
    made = []

    def play(gpu, seconds, best=4, change=None, automatic=None):
        """Levels of the new frames, with their times"""
        choice = new_choice(core, gpu.alone, automatic)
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
    assert share(used, 3, 25) > 0.97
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
    assert share(used, 3, 25, 60) > 0.97
    assert share(used, 3, 64, 120) < 0.05  # 29
    assert share(used, 3, 165, 200) > 0.9


def test_a_pause_between_the_frames_of_a_pair(core):
    """Longer than times are kept: a player was paused, and goes on with the second new frame between the same two"""
    choice = new_choice(core, [5, 10])
    for pair in range(30):
        core.choice_add(choice, 0, pair, 5, pair / 24)
    for pause in (0, 60, 120):
        core.choice_add(choice, 0, 29, 5, 2 + pause)
        assert core.choice_pick(choice, BUDGET, 1, 2 + pause) in (0, 1)
    core.choice_delete(choice)


def test_limits(play):
    assert share(play(Gpu([1, 2, 3, 4, 5]), 60, best=2), 2) == 1
    assert share(play(Gpu([40, 50, 60, 70, 80]), 60), 0) == 1


def test_a_level_that_is_not_worth_its_time_is_never_tried(play):
    """Not on a GPU that has time for all, nor on the way up or down"""
    assert share(play(Gpu([1, 2, 3, 4, 5]), 60, automatic=[0, 1, 2, 3]), 3) == 1

    def change(gpu, now):
        gpu.others = 12 if 20 <= now < 40 else 1

    used = play(Gpu([1, 2, 3, 4, 5]), 120, change=change, automatic=[0, 2, 4])
    assert {k for _, k in used} == {0, 2, 4} and share(used, 0, 30, 40) > 0.9 and share(used, 4, 100, 120) == 1


@pytest.mark.parametrize(
    'ready, best, picked',
    [
        ([], 4, [-1]),
        ([(2, 9)], 2, [-1, 2]),  # the one that is wanted comes first
        ([(4, 30), (3, 20), (2, 14)], 4, [-1, -1, -1, 2]),  # too slow: the film waits for one that is not
        (
            [(4, 30), (3, 20), (2, 18), (1, 16), (0, 15)],
            4,
            [-1, -1, -1, -1, -1, 0],
        ),  # all are: the fastest one leaves frames out
        (
            [(0, 3), (1, 5), (2, 9), (3, 13), (4, 20)],
            4,
            [-1, 0, 1, 2, 3, 3],
        ),  # at once to the better one, which nobody has to try out
        ([(3, 13), (4, 14)], 3, [-1, 3, 3]),
    ],
)
def test_only_levels_that_are_ready_are_picked(core, ready, best, picked):
    choice = new_choice(core, [0] * 5)
    seen = [core.choice_pick(choice, BUDGET, best, 0)]
    for level, alone in ready:
        assert core.choice_milliseconds(choice, level) == 0
        core.choice_ready(choice, level, alone)
        assert core.choice_milliseconds(choice, level) == alone
        seen.append(core.choice_pick(choice, BUDGET, best, 0))
    core.choice_delete(choice)
    assert seen == picked


def test_goes_on_from_the_level_of_an_earlier_time(core):
    choice = new_choice(core, [2, 3, 5], used=1)
    seen = {}
    for n in range(24 * 15):
        level = core.choice_pick(choice, BUDGET, 2, n / 24)
        core.choice_add(choice, level, n, 4, n / 24)
        seen.setdefault(level, n / 24)
    core.choice_delete(choice)
    assert list(seen) == [1, 2]  # not at once the best one that fits
    assert seen[2] > 9


def test_a_level_that_becomes_too_slow_before_a_faster_one_is_ready(core):
    choice = new_choice(core, [0] * 3)
    core.choice_ready(choice, 2, 10)
    assert core.choice_pick(choice, BUDGET, 2, 0) == 2
    for pair in range(30):
        core.choice_add(choice, 2, pair, 25, 1 + pair / 24)
    assert core.choice_pick(choice, BUDGET, 2, 2.3) == -1
    core.choice_ready(choice, 1, 5)  # 12.5 at the clock of now
    assert core.choice_pick(choice, BUDGET, 2, 2.4) == 1
    core.choice_delete(choice)


def turns(core, choice, begin, end, late):
    """A player that shows 60 pictures per second, of which some are late: late(now, level) is their share. The times of the others are always short. The levels with
    the time at which each began"""
    used, owed = [], 0.0
    for n in range(int(begin * 60), int(end * 60)):
        now = n / 60
        level = core.choice_pick(choice, BUDGET, 3, now)
        if not used or used[-1][1] != level:
            used.append((now, level))
        owed += late(now, level)
        core.choice_turn(choice, owed >= 1, now)
        if owed >= 1:
            owed -= 1
        elif n % 2:  # the others are frames of the film
            core.choice_add(choice, level, int(now * 24), 7, now)
    return used


def test_late_frames_lower_the_level_whatever_their_times_say(core):
    """The GPU has time by its own clock, but the browser and other programs take the rest"""
    choice = new_choice(core, [6, 8, 10, 11])
    used = turns(core, choice, 0, 5, lambda now, level: 0)
    assert [level for _, level in used] == [3]
    used = turns(core, choice, 5, 60, lambda now, level: (0, 0.2, 0.3, 0.4)[level])
    core.choice_delete(choice)
    assert used[1][0] < 6  # within a second
    lasted = {level: [b - a for (a, k), (b, _) in pairwise(used) if k == level] for level in range(4)}
    assert max(max(lasted[level], default=0) for level in (1, 2, 3)) < 1.01
    assert sum(lasted[0]) + 60 - used[-1][0] > 45


def test_a_few_late_frames_change_nothing(core):
    choice = new_choice(core, [6, 8, 10, 11])
    used = turns(core, choice, 0, 60, lambda now, level: 0.05)
    core.choice_delete(choice)
    assert [level for _, level in used] == [3]
