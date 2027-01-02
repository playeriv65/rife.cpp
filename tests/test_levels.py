"""Levels by name, and which of them the presets mean on a GPU (src/core/levels.h)"""

import ctypes as c
import itertools

import pytest
from conftest import built
from rife.library import Error, Video

HD = (1080, ((360, 3), (480, 3), (720, 3), (720, 4), (0, 4)))
QHD = (1440, ((480, 3), (720, 3), (1080, 3), (1080, 4), (0, 4)))
UHD = (0, ((480, 3), (720, 3), (1080, 3), (1080, 4), (0, 4)))
OWN = (0, ((0, 0), (0, 1), (0, 2)))  # a model with levels that nobody has compared


@pytest.fixture(scope='module')
def core():
    return c.CDLL(str(built('rife_core')))


def text(level):
    return f'{level[0] or "full"}-{level[1] + 1}'


def given(size):
    frame, levels = size
    return frame, (c.c_int * (2 * len(levels)))(*sum(levels, ())), len(levels)


@pytest.mark.parametrize(
    'size, name, level, stays',
    [
        (HD, 'smooth', '360-4', False),
        (HD, 'balanced', '720-4', False),
        (HD, 'quality', '720-5', False),  # all lines take twice as long and look no better
        (HD, 'max-720-4', '720-4', False),
        ((640, HD[1]), '720-5', '720-5', True),
        (HD, 'full-5', '1080-5', True),
        (HD, '1080-5', '1080-5', True),
        (HD, '1080-4', '720-4', True),  # one that this size does not have: the best one that is no larger
        (HD, '100-4', '360-4', True),
        (QHD, 'quality', '1080-5', False),
        (UHD, '2160-5', '2160-5', True),
        (UHD, 'full-5', '2160-5', True),
        (OWN, 'balanced', '2160-2', False),
        *(
            (HD, name, None, False)
            for name in (
                '',
                'best',
                '720',
                '-5',
                'x-5',
                '720-5-',
                '720-0',
                '720/4',
                'all/4',
                'max-720/4',
                'max-quality',
            )
        ),
    ],
)
def test_names(core, size, name, level, stays):
    shorter = size[0] or 2160
    reported = c.create_string_buffer(32)
    found = c.c_int()
    args = *given(size), shorter
    n = core.find_level(*args, name.encode(), c.byref(found), reported)
    assert (None if n < 0 else reported.value.decode(), bool(found.value)) == (level, stays)
    if n >= 0:
        assert core.find_level(*args, reported.value, c.byref(found), reported) == n


@pytest.mark.parametrize('width, height, lines', [(1080, 1920, 1080), (1920, 800, 800)])
def test_whole_picture(library, small_model, width, height, lines):
    with library.open(small_model, Video(width, height, 8, 1, 1)) as network:
        level = network.find_level('full-2').level
        assert network.level_name(level) == f'{lines}-2'
        assert network.find_level(network.level_name(level)).level == level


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
        ([1, 1.2, 1.5, 2, 4], ['720-5', '720-5'], ['720-5', '720-5'], [1, 1], ['480-4', '720-4', '720-5']),
        ([2.4, 3, 4.6, 7.4, 14], ['720-5', '720-5'], ['720-4', '720-4'], [1, 1], ['480-4', '720-4', '720-5']),
        ([6.5, 8, 9, 18, 40], ['720-4', '720-4'], ['360-4', '360-4'], [1, 1], ['480-4', '720-4', '720-5', '360-4']),
        ([15, 20, 25, 45, 99], ['360-4', '360-4'], ['360-4', '360-4'], [1, 0], ['480-4', '360-4']),
        ([30, 40, 50, 90, 200], ['360-4', '360-4'], ['360-4', '360-4'], [0, 0], ['480-4', '360-4']),
    ],
)
def test_presets_follow_the_times(core, took, at_60, at_120, keeps_up, timed):
    assert search(core, HD, took)[:4] == (at_60, at_120, keeps_up, timed)


