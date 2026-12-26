"""The filter `rife` in mpv, without a GPU: the library is the stand-in of the tests, which makes frames out of nothing.

uv run pytest players/mpv --mpv=<mpv with the patches> --library=build/librife_stub_shared.so --model=<file>"""

import itertools
import json
import re
import socket
import subprocess
import time
import zlib

import numpy as np
import pytest


class Mpv:
    def __init__(self, program, folder, film, before='', after='', **options):
        path, self.log = folder / 'socket', folder / 'log'
        filter = ':'.join(f'{k}={v}' for k, v in options.items())
        self.process = subprocess.Popen(
            [program, '--no-config', '--vo=null', '--ao=null', '--keep-open=yes', '--msg-level=all=error', f'--input-ipc-server={path}',
             f'--vf={before}@rife:rife:{filter}{after}', f'--log-file={self.log}', film]
        )  # fmt: skip
        self.socket = socket.socket(socket.AF_UNIX)
        assert self.until(lambda: self.connect(path))
        self.lines = self.socket.makefile()

    def connect(self, path):
        try:
            self.socket.connect(str(path))
            return True
        except OSError:
            return False

    def command(self, *command):
        self.socket.sendall(json.dumps({'command': command}).encode() + b'\n')
        while 'error' not in (answer := json.loads(self.lines.readline())):
            pass
        return answer.get('data')

    def __getitem__(self, name):
        return self.command('get_property', name)

    @property
    def said(self):
        return self['vf-metadata/rife'] or {'state': None}

    def until(self, value, seconds=20):
        end = time.monotonic() + seconds
        while not (v := value()) and time.monotonic() < end:
            time.sleep(0.02)
        return v

    def reaches(self, state):
        return self.until(lambda: self.said['state'] == state) or pytest.fail(f'{self.said} and not {state}')

    def shows(self, fps):
        """Frames in a second of the film, once they have settled"""
        close = lambda: abs((self['estimated-vf-fps'] or 0) - fps) < 0.02 * fps
        return self.until(close) or pytest.fail(f'{self["estimated-vf-fps"]} frames per second and not {fps}')


@pytest.fixture(scope='session')
def film(tmp_path_factory):
    folder = tmp_path_factory.mktemp('films')

    def make(rate, seconds=60, extra=()):
        file = folder / (re.sub(r'\W', '_', f'{rate}-{seconds}-{extra}') + '.mkv')
        if not file.exists():
            source = f'testsrc2=size=320x180:rate={rate}:duration={seconds}'
            subprocess.run(
                [
                    'ffmpeg',
                    '-v',
                    'error',
                    '-f',
                    'lavfi',
                    '-i',
                    source,
                    *extra,
                    '-c:v',
                    'libx264',
                    '-g',
                    '48',
                    '-preset',
                    'ultrafast',
                    file,
                ],
                check=True,
            )
        return file

    return make


@pytest.fixture
def play(request, tmp_path):
    started = []

    def start(film, **options):
        if not request.config.getoption('mpv'):
            pytest.skip('needs --mpv and --library')
        files = {name: request.config.getoption(name) for name in ('library', 'model')}
        started.append(Mpv(request.config.getoption('mpv'), tmp_path, film, **files, **options))
        return started[-1]

    yield start
    for mpv in started:
        mpv.process.kill()
        mpv.process.wait()


@pytest.mark.parametrize(
    'source, display, shown',
    [
        # Every frame equally long: a whole number of refreshes, near 60
        ('24', 60, 60),
        ('24', 100, 50),
        ('24', 120, 60),
        ('24', 144, 72),
        ('24', 165, 55),
        ('24', 75, 75),
        ('24', 240, 60),
        ('24', 0, 60),  # a screen that says nothing
        ('25', 60, 60),
        ('30', 60, 60),
        ('24', 30, 30),  # slower than 48: what it has
        ('24000/1001', 60, 59.94),  # in step with the film
        ('24000/1001', 143.9, 71.928),
        # Enough of its own
        ('60', 60, 60),
        ('50', 50, 50),
        ('60', 100, 60),
    ],
)
def test_the_rate_suits_the_screen(play, film, source, display, shown):
    mpv = play(film(source), display=display)
    mpv.reaches('enough' if eval(source) >= 0.99 * shown or source == '60' else 'working')
    mpv.shows(shown)
    assert abs(float(mpv.said['source-fps']) - eval(source)) < 0.001


def test_the_speed_of_the_playback_leaves_no_frame_unseen(play, film):
    mpv = play(film('24'), display=60)
    mpv.reaches('working')
    for speed, shown in ((1.5, 40), (2, 30), (3, 24), (0.5, 120), (1, 60)):
        mpv.command('set_property', 'speed', speed)
        mpv.command('vf-command', 'rife', 'speed', str(speed))
        mpv.reaches('working' if shown > 24 else 'enough')
        mpv.shows(shown)


