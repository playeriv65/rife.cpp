"""The plugin around a stand-in for the network, which writes down what it was asked for."""

import re
from bisect import bisect_right
from fractions import Fraction
from itertools import accumulate

import numpy as np
import pytest
import vapoursynth as vs
from conftest import built

core = vs.core
FILM = Fraction(1001, 24000)
ENDLESS = (2**31 - 1) // 16  # length of the clip that mpv hands to a script


@pytest.fixture(scope='module')
def rife(small_model):
    core.std.LoadPlugin(str(built('rifecpp_stub')))
    return lambda clip, **options: core.rifecpp.RIFE(clip, model=str(small_model), **options)


@pytest.fixture
def log(tmp_path, monkeypatch):
    path = tmp_path / 'log'
    monkeypatch.setenv('RIFE_STUB_LOG', str(path))
    return lambda: path.read_text() if path.exists() else ''


def picture(n, h, w):
    """A square moves 8 pixels per frame over a pattern; from 100 on over another one."""
    y, x = np.mgrid[:h, :w]
    p = 100 + 40 * np.sin(x / 23) * np.cos(y / 17) if n < 100 else 120 + 90 * np.cos(x / 9 + y / 13)
    n %= 100
    left = w // 8 + 8 * n
    p[h // 4 : h // 2, left : left + w // 4] = 200
    return p


def video(numbers, durations=None, length=None, size=(240, 320), format=vs.YUV420P8, **props):
    """Frames are picture(numbers[i]); with durations the rate counts as variable."""
    h, w = size
    rate = {'fpsnum': 0, 'fpsden': 1} if durations else {'fpsnum': 24000, 'fpsden': 1001}
    clip = core.std.BlankClip(width=w, height=h, format=format, length=length or len(numbers), keep=True, **rate)

    def fill(n, f):
        f = f.copy()
        for p in range(3):
            plane = np.asarray(f[p])
            plane[:] = picture(numbers[n], *plane.shape) * 2 ** (f.format.bits_per_sample - 8)
        if durations:
            f.props['_DurationNum'], f.props['_DurationDen'] = durations[n].numerator, durations[n].denominator
        f.props.update(props)
        return f

    return clip.std.ModifyFrame(clip, fill)


def duration(f):
    return Fraction(f.props['_DurationNum'], f.props['_DurationDen'])


def computed(log):
    """(first frame, t) of every frame that the network made, in order"""
    return sorted((int(a) % 2**32, float(t)) for a, t in re.findall(r'^frame (\d+) \d+ t ([\d.]+)', log(), re.M))


@pytest.mark.parametrize(
    'options', [{'factor_num': 2}, {'factor_num': 5, 'factor_den': 2}, {'fps_num': 60}, {'fps_num': 144}]
)
def test_constant_rate(rife, log, options):
    out = rife(video(range(9)), **options)
    rate = (
        Fraction(options['fps_num'])
        if 'fps_num' in options
        else 1 / FILM * Fraction(options['factor_num'], options.get('factor_den', 1))
    )
    assert out.fps == rate
    frames = list(out.frames())
    assert all(duration(f) == 1 / rate for f in frames)
    assert 0 <= len(frames) / rate - 9 * FILM < 1 / rate
    places = [divmod(n / rate / FILM, 1) for n in range(len(frames))]
    expected = [(int(k), float(t)) for k, t in places if t and k < 8]
    assert computed(log) == [(k, pytest.approx(t, abs=1e-4)) for k, t in expected]


DURATIONS = [
    Fraction(1, 24),
    Fraction(1, 30),
    Fraction(1, 30),
    Fraction(1, 12),
    Fraction(1, 24),
    Fraction(1, 60),
    Fraction(1, 24),
    Fraction(1, 24),
] * 4


@pytest.mark.parametrize('factor', [Fraction(2), Fraction(5, 2), Fraction(3)])
def test_variable_rate_keeps_the_time_of_every_frame(rife, factor):
    out = rife(video(range(32), DURATIONS), factor_num=factor.numerator, factor_den=factor.denominator)
    start = [Fraction(0), *accumulate(DURATIONS)]
    shown = [Fraction(0), *accumulate(duration(f) for f in out.frames())]
    for n in range(out.num_frames - 3):
        k, t = divmod(n / factor, 1)
        assert shown[n] == start[int(k)] + t * DURATIONS[int(k)]


def test_variable_rate_to_a_fixed_one(rife, log):
    """As in mpv: the clip has no known end and no rate, only durations."""
    out = rife(video(range(32), DURATIONS, length=ENDLESS), fps_num=60)
    count = 50
    frames = [out.get_frame_async(n) for n in range(count)]
    assert all(duration(f.result()) == Fraction(1, 60) for f in frames)
    start = [Fraction(0), *accumulate(DURATIONS)]
    expected = []
    for n in range(count):
        k = bisect_right(start, Fraction(n, 60)) - 1
        t = (Fraction(n, 60) - start[k]) / DURATIONS[k]
        if t:
            expected.append((k, pytest.approx(float(t), abs=1e-3)))
    assert computed(log) == expected


def test_the_last_frame_of_a_player_has_no_duration(rife):
    unknown = Fraction(-999999, 1000000)
    clip = video(range(5), [FILM] * 4 + [unknown])
    *frames, last = [rife(clip, factor_num=2).get_frame(n) for n in range(9)]
    assert all(duration(f) == FILM / 2 for f in frames)
    assert duration(last) == unknown
    np.testing.assert_array_equal(np.asarray(last[0]), picture(4, 240, 320).astype(np.uint8))

    clip = video(range(6), [FILM] * 4 + [unknown] * 2, length=ENDLESS)
    assert duration(rife(clip, fps_num=60).get_frame(11)) == Fraction(1, 60)  # inside the frame of unknown length


def test_cuts_and_repeated_frames_are_not_computed(rife, log):
    """Only steps between different pictures of one scene go to the network."""
    out = rife(video([0, 0, 1, 1, 2, 2, 100, 101]))
    frames = [np.asarray(f[0]).copy() for f in out.frames()]
    assert computed(log) == [(1, 0.5), (3, 0.5), (6, 0.5)]
    np.testing.assert_array_equal(frames[11], frames[10])  # between the scenes the first one stays


def test_colors_reach_the_network(rife, log):
    for props in (
        {'_Range': 0, '_ChromaLocation': 2},
        {'_ColorRange': 0},
        {},
    ):  # _ColorRange counts the other way round
        rife(video(range(2), format=vs.YUV420P10, **props)).get_frame(1)
    rife(video(range(2), format=vs.RGB24)).get_frame(1)
    assert re.findall(r'full (\d) chroma (\d)', log()) == [('0', '2'), ('1', '0'), ('0', '0'), ('1', '0')]


@pytest.mark.parametrize(
    'format', [vs.YUV420P8, vs.YUV420P10, vs.YUV422P10, vs.YUV444P8, vs.YUV444P16, vs.RGB24, vs.RGB48]
)
def test_formats(rife, format):
    clip = video(range(2), format=format)
    out = rife(clip).get_frame(1)
    for p in range(3):
        np.testing.assert_array_equal(np.asarray(out[p]), np.asarray(clip.get_frame(1)[p]))


def test_a_new_filter_takes_over_the_network_of_the_last_one(rife, log):
    """What a seek in mpv does."""
    clip = video(range(4), size=(130, 170))
    for _ in range(3):
        rife(clip).get_frame(1)
    assert log().count('open 170x130') == 1
    rife(video(range(4), size=(120, 160))).get_frame(1)
    assert log().endswith(
        'close\nopen 160x120 8 bit, network 0 rows\n' + log().splitlines()[-1] + '\n'
    )  # never two at once


@pytest.mark.parametrize(
    'make, message',
    [
        (lambda r: r(core.std.BlankClip(format=vs.GRAY8)), '4:2:0, 4:2:2, 4:4:4 or RGB'),
        (lambda r: r(core.std.BlankClip(format=vs.YUV420PS)), '4:2:0, 4:2:2, 4:4:4 or RGB'),
        (lambda r: r(video(range(2)), fps_num=20), 'higher frame rate than the clip'),
        (lambda r: r(video(range(2), DURATIONS), fps_num=60), 'variable frame rate'),
        (lambda r: r(video(range(2)), gpu_id=7), 'GPU 7 does not exist'),
        (lambda r: r(video(range(2)), network_height=-1), 'not a number of lines'),
    ],
)
def test_says_what_is_wrong(rife, make, message):
    with pytest.raises(vs.Error, match=message):
        make(rife)
