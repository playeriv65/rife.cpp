"""The plugin around a stand-in for the network, which writes down what it was asked for."""

import ctypes
import gc
import json
import os
import re
import shutil
import subprocess
import sys
import time
from bisect import bisect_right
from fractions import Fraction
from itertools import accumulate

import numpy as np
import pytest
from conftest import FILMS, ROOT, built, scene

vs = pytest.importorskip('vapoursynth')  # it does not exist for Windows on ARM
core = vs.core
FILM = Fraction(1001, 24000)
ENDLESS = (2**31 - 1) // 16  # length of the clip that mpv hands to a script


@pytest.fixture(scope='module')
def rife(small_model):
    core.std.LoadPlugin(str(built('rifecpp_stub')))
    return lambda clip, **options: core.rifecpp.RIFE(clip, model=str(small_model), **options)


@pytest.fixture(autouse=True)
def own_network(rife):
    """The plugin keeps the last network for a while: not one of the test before"""
    gc.collect()
    rife(video([0], size=(16, 16)))
    gc.collect()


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
    'options, rate',
    [
        ({'factor_num': 5, 'factor_den': 2}, 5 / FILM / 2),
        ({'fps_num': 60}, 60),
        ({'factor_num': 5, 'factor_den': 3}, 5 / FILM / 3),
    ],
)
def test_constant_rate(rife, log, options, rate):
    out = rife(video(range(9)), **options)
    assert out.fps == rate
    frames = list(out.frames())
    assert all(duration(f) * rate == 1 for f in frames)
    assert 0 <= Fraction(len(frames)) / rate - 9 * FILM < Fraction(1) / rate
    places = [divmod(Fraction(n) / rate / FILM, 1) for n in range(len(frames))]
    expected = [(int(k), float(t)) for k, t in places if t and k < 8]
    if 'fps_num' in options:  # as close to a source frame as a millisecond it is that one
        expected = [(k, t) for k, t in expected if 1e-3 < t * FILM < FILM - 1e-3]
    assert computed(log) == [(k, pytest.approx(t, abs=1e-4)) for k, t in expected]
    beside = {
        (int(a) % 2**32, int(of)) for a, of in re.findall(r'^frame (\d+) .* of (\d+)$', log(), re.M)
    }  # what the engine is told: one, or more
    assert beside == {(k, min(2, sum(k == j for j, _ in expected))) for k, _ in expected}


DURATIONS = [Fraction(1, n) for n in (24, 30, 30, 12, 24, 60, 24, 24)] * 4


DIRECTSHOW = [
    Fraction(n, 10**7) for n in (417083, 417084, 417083, 4 * 417083)
] * 8  # film in its unit of 100 ns, with gaps


@pytest.mark.parametrize('durations', [DURATIONS, DIRECTSHOW], ids=['mixed', 'DirectShow'])
@pytest.mark.parametrize('factor', [Fraction(5, 2), Fraction(1001, 400), Fraction(1001, 200)], ids=str)
def test_variable_rate_keeps_the_time_of_every_frame(rife, durations, factor):
    """The last two factors are what a player computes to come from film to 60 and 120 frames per second."""
    start = [Fraction(0), *accumulate(durations)]

    def with_time(n, f):
        f = f.copy()
        f.props['_AbsoluteTime'] = 7 + float(start[n])
        return f

    clip = video(range(32), durations)
    out = rife(clip.std.ModifyFrame(clip, with_time), factor_num=factor.numerator, factor_den=factor.denominator)
    frames = list(out.frames())
    shown = [Fraction(0), *accumulate(duration(f) for f in frames)]
    for n in range(out.num_frames):
        k, t = divmod(n / factor, 1)
        assert shown[n] == start[int(k)] + t * durations[int(k)]
        assert frames[n].props['_AbsoluteTime'] == pytest.approx(7 + float(shown[n]), abs=1e-9)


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


