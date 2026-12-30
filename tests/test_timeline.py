"""Picture and sound stay in step through a film of two hours: every output frame shows the time at which it is seen. mpv gives the length of a frame in
microseconds, rounded; the sound follows the exact time stamps of the file."""

import ctypes as c
import itertools
from fractions import Fraction

import numpy as np
import pytest
from conftest import FILMS, built

HOURS = 2
FILM, TV = Fraction(1001, 24000), Fraction(1001, 30000)


@pytest.fixture(scope='module')
def timeline():
    return c.CDLL(str(built('rife_core')))


def array(values, type=np.int64):
    return np.ascontiguousarray(values, type)


def pointer(a):
    return a.ctypes.data_as(c.c_void_p)


def constant(length):
    return [length] * int(HOURS * 3600 / length)


def mixed():
    """Film and television in turn, a still picture of 5 seconds now and then"""
    lengths = []
    while sum(map(len, lengths)) < HOURS * 3600 * 27:
        lengths += [[FILM] * 4000, [Fraction(5)], [TV] * 3000, [Fraction(1, 7)]]
    return sum(lengths, [])


SOURCES = {'film': constant(FILM), '24': constant(Fraction(1, 24)), 'television': constant(TV), 'mixed': mixed()}


def stamps(lengths, clock):
    """Time stamps [s] as the file has them, whole ticks of its clock; the sound follows these"""
    exact = np.cumsum([0.0, *map(float, lengths)])
    return np.round(exact * clock) / clock


@pytest.mark.parametrize('clock', [1000, 90000, 24000 * 5], ids=['milliseconds', 'MPEG', 'exact'])
@pytest.mark.parametrize('source', SOURCES)
@pytest.mark.parametrize(
    'step',
    [Fraction(1, 60), Fraction(50, 2997), Fraction(417083 * 199, 10**7 * 997)],
    ids=['60', '59.94 as a number', '997/199 of film in units of 100 ns'],
)
@pytest.mark.parametrize('keep', [0, 1], ids=['', 'keep'])
def test_two_hours_without_drift(timeline, source, clock, step, keep):
    pts = stamps(SOURCES[source], clock)
    num = array(np.round(np.diff(pts) * 1e6))  # as mpv hands them over
    den = np.full_like(num, 10**6)
    count = int(pts[-1] / step) + 100
    frame, t = np.zeros(count, np.int64), np.zeros(count)
    ratio = c.c_int64(step.numerator), c.c_int64(step.denominator)
    n = timeline.by_time(pointer(num), pointer(den), c.c_int64(len(num)), *ratio, keep, pointer(frame), pointer(t))
    assert n * step > HOURS * 3600 - 1
    k, t = frame[:n], t[:n]
    shown = pts[k] + t * (pts[np.minimum(k + 1, len(pts) - 1)] - pts[k])
    late = (np.arange(n) * float(step) - shown) * 1e3  # ms

    if keep:  # whole output frames per source frame: up to half of one early or late, never more
        assert abs(late).max() < float(step) / 2 * 1e3 + 1.2
        assert set(k[t == 0]) >= set(range(len(pts) - 100))  # every source frame is shown
    else:
        assert abs(late).max() < 1.6
        assert abs(np.mean(late[-36000:]) - np.mean(late[:36000])) < 0.5


@pytest.mark.parametrize('source', SOURCES)
@pytest.mark.parametrize('clock', [90000, 24000 * 5], ids=['MPEG', 'exact'])
def test_a_factor_keeps_the_length_of_the_film(timeline, source, clock):
    """Twice the source divides every frame by itself: the player adds up the lengths it gets back."""
    pts = stamps(SOURCES[source], clock)
    num = array(np.round(np.diff(pts) * 1e6))
    den = np.full_like(num, 10**6)
    timeline.unround(pointer(num), pointer(den), c.c_int64(len(num)))
    assert abs(np.cumsum(num / den) - pts[1:]).max() < 4e-3


def test_a_clip_with_a_rate(timeline):
    """VapourSynth clips that know their rate, as whole files have it: exact to the end"""
    for source, step in (
        (FILM, Fraction(1, 60)),
        (FILM, FILM / 2),
        (Fraction(1, 24), Fraction(1001, 60000)),
        (TV, Fraction(1, 50)),
    ):
        ratio, count = step / source, int(HOURS * 3600 / step)
        ratio = c.c_int64(ratio.numerator), c.c_int64(ratio.denominator)
        for keep in (0, 1):
            frame, t, beside = np.zeros(count, np.int64), np.zeros(count), np.zeros(count, np.int32)
            timeline.by_step(*ratio, keep, c.c_int64(count), pointer(frame), pointer(t), pointer(beside))
            new = np.bincount(frame[t > 0])  # of every source frame, whose last one the end may cut off
            assert (beside == np.where(t > 0, np.minimum(new[np.minimum(frame, len(new) - 1)], 2), 0))[:-9].all()
            late = np.arange(count) * float(step) - (frame + t) * float(source)
            assert abs(late).max() < (float(step) / 2 + 1e-9 if keep else 1e-6)


