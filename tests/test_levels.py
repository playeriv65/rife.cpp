"""Levels by name, and which of them the presets mean on a GPU (src/core/levels.h)"""

import ctypes as c
import itertools

import pytest
from conftest import built

HD = (1080, ((360, 3), (480, 3), (720, 3), (720, 4), (0, 4)))
QHD = (1440, ((480, 3), (720, 3), (1080, 3), (1080, 4), (0, 4)))
UHD = (0, ((480, 3), (720, 3), (1080, 3), (1080, 4), (0, 4)))
OWN = (0, ((0, 0), (0, 1), (0, 2)))  # a model with levels that nobody has compared


@pytest.fixture(scope='module')
def core():
    return c.CDLL(str(built('rife_core')))


def text(level):
    return f'{level[0] or "all"}/{level[1]}'


def given(size):
    frame, levels = size
    return frame, (c.c_int * (2 * len(levels)))(*sum(levels, ())), len(levels)


@pytest.mark.parametrize(
    'size, name, level, stays',
    [
        (HD, 'smooth', '360/3', False),
        (HD, 'balanced', '720/3', False),
        (HD, 'quality', '720/4', False),  # all lines take twice as long and look no better
        (HD, '720/3', '720/3', True),
        (HD, 'max-720/3', '720/3', False),
        (HD, 'all/4', 'all/4', True),
        (HD, '1080/4', 'all/4', True),
        (HD, '1080/3', '720/3', True),  # one that this size does not have: the best one that is no larger
        (HD, '100/3', '360/3', True),
        (QHD, 'quality', '1080/4', False),
        (UHD, '720/4', '720/3', True),
        (UHD, '2160/4', '1080/4', True),
        (UHD, 'all/4', 'all/4', True),
        (OWN, 'smooth', 'all/0', False),
        (OWN, 'balanced', 'all/1', False),
        (OWN, 'quality', 'all/2', False),
        *(
            (HD, name, None, False)
            for name in ('', 'best', '720', '720/', '/4', 'x/4', '720/4/', '720:4', '-1/4', 'max-quality', '720/4 ')
        ),
    ],
)
def test_names(core, size, name, level, stays):
    found = c.c_int()
    n = core.find_level(*given(size), name.encode(), c.byref(found))
    assert (None if n < 0 else text(size[1][n]), bool(found.value)) == (level, stays)


def search(core, size, *looks, hint=-1):
    """Balanced and quality at 60 and at 120 frames per second, which levels were timed, and smooth. `looks`: what the levels take the first time, the second time, ..."""
    found, keeps_up, asked, place = (c.c_int * 6)(), (c.c_int * 2)(), (c.c_int * 20)(), c.c_int(hint)
    took = [ms for look in looks for ms in look]
    n = core.find_presets(
        *given(size), (c.c_double * len(took))(*took), len(looks), c.byref(place), found, keeps_up, asked
    )
    names = [text(size[1][level]) for level in found]
    assert names[0] == names[3]
    return names[1:3], names[4:], list(keeps_up), [text(size[1][level]) for level in asked[:n]], place.value, names[0]


@pytest.mark.parametrize(
    'took, at_60, at_120, keeps_up, timed',
    [  # 20.8 ms for a new frame at 60: up to 9.4 of them are balanced, up to 12.5 quality; at 120 half of that
        ([1, 1.2, 1.5, 2, 4], ['720/4', '720/4'], ['720/4', '720/4'], [1, 1], ['480/3', '720/3', '720/4']),
        ([2.4, 3, 4.6, 7.4, 14], ['720/4', '720/4'], ['720/3', '720/3'], [1, 1], ['480/3', '720/3', '720/4']),
        ([6.5, 8, 9, 18, 40], ['720/3', '720/3'], ['360/3', '360/3'], [1, 1], ['480/3', '720/3', '720/4', '360/3']),
        ([2.5, 3.5, 6.2, 9.5, 19], ['720/3', '720/4'], ['480/3', '720/3'], [1, 1], ['480/3', '720/3', '720/4']),
        ([15, 20, 25, 45, 99], ['360/3', '360/3'], ['360/3', '360/3'], [1, 0], ['480/3', '360/3']),
        ([30, 40, 50, 90, 200], ['360/3', '360/3'], ['360/3', '360/3'], [0, 0], ['480/3', '360/3']),
    ],
)
def test_presets_follow_the_times(core, took, at_60, at_120, keeps_up, timed):
    assert search(core, HD, took)[:4] == (at_60, at_120, keeps_up, timed)


@pytest.mark.parametrize(
    'size, took, balanced, quality',
    [  # a Radeon 780M in a browser: with 0.3 instead of 0.45 balanced was no better than smooth above 1080p
        (HD, [2.5, 3.5, 6.2, 9.5], '720/3', '720/4'),
        (QHD, [4.4, 6.6, 11.0, 18.7], '720/3', '1080/3'),
        (UHD, [6.7, 8.7, 14.5, 99], '720/3', '720/3'),
    ],
)
def test_balanced_is_better_than_smooth_where_there_is_time(core, size, took, balanced, quality):
    assert search(core, size, [*took, 999])[0] == [balanced, quality]