def test_a_wrong_frame_rate_in_the_file_is_measured(play, film):
    # Says 60 and has 20
    mpv = play(film('60', extra=['-vf', 'select=not(mod(n\\,3))', '-fps_mode', 'vfr']), display=60)
    mpv.reaches('working')
    mpv.shows(60)


@pytest.mark.parametrize(
    'source, share, ms, fits',
    [
        ('24', 0.7, 19, False),  # 4 of 5 frames are new: 0.7 x 16.7 ms / 0.8 = 14.6 ms for each
        ('25', 0.7, 18, False),  # 11 of 12: 12.7 ms
        ('30', 0.7, 22, True),  # every other one: 23.3 ms
        ('24', 0.95, 19, True),  # 19.8 ms
    ],
)
def test_a_quality_has_the_time_of_the_frames_that_are_not_new(play, film, monkeypatch, source, share, ms, fits):
    monkeypatch.setenv('RIFE_STUB_MS', str(ms))  # of the best level
    mpv = play(film(source), display=60, share=share)
    assert mpv.until(lambda: int(mpv.said.get('made', 0)) > 60)
    assert (mpv.said['level'] == 'all/1') == fits, mpv.said


def test_nothing_is_made_where_nothing_moves(play, film):
    mpv = play(film('24', extra=['-vf', 'drawbox=color=gray:t=fill']), display=60)
    mpv.reaches('working')
    time.sleep(2)
    assert (mpv.said['made'], mpv.said['left-out'], float(mpv.said['fps'])) == ('0', '0', 60)


def test_a_slow_gpu_leaves_frames_out(play, film, monkeypatch):
    monkeypatch.setenv('RIFE_STUB_MS', '400')
    mpv = play(film('24'), display=60)
    mpv.reaches('working')
    began = mpv['time-pos']
    time.sleep(4)
    assert mpv['time-pos'] - began > 3.6  # and the film keeps its speed
    assert int(mpv.said['left-out']) > 50 and int(mpv.said['made']) > 5


@pytest.mark.parametrize('smaller', [False, True])
def test_the_film_goes_on_when_the_gpu_fails(play, film, monkeypatch, smaller):
    """A driver that starts anew while a film plays: no frame of the film is missing, and the reason can be read"""
    monkeypatch.setenv('RIFE_STUB_FAIL', '60')
    mpv = play(
        film('24'), after=',lavfi=[showinfo]', display=60, **({'max-width': 160, 'max-height': 90} if smaller else {})
    )
    mpv.reaches('failed')
    assert mpv.said['error']
    at, began = mpv['time-pos'], time.monotonic()
    time.sleep(3)
    assert abs(mpv['time-pos'] - at - (time.monotonic() - began)) < 0.2
    assert mpv['video-out-params/w'] == 320  # not made smaller, as that is work of the GPU too
    times = [float(t) for t in re.findall(r'pts_time:([0-9.]+)', mpv.log.read_text())]
    assert len(times) > 100 and max(b - a for a, b in zip(times, times[1:], strict=False)) < 0.05


def test_the_film_goes_on_while_the_network_is_compiled(play, film, monkeypatch):
    """The level in use comes first; a lower one that is not there yet is not used instead"""
    monkeypatch.setenv('RIFE_STUB_PREPARE', '2')
    mpv = play(film('24'), after=',lavfi=[showinfo]', display=60)
    mpv.reaches('opening')
    at, began = mpv['time-pos'], time.monotonic()
    time.sleep(1)
    assert mpv.said['state'] == 'opening' and mpv.said['made'] == '0'
    assert abs(mpv['time-pos'] - at - (time.monotonic() - began)) < 0.2
    mpv.reaches('working')
    assert mpv.until(lambda: mpv.said['level'] == 'all/1') and mpv.said['left-out'] == '0'
    mpv.command('vf-command', 'rife', 'level', 'smooth')
    mpv.reaches('opening')
    mpv.shows(24)
    mpv.reaches('working')
    assert mpv.until(lambda: mpv.said['level'] == 'all/0'), mpv.said
    mpv.shows(60)
    times = [float(t) for t in re.findall(r'pts_time:([0-9.]+)', mpv.log.read_text())]
    assert max(b - a for a, b in zip(times, times[1:], strict=False)) < 0.05