def by_file(timeline, times, fps, rate, grid=None, tick=1e-3, curve='0:1', between=(0, np.inf), slowest=1):
    """Source frame, way to the next one [0, 1) and what is shown there, of every output frame of a file"""
    times = array(times, float)
    count = int((times[-1] - times[0] + 1) / slowest * float(rate)) + 2
    frame, t, what = np.zeros(count, np.int64), np.zeros(count), np.zeros(count, np.int32)
    pair = lambda f: pointer(array([Fraction(f).numerator, Fraction(f).denominator]))  # noqa: E731
    timeline.by_file.restype = c.c_int64
    n = timeline.by_file(
        pointer(times), c.c_int64(len(times)), pair(fps), pair(grid or fps), c.c_double(tick), pair(rate), curve.encode(), *map(c.c_double, between), pointer(frame), pointer(t), pointer(what),
    )  # fmt: skip
    return frame[:n], t[:n], what[:n]


@pytest.mark.parametrize('start', [0, 1.4])
@pytest.mark.parametrize('rate, slowdown', [(60, 1), (Fraction(48000, 1001), 1), (Fraction(24000, 1001), 4), (60, 2.5)])
def test_a_file_of_constant_rate(timeline, start, rate, slowdown):
    """Times that the file has rounded to milliseconds count as the exact ones"""
    fps = 1 / FILM
    speed = 1 / slowdown
    frame, t, _ = by_file(timeline, start + stamps([FILM] * 479, 1000), fps, rate, curve=f'0:{speed}', slowest=speed)
    exact = [n / Fraction(rate) / Fraction(slowdown) * fps for n in range(10000)]
    exact = [e for e in exact if e < 480]
    assert len(frame) == len(exact)
    assert frame + t == pytest.approx([min(float(e), 479) for e in exact], abs=1e-4)


def test_a_file_of_varying_rate(timeline):
    times = [0, 0.1, 0.2, 1.2, 1.25]
    frame, t, _ = by_file(timeline, times, Fraction(4), 20, grid=1000)
    assert len(frame) == 30  # the last frame lasts as long as one does in the mean
    assert np.interp(frame + t, range(5), times)[:25] == pytest.approx(np.arange(25) / 20)
    assert (frame[25:] == 4).all() and (t[25:] == 0).all()


def test_a_file_of_one_frame(timeline):
    frame, t, _ = by_file(timeline, [3.0], Fraction(25), 50)
    assert (list(frame), list(t)) == ([0, 0], [0, 0])


def curve_at(timeline, text, source, seconds=0):
    """Speed at these times of the source, their times in the output, and from there back; None: not a curve"""
    source = array(source, float)
    speed, output, back = (np.zeros(len(source)) for _ in range(3))
    results = map(pointer, (source, speed, output, back))
    good = timeline.speed_curve(text.encode(), c.c_double(seconds), c.c_int64(len(source)), *results)
    return (speed, output, back) if good else None


def test_a_speed_curve_stays_between_its_points(timeline):
    points = np.array([(0.5, 1), (2, 0.25), (2.5, 0.25), (3, 1), (4, 20), (9, 0.05)])
    text = ' '.join(f'{t}:{v}' for t, v in points)
    source = np.linspace(0, 12, 12001)
    speed, _, _ = curve_at(timeline, text, source)
    assert np.interp(points[:, 0], source, speed) == pytest.approx(points[:, 1], rel=1e-9)
    assert (speed[source <= 0.5] == 1).all() and speed[source >= 9] == pytest.approx(0.05)
    for (t0, v0), (t1, v1) in itertools.pairwise(points):
        steps = np.diff(speed[(source >= t0) & (source <= t1)])
        assert (steps * np.sign(v1 - v0) >= -1e-12).all() if v0 != v1 else abs(steps).max() < 1e-12
    assert abs(np.diff(np.log(speed))).max() < 0.01  # no jump


def test_the_time_of_a_speed_curve_is_its_integral(timeline):
    """After two hours as exact as at the beginning"""
    text, places = '0:1 3:0.05 5:20 3600:0.5 7200:3', (0, 3, 5, 3600, 7200)
    source = np.linspace(0, 7200, 7201)
    _, output, back = curve_at(timeline, text, source)
    assert back == pytest.approx(source, abs=1e-9)
    summed = [0]
    for a, b in itertools.pairwise(places):  # Simpson
        slowness = 1 / curve_at(timeline, text, np.linspace(a, b, 200001))[0]
        summed.append(
            summed[-1]
            + (b - a) / 6e5 * (slowness[0] + slowness[-1] + 4 * slowness[1::2].sum() + 2 * slowness[2:-1:2].sum())
        )
    assert output[list(places)] == pytest.approx(summed, abs=1e-8)