@pytest.mark.parametrize(
    'took, hint, timed',
    [
        ([1.5, 1.7, 1.9, 2.9, 7], 3, ['1080/4']),  # a fast GPU: one level says everything
        ([7.4, 9.1, 12.9, 22, 69], 3, ['1080/4', '720/3', '1080/3', '480/3']),
        ([30, 40, 50, 90, 200], 0, ['480/3']),
    ],
)
def test_a_search_begins_where_the_one_before_ended(core, took, hint, timed):
    assert search(core, UHD, took, hint=hint)[3] == timed


def test_the_search_finds_what_timing_all_of_them_finds(core):
    """Whatever the times are, as long as a better level takes longer or as long"""
    steps = (1.5, 2.9, 5, 11, 19, 30)
    for took in itertools.combinations_with_replacement(steps, 4):
        for hint in range(-1, 4):
            at_60, at_120, _, timed, place, smooth = search(core, UHD, (*took, 99), hint=hint)
            known = [n for n in range(4) if text(UHD[1][n]) in timed]
            fastest = min(known, key=lambda n: (took[n], -n)) if 0 in known else 0  # noqa: B023
            best = lambda limit: max((n for n in range(4) if took[n] <= limit), default=fastest)  # noqa: B023
            expected = [text(UHD[1][best(1000 / 48 * share)]) for share in (0.45, 0.6, 0.225, 0.3)]
            assert at_60 + at_120 == expected and len(timed) == len(set(timed)) and smooth == text(UHD[1][fastest])
            assert place == max((n for n in range(4) if took[n] <= 12.5), default=0)


def test_a_level_that_is_slower_than_a_better_one_is_timed_again(core):
    """More work cannot be faster: other programs used the GPU meanwhile. A Radeon 780M, 4K, with somebody at the computer"""
    disturbed, quiet = [8.5, 7.4, 11.1, 20, 99], [6.1, 7.4, 11.1, 20, 99]
    at_60, at_120, _, timed, _, _ = search(core, UHD, disturbed, quiet, hint=1)
    assert timed == ['720/3', '1080/3', '1080/4', '480/3', '480/3']
    assert (at_60, at_120) == (['720/3', '1080/3'], ['480/3', '480/3'])


def test_the_shortest_of_three_looks_counts(core):
    looks = [9, 13, 6, 20, 99], [4.5, 14, 6, 20, 99], [9, 5, 6, 20, 99]
    at_60, at_120, _, timed, _, _ = search(core, UHD, *looks, hint=2)
    assert timed == ['1080/3', '1080/4', '480/3', '480/3', '720/3', '720/3', '720/3']
    assert (at_60, at_120) == (['1080/3', '1080/3'], ['480/3', '1080/3'])
    assert search(core, UHD, looks[0], hint=2)[3].count('480/3') == 3  # and then it stays


@pytest.mark.parametrize(
    'took, smooth, at_60, at_120, keeps_up',
    [
        ([8.5, 7.4, 11.1, 20], '720/3', ['720/3', '1080/3'], ['720/3', '720/3'], [1, 1]),
        ([7.4, 7.4, 11.1, 20], '720/3', ['720/3', '1080/3'], ['720/3', '720/3'], [1, 1]),
        ([7.3, 7.4, 11.1, 20], '480/3', ['720/3', '1080/3'], ['480/3', '480/3'], [1, 1]),
    ],
)
def test_no_preset_is_slower_than_a_better_one(core, took, smooth, at_60, at_120, keeps_up):
    """Where it stays so however often it is timed"""
    for hint in range(-1, 4):
        found = search(core, UHD, [*took, 99], hint=hint)
        assert (found[5], *found[:3]) == (smooth, at_60, at_120, keeps_up)


def test_smooth_is_the_fastest_and_not_the_best_of_the_faster_ones(core):
    assert search(core, UHD, [10, 8, 9.5, 30, 99])[5] == '720/3'


def test_the_fastest_level_says_whether_the_gpu_keeps_up(core):
    assert search(core, UHD, [22, 20, 25, 40, 99])[:3] == (['720/3', '720/3'], ['720/3', '720/3'], [1, 0])


def test_a_model_without_one_of_the_levels(core):
    """The others are still compared"""
    some = (0, ((480, 3), (720, 3), (1080, 3), (0, 4)))
    assert search(core, some, [1, 1, 1, 1])[0] == ['1080/3', '1080/3']


@pytest.mark.parametrize(
    'name, level, stays', [('smooth', 0, False), ('720/4', 0, True), ('max-all/4', 0, False), ('best', -1, False)]
)
def test_a_name_without_a_network(library, name, level, stays):
    wish = library.lib.rife_find_level(None, name.encode())
    assert (wish.level, bool(wish.stays)) == (level, stays)