def test_the_next_film_of_the_same_size_has_new_frames_at_once(play, film, monkeypatch):
    monkeypatch.setenv('RIFE_STUB_PREPARE', '3')
    mpv = play(film('24'), display=60)
    mpv.reaches('working')
    mpv.command('loadfile', str(film('25')))
    assert mpv.until(lambda: mpv.said.get('source-fps') == '25.000')
    assert mpv.until(lambda: mpv.said['state'] == 'working', 1), mpv.said
    mpv.command('quit')
    assert mpv.process.wait(5) == 0


def test_leaving_while_the_network_is_compiled(play, film, monkeypatch):
    monkeypatch.setenv('RIFE_STUB_PREPARE', '60')
    mpv = play(film('24'), display=60)
    mpv.reaches('opening')
    began = time.monotonic()
    mpv.command('quit')
    assert mpv.process.wait(20) == 0 and time.monotonic() - began < 1


TOP, BOTTOM, LEFT, RIGHT = 'iw:ih/2:0:0', 'iw:ih/2:0:ih/2', 'iw/2:ih:0:0', 'iw/2:ih:iw/2:0'


@pytest.mark.parametrize(
    'pixels, turned, smaller, new, plain, other',
    [
        ('yuv420p', 0, 1, LEFT, RIGHT, 'film'),
        ('yuv420p', 0, 1, LEFT, RIGHT, 'dis'),
        ('yuv420p10le', 0, 1, LEFT, RIGHT, 'film'),
        ('yuv420p10le', 0, 1, LEFT, RIGHT, 'memc'),
        ('yuv420p', 0, 2, LEFT, RIGHT, 'film'),
        ('yuv420p', 0, 2, LEFT, RIGHT, 'memc'),
        # What the person sees on the left and on the right
        ('yuv420p', 90, 1, BOTTOM, TOP, 'film'),
        ('yuv420p', 90, 1, BOTTOM, TOP, 'memc'),
        ('yuv420p', 180, 1, RIGHT, LEFT, 'film'),
        ('yuv420p', 180, 1, RIGHT, LEFT, 'dis'),
        ('yuv420p', 270, 1, TOP, BOTTOM, 'film'),
        ('yuv420p', 270, 1, TOP, BOTTOM, 'memc'),
    ],
)
def test_the_right_half_shows_something_else(play, film, pixels, turned, smaller, new, plain, other):
    """The film without new frames, or what another method makes. The stand-in for the network shows the nearer one of two frames, so half of the new frames
    differ from the frame before them; for the other methods it shows the farther one"""
    source = film('24', seconds=6, extra=['-pix_fmt', pixels])
    # The checksums of the planes of every frame that comes out, and of what the film has
    graph = f'split[a][b];[a]crop={new},showinfo@new[a];[b]crop={plain},showinfo@plain,nullsink;[a]null'
    options = {'max-width': 160, 'max-height': 90} if smaller == 2 else {}
    before = f'format:rotate={turned},' if turned else ''
    mpv = play(source, before=before, after=f',lavfi=graph=%{len(graph)}%{graph}', display=60, compare=other, **options)
    assert mpv.until(lambda: mpv['eof-reached'])
    assert mpv.said['compare'] == other
    shown = {'new': {}, 'plain': {}}
    for half, at, sums in re.findall(
        r'showinfo@(new|plain).*pts_time:([0-9.]+).*plane_checksum:\[([^]]+)\]', mpv.log.read_text()
    ):
        shown[half][float(at)] = [int(x, 16) for x in sums.split()]
    raw = subprocess.run(
        ['ffmpeg', '-v', 'error', '-i', source, '-f', 'rawvideo', '-'], capture_output=True, check=True
    )
    samples = np.frombuffer(raw.stdout, '<u2' if '10' in pixels else 'u1').reshape(-1, 320 * 180 * 3 // 2)

    def sums(frame, crop, smaller=smaller):
        planes = np.split(samples[min(frame, len(samples) - 1)], [320 * 180, 320 * 180 * 5 // 4])
        res = []
        for plane, width in zip(planes, (320, 160, 160), strict=True):
            plane = plane.reshape(-1, width)[::smaller, ::smaller]
            h, w = plane.shape
            part = {TOP: np.s_[: h // 2], BOTTOM: np.s_[h // 2 :], LEFT: np.s_[:, : w // 2], RIGHT: np.s_[:, w // 2 :]}[
                crop
            ]
            res.append(zlib.adler32(plane[part].tobytes(), 0))
        return res

    # Matroska rounds times to milliseconds
    beats = [(time, int(time * 24 + 0.02), time * 24 % 1) for time in sorted(shown['new'])]
    assert len(beats) > 300 and len(shown['plain']) == len(beats)
    # In its own size until the network is ready
    wrong = [
        time for time, frame, _ in beats if shown['plain'][time] not in (sums(frame, plain), sums(frame, plain, 1))
    ]
    if other == 'film':  # the nearest frame of the film
        wrong = [
            time
            for time, _, _ in beats
            if shown['plain'][time] not in (sums(int(time * 24 + 0.55), plain), sums(int(time * 24 + 0.55), plain, 1))
        ]
        assert not wrong
    else:  # a moment before a frame of the film the farther one is that before it
        farther = [time for time, frame, way in beats if way < 0.45 and shown['plain'][time] == sums(frame + 1, plain)]
        assert set(wrong) <= {*farther, *(time for time, _, way in beats if way > 0.98)} and len(farther) > 80
    ahead = [time for time, frame, way in beats if way > 0.55 and shown['new'][time] == sums(frame + 1, new)]
    assert len(ahead) > 80


@pytest.mark.parametrize('rate, lengths, offset', [(24, {2, 3}, 0), (30, {2}, 0.25)])
def test_the_film_on_the_right_is_the_nearest(play, film, rate, lengths, offset):
    """Each frame of the film as long as without new frames, and not later than those on the left"""
    source = film(str(rate), seconds=6)
    graph = f'split[a][b];[a]crop={RIGHT},showinfo@plain,nullsink;[b]null'
    mpv = play(source, after=f',lavfi=graph=%{len(graph)}%{graph}', display=60, compare='film')
    assert mpv.until(lambda: mpv['eof-reached'])
    shown = re.findall(r'showinfo@plain.*pts_time:([0-9.]+).*plane_checksum:\[([0-9A-F]+)', mpv.log.read_text())
    raw = subprocess.run(
        ['ffmpeg', '-v', 'error', '-i', source, '-vf', f'crop={RIGHT}', '-f', 'rawvideo', '-'],
        capture_output=True,
        check=True,
    )
    frames = np.frombuffer(raw.stdout, 'u1').reshape(-1, 160 * 180 * 3 // 2)
    number = {zlib.adler32(frame[: 160 * 180].tobytes(), 0): i for i, frame in enumerate(frames)}
    assert len(number) == len(frames)
    # After the network is ready and before the end
    beats = [(float(time), number[int(sums, 16)]) for time, sums in shown if 2 < float(time) < 5]
    runs = [len(list(run)) for _, run in itertools.groupby(frame for _, frame in beats)]
    assert len(beats) > 170 and set(runs[1:-1]) == lengths
    assert abs(np.mean([frame - time * rate for time, frame in beats]) - offset) < 0.05


def test_a_single_picture_is_shown(play, film):
    mpv = play(film('1', seconds=1), display=60)
    assert mpv.until(lambda: mpv['eof-reached'] and mpv['video-out-params/w'] == 320), mpv['eof-reached']


def test_changes_while_it_plays(play, film):
    mpv = play(film('24'), display=60)
    mpv.reaches('working')
    mpv.command('vf-command', 'rife', 'level', 'smooth')
    assert mpv.until(lambda: mpv.said['level'] == 'all/0'), mpv.said
    mpv.command('vf-command', 'rife', 'level', 'quality')  # step by step, ten seconds each
    assert mpv.until(lambda: mpv.said['level'] != 'all/0'), mpv.said
    mpv.command('vf-command', 'rife', 'enabled', 'no')
    mpv.reaches('off')
    mpv.shows(24)
    mpv.command('vf-command', 'rife', 'enabled', 'yes')
    mpv.reaches('working')
    mpv.command('vf-command', 'rife', 'display', '100')
    mpv.shows(50)
    for compare in ('film', 'dis', 'memc', 'no'):
        mpv.command('vf-command', 'rife', 'compare', compare)
        assert mpv.said['compare'] == compare


def test_jumps_and_the_end(play, film):
    mpv = play(film('24'), display=60)
    mpv.reaches('working')
    for to in (30, 5.3, 41):
        mpv.command('seek', to, 'absolute+exact')
        assert mpv.until(lambda to=to: abs(mpv['time-pos'] - to) < 0.5, 3), (to, mpv['time-pos'])
        assert mpv.said['state'] == 'working'  # the network stays
    mpv.command('seek', 59, 'absolute+exact')
    assert mpv.until(lambda: mpv['eof-reached'])
    assert mpv['time-pos'] > 59.9
    # Behind the end mpv shows the last frame, although it lies before the target
    mpv.command('seek', 10, 'absolute+exact')
    assert mpv.until(lambda: mpv['time-pos'] < 11)
    mpv.command('seek', 100, 'absolute+exact')
    assert mpv.until(lambda: mpv['time-pos'] > 59.9)
    mpv.command('set_property', 'pause', False)
    mpv.command('seek', 10, 'absolute')
    mpv.shows(60)
