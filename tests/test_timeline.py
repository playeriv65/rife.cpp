"""Picture and sound stay in step through a film of two hours: every output frame shows the time at which it is seen. mpv gives the length of a frame in
microseconds, rounded; the sound follows the exact time stamps of the file."""

import ctypes as c
from fractions import Fraction

import numpy as np
import pytest
from conftest import built

HOURS = 2
FILM, TV = Fraction(1001, 24000), Fraction(1001, 30000)
STEPS = {'60': Fraction(1, 60), '59.94': Fraction(1001, 60000), '59.94 as a number': Fraction(50, 2997)}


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
@pytest.mark.parametrize('step', STEPS)
@pytest.mark.parametrize('keep', [0, 1], ids=['', 'keep'])
def test_two_hours_without_drift(timeline, source, clock, step, keep):
    pts = stamps(SOURCES[source], clock)
    num = array(np.round(np.diff(pts) * 1e6))  # as mpv hands them over
    den, step = np.full_like(num, 10**6), STEPS[step]
    count = int(pts[-1] / step) + 100
    frame, t = np.zeros(count, np.int64), np.zeros(count)
    n = timeline.by_time(
        pointer(num),
        pointer(den),
        c.c_int64(len(num)),
        c.c_int64(step.numerator),
        c.c_int64(step.denominator),
        keep,
        pointer(frame),
        pointer(t),
    )
    assert n * step > HOURS * 3600 - 1
    k, t = frame[:n], t[:n]
    shown = pts[k] + t * (pts[np.minimum(k + 1, len(pts) - 1)] - pts[k])
    late = (np.arange(n) * float(step) - shown) * 1e3  # ms
    ends = [abs(late[at : at + 3600]).max() for at in (0, n // 2, n - 3600)]
    print(
        f'{source}, {clock}: largest difference {ends[0]:.2f} ms at the start, {ends[1]:.2f} after an hour, {ends[2]:.2f} at the end'
    )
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
    raw, den = num / 1e6, np.full_like(num, 10**6)
    timeline.unround(pointer(num), pointer(den), c.c_int64(len(num)))
    drift = lambda lengths: abs(np.cumsum(lengths) - pts[1:]).max() * 1e3
    print(f'{source}, {clock}: {drift(num / den):.2f} ms, without the correction {drift(raw):.2f}')
    assert drift(num / den) < 4


def test_a_clip_with_a_rate(timeline):
    """VapourSynth clips that know their rate, as whole files have it: exact to the end"""
    for source, step in (
        (FILM, Fraction(1, 60)),
        (FILM, FILM / 2),
        (Fraction(1, 24), Fraction(1001, 60000)),
        (TV, Fraction(1, 60)),
    ):
        ratio, count = step / source, int(HOURS * 3600 / step)
        for keep in (0, 1):
            frame, t = np.zeros(count, np.int64), np.zeros(count)
            timeline.by_step(
                c.c_int64(ratio.numerator),
                c.c_int64(ratio.denominator),
                keep,
                c.c_int64(count),
                pointer(frame),
                pointer(t),
            )
            late = np.arange(count) * float(step) - (frame + t) * float(source)
            assert abs(late).max() < (float(step) / 2 + 1e-9 if keep else 1e-6)


def by_file(timeline, times, fps, rate, grid=None, tick=1e-3, slowdown=1):
    """Source frame and way to the next one [0, 1) of every output frame of a file"""
    times = array(times, float)
    count = int((times[-1] - times[0] + 1) * slowdown * float(rate)) + 2
    frame, t = np.zeros(count, np.int64), np.zeros(count)
    pair = lambda f: pointer(array([Fraction(f).numerator, Fraction(f).denominator]))  # noqa: E731
    timeline.by_file.restype = c.c_int64
    n = timeline.by_file(
        pointer(times), c.c_int64(len(times)), pair(fps), pair(grid or fps), c.c_double(tick), pair(rate), c.c_double(slowdown), pointer(frame), pointer(t),
    )  # fmt: skip
    return frame[:n], t[:n]


@pytest.mark.parametrize('start', [0, 1.4])
@pytest.mark.parametrize('rate, slowdown', [(60, 1), (Fraction(48000, 1001), 1), (Fraction(24000, 1001), 4), (60, 2.5)])
def test_a_file_of_constant_rate(timeline, start, rate, slowdown):
    """Times that the file has rounded to milliseconds count as the exact ones"""
    fps = 1 / FILM
    frame, t = by_file(timeline, start + stamps([FILM] * 479, 1000), fps, rate, slowdown=slowdown)
    exact = [n / Fraction(rate) / Fraction(slowdown) * fps for n in range(10000)]
    exact = [e for e in exact if e < 480]
    assert len(frame) == len(exact)
    assert frame + t == pytest.approx([min(float(e), 479) for e in exact], abs=1e-4)


def test_a_file_of_varying_rate(timeline):
    times = [0, 0.1, 0.2, 1.2, 1.25]
    frame, t = by_file(timeline, times, Fraction(4), 20, grid=1000)
    assert len(frame) == 30  # the last frame lasts as long as one does in the mean
    assert np.interp(frame + t, range(5), times)[:25] == pytest.approx(np.arange(25) / 20)
    assert (frame[25:] == 4).all() and (t[25:] == 0).all()


def test_a_file_of_one_frame(timeline):
    frame, t = by_file(timeline, [3.0], Fraction(25), 50)
    assert (list(frame), list(t)) == ([0, 0], [0, 0])


def test_what_is_shown_between_two_frames(timeline):
    first, new, second = range(3)
    seen = {
        (t, follows): timeline.shown_at(c.c_double(t), follows) for t in (0, 5e-4, 0.5, 0.9995) for follows in (0, 1)
    }
    assert seen == {
        (0, 0): first, (0, 1): first, (5e-4, 0): first, (5e-4, 1): first, (0.5, 0): first, (0.5, 1): new, (0.9995, 0): first, (0.9995, 1): second,
    }  # fmt: skip


@pytest.mark.parametrize(
    'text, own, rate',
    [
        ('60', 25, 60),
        ('59.94', 25, Fraction(60000, 1001)),
        ('24000/1001', 25, 1 / FILM),
        ('2x', 1 / FILM, 2 / FILM),
        ('2.5x', 24, 60),
        ('12.5', 25, 12.5),
        ('fast', 25, None),
        ('0', 25, None),
        ('50x', 25, None),
    ],
)
def test_a_rate_as_people_write_it(timeline, text, own, rate):
    own, made = array([Fraction(own).numerator, Fraction(own).denominator]), array([0, 1])
    assert timeline.rate_from(text.encode(), pointer(own), pointer(made)) == (rate is not None)
    assert rate is None or Fraction(*map(int, made)) == Fraction(rate)