@pytest.mark.parametrize(
    'text, ends',
    [
        ('0:1 2:0.25', (1, 0.25)), ('50%:2 5.5:4', (2, 4)), ('hero', (1, 1)), ('ease_in', (0.25, 1)), ('', None), ('fast', None), ('2:1 1:1', None),
        ('0:0', None), ('0:21', None), ('0:1:2', None), ('-1:1', None), ('1', None), ('0:1x', None), ('nan:1', None),
    ],
)  # fmt: skip
def test_a_speed_curve_as_people_write_it(timeline, text, ends):
    """At the beginning and the end of 10 s"""
    curve = curve_at(timeline, text, [0, 10], seconds=10)
    assert curve is None if ends is None else curve[0] == pytest.approx(ends)


@pytest.mark.parametrize('start, between', [(0, (0, np.inf)), (0.31, (0, np.inf)), (0.31, (0.8, 3.1))])
def test_a_file_with_a_speed_curve(timeline, start, between):
    """Frames of changing length, the first one perhaps later than the sound: every output frame is at the time of the curve, and shows a source frame that is
    within a millisecond of it, as the result plays, or an eighth of the way"""
    times = np.cumsum([start, *([0.04, 0.03, 0.05] * 40)])
    text = '0:1 1:0.2 1.5:0.2 2:6 3:1'
    frame, t, what = by_file(timeline, times, Fraction(25), 50, grid=1000, curve=text, between=between, slowest=0.2)
    fine = np.linspace(0, min(times[-1] + 1 / 25, between[1]) - between[0], 100001)
    speed, output, _ = curve_at(timeline, text, fine)
    lead = np.ceil(np.interp(max(start - between[0], 0), fine, output) * 50 - 1e-6) / 50
    assert len(frame) == np.ceil((output[-1] - lead) * 50 - 1e-6)
    wanted = np.interp(lead + np.arange(len(frame)) / 50, output, fine)
    shown = np.interp(frame + t, range(len(times)), times) - between[0]
    assert shown == pytest.approx(np.minimum(wanted, times[-1] - between[0]), abs=1e-5)
    long = np.diff(times, append=np.inf)[frame] / np.interp(wanted, fine, speed)
    off = np.minimum(t, 1 - t) * long / np.minimum(1e-3, long / 8)
    assert (what[off < 0.99] != 1).all() and (what[off > 1.01] == 1).all()


FIRST, NEW, SECOND = range(3)


def test_what_is_shown_between_two_frames(timeline):
    shown = lambda *times: timeline.shown(*(c.c_double(t) for t in times))  # noqa: E731
    for from_, to, time, what in (
        (7, 7.042, 6.9, FIRST), (7, 7.042, 7.0009, FIRST), (7, 7.042, 7.0011, NEW), (7, 7.042, 7.0409, NEW), (7, 7.042, 7.0411, SECOND), (7, 7.042, 8, SECOND),
        (0, 4e-3, 4.9e-4, FIRST), (0, 4e-3, 5.1e-4, NEW), (0, 4e-3, 3.6e-3, SECOND),  # 250 frames per second
        (2, 3, 2.0009, FIRST), (2, 3, 2.0011, NEW), (0, 5, 4.9989, NEW), (0, 5, 4.9991, SECOND),  # numbers for times, or an animation
        (1, 1, 1, FIRST), (1, 1, 1.1, SECOND),
    ):  # fmt: skip
        assert shown(from_, to, time) == what, (from_, to, time)


@pytest.mark.parametrize('film', FILMS, ids=lambda f: f.name)
def test_every_picture_of_the_program_has_its_time(timeline, film):
    frame, t, what = by_file(timeline, np.array(film.times) / 1e3, Fraction(film.fps), film.to)
    follows = np.array([m == 'm' for m in film.between] + [False])
    new = (what == NEW) & follows[frame]
    shown = [(round(n * 1e6 / film.to), k + (w == SECOND), bool(m)) for n, (k, w, m) in enumerate(zip(frame, what, new, strict=True))]  # fmt: skip
    assert shown[: len(film.out)] == film.out
    assert all(s[1:] == film.out[-1][1:] for s in shown[len(film.out) :])


@pytest.mark.parametrize(
    'text, own, rate',
    [
        *(('59.94', 25, Fraction(60000, 1001)), ('24000/1001', 25, 1 / FILM), ('12.5', 25, 12.5)),
        *(('2x', 1 / FILM, 2 / FILM), ('2.5x', 24, 60), ('fast', 25, None), ('0', 25, None), ('50x', 25, None)),
    ],
)
def test_a_rate_as_people_write_it(timeline, text, own, rate):
    own, made = array([Fraction(own).numerator, Fraction(own).denominator]), array([0, 1])
    assert timeline.rate_from(text.encode(), pointer(own), pointer(made)) == (rate is not None)
    assert rate is None or Fraction(*map(int, made)) == Fraction(rate)