MILLISECONDS = [Fraction(round(1000 * (n + 1) * FILM) - round(1000 * n * FILM), 1000) for n in range(24)]


@pytest.mark.parametrize('durations', [None, MILLISECONDS])
def test_film_to_60_shows_every_second_frame_as_it_is(rife, log, durations):
    """The four times between them stay the same, although Matroska rounds the durations to milliseconds."""
    clip = video(range(24), durations, length=ENDLESS if durations else None)
    out = rife(clip, fps_num=60000, fps_den=1001)
    assert all(out.get_frame(n) for n in range(40))
    times = [
        (2 * n + k, pytest.approx(t, abs=0.02)) for n in range(8) for k, t in ((0, 0.4), (0, 0.8), (1, 0.2), (1, 0.6))
    ]
    assert computed(log) == times


@pytest.mark.parametrize('durations', [None, MILLISECONDS])
def test_every_source_frame_can_be_kept(rife, log, durations):
    """24 to 60: a frame for 3 and one for 2 output frames in turn, each beginning with the frame itself"""
    clip = video(range(24), durations, length=ENDLESS if durations else None)
    out = rife(clip, fps_num=60000, fps_den=1001, keep_source=1)
    frames = [out.get_frame(n) for n in range(40)]
    assert all(duration(f) == Fraction(1001, 60000) for f in frames)
    assert computed(log) == [
        (2 * n + k, pytest.approx(t, abs=1e-3)) for n in range(8) for k, t in ((0, 1 / 3), (0, 2 / 3), (1, 0.5))
    ]
    for n, f in enumerate(frames):
        if n % 5 in (0, 3):
            source = clip.get_frame(n // 5 * 2 + (n % 5 == 3))
            np.testing.assert_array_equal(np.asarray(f[0]), np.asarray(source[0]))


@pytest.mark.parametrize('film', [f for f in FILMS if f.to > f.fps], ids=lambda f: f.name)
@pytest.mark.parametrize('varies', [False, True])
def test_every_picture_has_its_time(rife, log, film, varies):
    """The rate of the clip, or the durations of its frames as a file has rounded them"""
    pictures = [scene(*s) for s in film.scenes()]
    pictures.append(pictures[-1])  # a clip lasts until the end of its last frame
    lengths = [Fraction(round(1e3 * (b - a)), 10**6) for a, b in zip(film.times, film.times[1:], strict=False)]
    durations = [*lengths, Fraction(1, 24), Fraction(1, 24)] if varies else None
    clip = video([0] * len(pictures), durations, length=ENDLESS if varies else None, size=(90, 160))
    if not varies:
        clip = clip.std.AssumeFPS(fpsnum=film.fps, fpsden=1)

    def fill(n, f):
        f = f.copy()
        np.asarray(f[0])[:] = pictures[n]
        return f

    out = rife(clip.std.ModifyFrame(clip, fill), fps_num=film.to)
    frames = [np.array(out.get_frame(n)[0]) for n in range(len(film.out))]
    told = re.findall(r'^frame (\d+) .* of (\d+)$', log(), re.M)
    assert sorted((int(a) % 2**32, int(of)) for a, of in told) == film.beside()
    for frame, (_, k, new) in zip(frames, film.out, strict=True):
        assert new or np.array_equal(frame, pictures[k])


FILM_60, FILM_48 = Fraction(60000, 1001), Fraction(48000, 1001)


@pytest.mark.parametrize(
    'source, display, options, rate',
    [
        (1 / FILM, 60, {}, FILM_60),
        (1 / FILM, 95.9, {}, FILM_48),
        (1 / FILM, 165, {}, 55),
        (1 / FILM, 60, {'Display': 100}, 50),
        (1 / FILM, 0, {}, FILM_60),  # nobody knows the screen
        (1 / FILM, float('nan'), {}, FILM_60),  # nor does mpv
        (1 / FILM, 30, {}, 30),  # slower than any rate that is wanted
        (Fraction(24), 75, {}, 75),
        (Fraction(25), 60, {}, 60),
        (Fraction(60), 120, {}, 60),  # nothing to add
        (1 / FILM, 60, {'Fps_Out': '2x'}, FILM_48),
        (1 / FILM, 119.98, {'Fps_Out': 'display'}, 2 * FILM_60),
        (Fraction(24), 119.98, {'Fps_Out': 120}, 120),
    ],
)
def test_script_for_mpv_lazy_chooses_the_rate(rife, small_model, source, display, options, rate):
    script = (ROOT / 'players/mpv-lazy/MEMC_RIFE_VK.vpy').read_text(encoding='utf-8')
    for name, value in {'Model': str(small_model), **options}.items():
        script, n = re.subn(rf'^{name} = .*$', lambda _: f'{name} = {value!r}', script, flags=re.M)  # noqa: B023
        assert n == 1
    clip = video(range(3)).std.AssumeFPS(fpsnum=source.numerator, fpsden=source.denominator)
    variables = {'video_in': clip, 'container_fps': float(source), 'display_fps': display}
    exec(compile(script, 'MEMC_RIFE_VK.vpy', 'exec'), variables)
    assert variables['clip'].fps == rate


def test_mpv_lazy_20260510_takes_the_plugin():
    """That pack gets no new release and has VapourSynth R73, which refuses a plugin that asks for more than API 4.1"""
    asked = []
    text, number, pointer = ctypes.c_char_p, ctypes.c_int, ctypes.c_void_p
    config = ctypes.CFUNCTYPE(number, text, text, text, number, number, number, pointer)(
        lambda *a: asked.append(a[4]) or 1
    )
    register = ctypes.CFUNCTYPE(number, text, text, text, pointer, pointer, pointer)(lambda *a: 1)
    api = (pointer * 3)(None, ctypes.cast(config, pointer), ctypes.cast(register, pointer))  # VSPLUGINAPI
    ctypes.CDLL(str(built('rifecpp_stub'))).VapourSynthPluginInit2(None, api)
    assert asked[0] <= 4 << 16 | 1


def test_the_script_asks_only_for_what_the_plugin_has(rife, small_model, tmp_path):
    """With every option of the script that becomes an argument: the plugin refuses a name that it does not know"""
    script = (ROOT / 'players/mpv-lazy/MEMC_RIFE_VK.vpy').read_text(encoding='utf-8')
    options = {'Model': str(small_model), 'Fps_Out': 60, 'Keep_Source': 1, 'Sc_Mode': 0, 'Gpu': 0}
    options |= {name: str(tmp_path / name) for name in ('Log', 'Status', 'Limit')}
    clip = video(range(3)).std.AssumeFPS(fpsnum=24, fpsden=1)
    variables = {'video_in': clip, 'container_fps': 24.0, 'display_fps': 60, 'user_data': json.dumps(options)}
    exec(compile(script, 'MEMC_RIFE_VK.vpy', 'exec'), variables)
    assert variables.pop('clip').fps == 60


def test_the_script_takes_a_preset_by_the_lines_of_the_video(rife, small_model, tmp_path):
    found = {'240': 'full-1', '480': 'max-full-2'}
    script, status = (ROOT / 'players/mpv-lazy/MEMC_RIFE_VK.vpy').read_text(encoding='utf-8'), tmp_path / 'status'
    clip = video(range(9)).std.AssumeFPS(fpsnum=24, fpsden=1)
    options = json.dumps({'Model': str(small_model), 'Status': str(status), 'Level': found, 'Load': 0})
    variables = {'video_in': clip, 'container_fps': 24.0, 'display_fps': 60, 'user_data': options}
    exec(compile(script, 'MEMC_RIFE_VK.vpy', 'exec'), variables)
    variables.pop('clip').get_frame(1)
    assert json.loads(status.read_text())['level'] == '240-1'


@pytest.mark.parametrize(
    'gpus, chosen, device, processor',
    [('', {}, 'stub', False), ('none', {}, 'stub processor', True), ('', {'Gpu': -1}, 'stub processor', True)],
)
def test_the_script_leaves_the_device_to_the_plugin(small_model, tmp_path, gpus, chosen, device, processor):
    """In a process of its own: the list of GPUs is read once. Who computes is in the status, and in the log if nobody has chosen the processor"""
    status = tmp_path / 'status'
    options = {'Model': str(small_model), 'Status': str(status), 'Load': 0, 'Sc_Mode': 0, **chosen}
    code = f"""
import vapoursynth as vs
vs.core.add_log_handler(lambda kind, text: 'RIFE' in text and print(text))
vs.core.std.LoadPlugin({str(built('rifecpp_stub'))!r})
like = dict(width=64, height=64, format=vs.YUV420P8, length=1, fpsnum=24, fpsden=1)
clip = vs.core.std.Splice([vs.core.std.BlankClip(**like, color=[grey, 128, 128]) for grey in range(40, 130, 10)])
names = dict(video_in=clip, container_fps=24.0, display_fps=60, user_data={json.dumps(options)!r})
exec(open({str(ROOT / 'players/mpv-lazy/MEMC_RIFE_VK.vpy')!r}, encoding='utf-8').read(), names)
names['clip'].get_frame(1)
print(open({str(status)!r}, encoding='utf-8').read())
"""
    env = {**os.environ, 'RIFE_STUB_GPUS': gpus, 'XDG_CACHE_HOME': str(tmp_path), 'LOCALAPPDATA': str(tmp_path)}
    said = subprocess.run([sys.executable, '-c', code], capture_output=True, text=True, env=env, check=True).stdout
    now = json.loads(re.search(r'^\{.*', said, re.M)[0])
    assert (now['device'], now['processor']) == (device, processor)
    assert said.count('the processor computes: stub processor') == (processor and not chosen)


def test_the_script_says_that_nothing_is_to_do(rife, small_model, tmp_path):
    """And what the filter before leaves behind does not take that back"""
    script, status = (ROOT / 'players/mpv-lazy/MEMC_RIFE_VK.vpy').read_text(encoding='utf-8'), tmp_path / 'status'

    def run(fps):
        clip = video(range(9)).std.AssumeFPS(fpsnum=fps, fpsden=1)
        options = json.dumps({'Model': str(small_model), 'Status': str(status)})
        variables = {'video_in': clip, 'container_fps': float(fps), 'display_fps': 60, 'user_data': options}
        exec(compile(script, 'MEMC_RIFE_VK.vpy', 'exec'), variables)
        return variables.pop('clip')

    film = run(24)
    assert not status.exists()
    film.get_frame(1)
    assert json.loads(status.read_text())['new_frames']
    plain = run(60)
    assert json.loads(status.read_text()) == {'new_frames': False}
    del film
    gc.collect()
    assert json.loads(status.read_text()) == {'new_frames': False} and plain.fps == 60
    run(24)
    assert not status.exists()


def test_the_last_frame_of_a_player_has_no_duration(rife):
    unknown = Fraction(-999999, 1000000)
    clip = video(range(5), [FILM] * 4 + [unknown])
    *frames, last = [rife(clip, factor_num=2).get_frame(n) for n in range(9)]
    assert all(duration(f) == FILM / 2 for f in frames)
    assert duration(last) == unknown
    np.testing.assert_array_equal(np.asarray(last[0]), picture(4, 240, 320).astype(np.uint8))

    clip = video(range(6), [FILM] * 4 + [unknown] * 2, length=ENDLESS)
    assert duration(rife(clip, fps_num=60).get_frame(11)) == Fraction(1, 60)  # inside the frame of unknown length


def test_a_film_of_one_frame(rife):
    """Such as the cover of an album: a player does not know how long it lasts"""
    clip = video(range(1), [Fraction(-999999, 1000000)], length=ENDLESS)
    frame = rife(clip, fps_num=60).get_frame(0)
    np.testing.assert_array_equal(np.asarray(frame[0]), picture(0, 240, 320).astype(np.uint8))
    assert duration(frame) == Fraction(1, 60)


def test_a_line_about_the_times_at_the_end(rife, tmp_path, monkeypatch):
    monkeypatch.setenv('RIFE_STUB_MS', '4')
    clip = rife(video(range(9)), log=str(tmp_path / 'times.log'), realtime=0.7)
    assert len(list(clip.frames())) == 18
    del clip
    gc.collect()
    line = (tmp_path / 'times.log').read_text()
    assert line == (
        '320x240: 8 new frames, GPU ms per frame: mean 4.00, P90 4.00, P95 4.00, P99 4.00, maximum 4.00; 0.00% late, 0 left out; '
        'frames per level: 0 8\n'
    )


def test_the_level_that_is_wanted(rife, tmp_path, monkeypatch):
    monkeypatch.setenv('RIFE_STUB_MS', '4')  # 2 at the faster level
    status = tmp_path / 'status.json'
    for options, used, ms in (
        ({'level': 'smooth'}, '240-1', 2),
        ({'level': 'full-1'}, '240-1', 2),
        ({}, '240-2', 4),
    ):
        for realtime in (0, 0.7):
            clip = rife(video(range(9)), realtime=realtime, status=str(status), **options)
            assert len(list(clip.frames())) == 18
            now = json.loads(status.read_text())  # written with the first new frame, and then once per second
            times = {'mean_ms': ms, 'p95_ms': ms, 'late': 0, 'left_out': 0, 'frames': 1}
            assert now == {'new_frames': True, 'level': used, 'device': 'stub', 'processor': False, **times}
            del clip
            gc.collect()
            assert not list(tmp_path.iterdir())


@pytest.mark.parametrize('realtime', [0, 0.7])
def test_a_limit_from_outside(rife, log, tmp_path, realtime):
    """A player wants a faster level for now, or asks for room for its own pictures, and takes that back"""
    limit = tmp_path / 'limit'
    clip = rife(video(range(60)), limit=str(limit), realtime=realtime)
    best = '0' if realtime else '1'  # up again only after a while
    frames = []
    for text, levels, gap in (
        ('max-full-1\n', ['0'], None),
        ('max-full-1 0.4\n', ['0'], '0.40'),
        ('', ['0'], None),  # half written
        ('none', [], '0.00'),
        (None, [best], None),
        ('smooth', ['0'], None),
        ('nonsense', ['0'], None),  # with a warning
        ('quality 0.4\r\n', [best], '0.40'),
        ('full-2', ['1'], '0.00'),
    ):
        limit.unlink(missing_ok=True) if text is None else limit.write_bytes(text.encode())
        time.sleep(0.12)
        before = log()
        n = 2 * len(frames)
        frames.append([clip.get_frame(n + k) for k in range(2)])
        new = log()[len(before) :].splitlines()
        assert [line.split()[6] for line in new if line.startswith('frame')] == levels, text
        assert [line.split()[1] for line in new if line.startswith('gap')] == ([gap] if gap else []), text
        if not levels:
            np.testing.assert_array_equal(*(np.asarray(f[0]) for f in frames[-1]))
    clip = frames = None
    gc.collect()
    gaps = [line for line in log().splitlines() if line.startswith('gap')]
    assert gaps[-1] == 'gap 0.00'  # the next filter may take over the network


def test_too_slow_a_gpu_makes_as_many_frames_as_it_can(rife, log, tmp_path, monkeypatch):
    """Even the fastest level takes 100 ms. Every shown frame earns 70% of its 21 ms, so of 48 new frames 14 are made; the others show the nearer one of the film"""
    monkeypatch.setenv('RIFE_STUB_MS', '200')
    status = tmp_path / 'status'
    clip = rife(video(range(49), size=(240, 520)), realtime=0.7, status=str(status))
    for n in range(1, 97, 2):
        clip.get_frame(n - 1)
        np.testing.assert_array_equal(
            np.asarray(clip.get_frame(n)[0])[0, 0], picture(n // 2, 240, 520).astype(np.uint8)[0, 0]
        )
    made = sum(line.startswith('frame') for line in log().splitlines())
    most = 96 * 0.7 * 1e3 * float(FILM) / 2 / 100
    assert 0.7 * most < made < most + 1.5  # the stand-in takes longer on a busy computer
    now = json.loads(status.read_text())
    assert now['left_out'] > 10 and now['level'] == '240-1' and now['frames'] <= made


def test_a_level_that_was_named_stays(rife, log, tmp_path, monkeypatch):
    """It takes 40 ms and there are 21: frames are left out, and no other level comes in its place"""
    monkeypatch.setenv('RIFE_STUB_MS', '40')
    status = tmp_path / 'status'
    clip = rife(video(range(34), size=(246, 320)), realtime=0.7, level='full-2', status=str(status))
    for n in range(66):
        clip.get_frame(n)
    levels = [line.split()[6] for line in log().splitlines() if line.startswith('frame')]
    most = 66 * 0.7 * 1e3 * float(FILM) / 2 / 40
    assert set(levels) == {'1'} and 0.7 * most < len(levels) < most + 2
    assert json.loads(status.read_text())['left_out'] > 3


def test_source_frames_leave_their_time_to_the_new_ones(rife, log, monkeypatch):
    """24 to 60 with every frame of the film: two of five are shown as they are, and 18 ms fit into the time of the others, 19, though not into that of one, 12"""
    monkeypatch.setenv('RIFE_STUB_MS', '18')
    list(rife(video(range(40)), fps_num=60000, fps_den=1001, keep_source=1, realtime=0.7).frames())
    assert {line.split()[6] for line in log().splitlines() if line.startswith('frame')} == {'1'}


@pytest.mark.parametrize('gap, faster', [('', 0), (' 1', 1)])
def test_a_gap_leaves_less_time_for_a_frame(rife, log, tmp_path, monkeypatch, gap, faster):
    """24 of 29 ms fit, but not when the GPU rests for as long again"""
    monkeypatch.setenv('RIFE_STUB_MS', '24')
    limit = tmp_path / 'limit'
    limit.write_text(f'quality{gap}\n')
    size = (242, 320 + 2 * faster)  # a network of its own: one that is taken over keeps its level
    list(rife(video(range(60), size=size), limit=str(limit), realtime=0.7).frames())
    levels = [line.split()[6] for line in log().splitlines() if line.startswith('frame')]
    assert levels[-1] == str(1 - faster)


@pytest.mark.parametrize('scaled', [False, True])
def test_the_film_goes_on_when_the_gpu_fails(rife, log, tmp_path, monkeypatch, scaled):
    """While a film plays: without new frames, and the status says why. Who converts a video wants the error"""
    monkeypatch.setenv('RIFE_STUB_FAIL', '6')  # calls of the engine work before it
    status, size = tmp_path / 'status', {'max_width': 160} if scaled else {}
    clip = rife(video(range(20)), realtime=0.7, status=str(status), **size)
    for n, f in enumerate(clip.frames()):
        want = picture(n // 2, 240, 320).astype(np.uint8)
        assert (f.width, f.height) == ((160, 120) if scaled else (320, 240)) and duration(f) == FILM / 2
        if n > 12:
            got = np.asarray(f[0]).astype(float)
            assert abs(got - want.reshape(120, 2, 160, 2).mean((1, 3)) if scaled else got - want).mean() < 3
    assert json.loads(status.read_text()) == {'new_frames': False, 'error': 'the "GPU" is gone'}
    del clip, f
    gc.collect()
    assert not status.exists() and log().splitlines()[-1] == 'close'  # nobody takes over a broken network
    with pytest.raises(vs.Error, match='is gone'):
        list(rife(video(range(20)), **size).frames())


@pytest.mark.parametrize('scaled', [False, True])
def test_the_film_goes_on_while_the_network_is_compiled(rife, log, tmp_path, monkeypatch, scaled):
    """While a film plays: its own frames, without a word of the status, and then new ones. Who converts a video waits"""
    monkeypatch.setenv('RIFE_STUB_PREPARE', '1')
    status, size = tmp_path / 'status', {'max_width': 160} if scaled else {}
    clip = rife(video(range(20), size=(244, 320)), realtime=0.7, status=str(status), **size)
    for n in range(8):
        got, want = np.asarray(clip.get_frame(n)[0]).astype(float), picture(n // 2, 244, 320).astype(np.uint8)
        assert abs(got - want.reshape(122, 2, 160, 2).mean((1, 3)) if scaled else got - want).mean() < 3
    assert not computed(log) and not status.exists() and 'pass' not in log()
    time.sleep(1)
    list(clip.frames())
    assert len(computed(log)) > 10 and json.loads(status.read_text())['level'] == ('122-2' if scaled else '244-2')
    list(rife(video(range(3), size=(248, 320)), **size).frames())
    assert len(computed(log)) > 12


def test_cuts_and_repeated_frames_are_not_computed(rife, log):
    """Only steps between different pictures of one scene go to the network."""
    out = rife(video([0, 0, 1, 1, 2, 2, 100, 101]))
    frames = [np.asarray(f[0]).copy() for f in out.frames()]
    assert computed(log) == [(1, 0.5), (3, 0.5), (6, 0.5)]
    np.testing.assert_array_equal(frames[11], frames[10])  # between the scenes the first one stays


def test_colors_reach_the_network(rife, log):
    # _ColorRange counts the other way round
    for props in {'_Range': 0, '_ChromaLocation': 2}, {'_ColorRange': 0}, {}:
        rife(video(range(2), format=vs.YUV420P10, **props)).get_frame(1)
    rife(video(range(2), format=vs.RGB24)).get_frame(1)
    assert re.findall(r'full (\d) chroma (\d)', log()) == [('0', '2'), ('1', '0'), ('0', '0'), ('1', '0')]


@pytest.mark.parametrize('format', [vs.YUV420P8, vs.YUV422P10, vs.YUV444P16, vs.RGB24])
def test_formats(rife, format):
    clip = video(range(2), format=format)
    out = rife(clip).get_frame(1)
    for p in range(3):
        np.testing.assert_array_equal(np.asarray(out[p]), np.asarray(clip.get_frame(1)[p]))


@pytest.mark.parametrize(('box', 'size'), [((200, 100), (134, 100)), ((0, 90), (120, 90)), ((640, 480), (320, 240))])
def test_the_output_fits_the_screen(rife, log, box, size):
    """New frames and those of the clip alike; the stand-in scales by leaving out pixels"""
    source = video(range(4))
    clip = rife(source, max_width=box[0], max_height=box[1])
    assert (clip.width, clip.height) == size
    frames = list(clip.frames())
    x, y = (np.arange(n) * whole // n for n, whole in zip(size, (320, 240), strict=True))
    for n, f in enumerate(frames):
        assert (f.width, f.height) == size and duration(f) == FILM / 2
        np.testing.assert_array_equal(
            np.asarray(f[0]), picture((n + 1) // 2 if n < 7 else 3, 240, 320).astype(np.uint8)[y][:, x]
        )
    scaled = size != (320, 240)
    assert (f'open {size[0]}x{size[1]} ' in log()) and ('pass' in log()) == scaled


def test_parts_of_the_engine_can_be_turned_off(rife, log):
    rife(video(range(3)), off='local_correction', output_filter='catmull_rom').get_frame(1)
    assert ', off 2, filter catmull_rom' in log()
    with pytest.raises(vs.Error, match='no part sound'):
        rife(video(range(3)), off='sound')
    with pytest.raises(vs.Error, match='does not hold the network in 8 bit'):
        rife(video(range(3)), arithmetic='int8')
    with pytest.raises(vs.Error, match='npu_wait'):
        rife(video(range(3)), npu_wait='unknown')


@pytest.mark.skipif(sys.platform == 'win32', reason='a process of Windows ends its threads first')
def test_a_player_that_ends_closes_the_network_first(small_model, tmp_path):
    """The one that is kept too: else NVIDIA's driver unloads its libraries at the exit while its threads still work for the device, and the player crashes"""
    script = f"""if True:
        import gc
        import vapoursynth as vs
        vs.core.std.LoadPlugin({str(built('rifecpp_stub'))!r})
        vs.core.rifecpp.RIFE(vs.core.std.BlankClip(format=vs.YUV420P8, length=9), model={str(small_model)!r}).get_frame(1)
        gc.collect()"""
    log = tmp_path / 'log'
    subprocess.run([sys.executable, '-c', script], check=True, env={**os.environ, 'RIFE_STUB_LOG': str(log)})
    lines = [line.split()[0] for line in log.read_text(encoding='utf-8').splitlines()]
    assert lines[0] == 'open' and lines.count('close') == 1


def test_switching_to_cuda_does_not_reuse_the_vulkan_network(tmp_path, small_model):
    """A player can change the backend at a seek. Even a kept network must not hide a missing CUDA library."""
    plugin = shutil.copy(built('rifecpp_stub'), tmp_path)
    cuda = 'rife-cuda.dll' if sys.platform == 'win32' else 'librife-cuda.so'
    script = f"""
import shutil
import vapoursynth as vs
core = vs.core
core.std.LoadPlugin({str(plugin)!r})
clip = core.std.BlankClip(format=vs.YUV420P8, length=9)
def run(**options):
    core.rifecpp.RIFE(clip, model={str(small_model)!r}, **options).get_frame(1)
run(gpu_id=0)
for call in (lambda: run(backend='cuda'), lambda: core.rifecpp.Devices(backend='cuda')):
    try:
        call()
    except vs.Error as e:
        assert {cuda!r} in str(e), e
    else:
        raise AssertionError('opened without CUDA')
shutil.copy({str(built('rife_stub_cuda'))!r}, {str(tmp_path / cuda)!r})
assert core.rifecpp.Devices(backend='cuda') == core.rifecpp.Devices()
run(backend='cuda')
try:
    run(backend='cuda', gpu_id=-1)
except vs.Error as e:
    assert 'GPU -1' in str(e), e
else:
    raise AssertionError('CUDA accepted the CPU')
"""
    subprocess.run([sys.executable, '-c', script], check=True)


def test_a_new_filter_takes_over_the_network_of_the_last_one(rife, log):
    """What a seek in mpv does."""
    clip = video(range(4), size=(130, 170))
    for _ in range(3):
        rife(clip).get_frame(1)
    assert log().count('open 170x130') == 1
    rife(video(range(4), size=(120, 160))).get_frame(1)
    assert [line.split()[0] for line in log().splitlines()[-3:-1]] == ['close', 'open']  # never two at once


@pytest.mark.parametrize(
    'make, message',
    [
        (lambda r: r(core.std.BlankClip(format=vs.GRAY8)), '4:2:0, 4:2:2, 4:4:4 or RGB'),
        (lambda r: r(video(range(2)), fps_num=20), 'higher frame rate than the clip'),
        (lambda r: r(video(range(2), DURATIONS), fps_num=60), 'variable frame rate'),
        (lambda r: r(video(range(2)), backend='unknown'), 'backend'),
        (lambda r: core.rifecpp.Devices(backend='unknown'), 'backend'),
        (lambda r: r(video(range(2)), gpu_id=7), 'GPU 7 does not exist'),
        (lambda r: r(video(range(2)), network_height=-1), 'not a number of lines'),
    ],
)
def test_says_what_is_wrong(rife, make, message):
    with pytest.raises(vs.Error, match=message):
        make(rife)