@pytest.mark.parametrize(
    'took, hint, timed',
    [
        ([1.5, 1.7, 1.9, 2.9, 7], 3, ['1080-5']),  # a fast GPU: one level says everything
        ([7.4, 9.1, 12.9, 22, 69], 3, ['1080-5', '720-4', '1080-4', '480-4']),
        ([30, 40, 50, 90, 200], 0, ['480-4']),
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
    assert timed == ['720-4', '1080-4', '1080-5', '480-4', '480-4']
    assert (at_60, at_120) == (['720-4', '1080-4'], ['480-4', '480-4'])


@pytest.mark.parametrize(
    'quick, p99, open_',
    [  # an idle OnePlus 15, whose times never stay the same for long
        (2.8, 4.06, 0),  # 720-5 at 1080p: fast enough for everything either way
        (4.8, 5.39, 0),
        (5.1, 7.26, 1),  # quality at 120 frames per second needs 6.25
        (13, 40, 0),  # too slow either way
        (9, 13, 1),
    ],
)
def test_a_disturbance_counts_where_it_may_have_changed_a_preset(core, quick, p99, open_):
    core.presets_hang_on.argtypes = c.c_double, c.c_double
    assert core.presets_hang_on(quick, p99) == open_


def test_the_shortest_of_three_looks_counts(core):
    looks = [9, 13, 6, 20, 99], [4.5, 14, 6, 20, 99], [9, 5, 6, 20, 99]
    at_60, at_120, _, timed, _, _ = search(core, UHD, *looks, hint=2)
    assert timed == ['1080-4', '1080-5', '480-4', '480-4', '720-4', '720-4', '720-4']
    assert (at_60, at_120) == (['1080-4', '1080-4'], ['480-4', '1080-4'])
    assert search(core, UHD, looks[0], hint=2)[3].count('480-4') == 3  # and then it stays


@pytest.mark.parametrize(
    'took, smooth, at_60, at_120, keeps_up',
    [
        ([7.4, 7.4, 11.1, 20], '720-4', ['720-4', '1080-4'], ['720-4', '720-4'], [1, 1]),
        ([7.3, 7.4, 11.1, 20], '480-4', ['720-4', '1080-4'], ['480-4', '480-4'], [1, 1]),
    ],
)
def test_no_preset_is_slower_than_a_better_one(core, took, smooth, at_60, at_120, keeps_up):
    """Where it stays so however often it is timed"""
    for hint in range(-1, 4):
        found = search(core, UHD, [*took, 99], hint=hint)
        assert (found[5], *found[:3]) == (smooth, at_60, at_120, keeps_up)
    assert search(core, UHD, [10, 8, 9.5, 30, 99])[5] == '720-4'  # the fastest, not the best of the faster ones


def test_more_blocks_than_the_model_has_are_refused(library, small_model):
    """Two blocks: "480-9" is no level of it, whatever the size of the video; a size without a level takes a smaller one"""
    with library.open(small_model, Video(1280, 720, 8, 1, 1)) as network:
        assert network.find_level('720-2').level == network.find_level('max-2160-2').level == 1
        for name in ('480-3', 'max-480-9', 'full-5'):
            with pytest.raises(Error, match=f'{name} is no level of this model, which has 2 blocks'):
                network.find_level(name)


@pytest.mark.parametrize(
    'name, level, stays', [('smooth', 0, False), ('720-5', 0, True), ('max-full-5', 0, False), ('best', -1, False)]
)
def test_a_name_without_a_network(library, name, level, stays):
    wish = library.lib.rife_find_level(None, name.encode())
    assert (wish.level, bool(wish.stays)) == (level, stays)


@pytest.mark.parametrize(
    'name, message',
    [
        ('720/4', '720/4 is now written 720-5'),
        ('max-360/3', 'max-360/3 is now written max-360-4'),
        ('all/4', 'all/4 is now written full-5'),
    ],
)
def test_the_old_way_of_writing_a_level_is_refused(library, name, message):
    assert library.lib.rife_find_level(None, name.encode()).level == -1
    assert library.lib.rife_error().decode() == message
