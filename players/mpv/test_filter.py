"""The filter `rife` in mpv, without a GPU: the library is the stand-in of the tests, which makes frames out of nothing.

PYTHONPATH=tools uv run python tests/test_checks.py build/stub.gguf
uv run pytest players/mpv --mpv=<mpv with the patches> --libmpv=<and its library> --library=build/librife_stub_shared.so --model=build/stub.gguf"""

import json
import os
import re
import socket
import subprocess
import sys
import time

import pytest

# An app that holds libmpv: the arguments of mpv, and a function of the filter for each line that comes
APP = """
import ctypes, sys
mpv = ctypes.CDLL(sys.argv[1])
mpv.mpv_create.restype = ctypes.c_void_p
handle = ctypes.c_void_p(mpv.mpv_create())
*options, film = sys.argv[2:]
for name, value in (option[2:].split('=', 1) for option in options):
    assert mpv.mpv_set_option_string(handle, name.encode(), value.encode()) >= 0, name
assert mpv.mpv_initialize(handle) == 0
mpv.mpv_command(handle, (ctypes.c_char_p * 3)(b'loadfile', film.encode(), None))
for line in sys.stdin:
    name, *numbers = line.split()
    mpv[name](*map(int, numbers))
"""


class Mpv:
    def __init__(self, program, folder, film, before='', after='', **options):
        path, self.log = folder / 'socket', folder / 'log'
        filter = ':'.join(f'{k}={v}' for k, v in options.items())
        self.process = subprocess.Popen(
            [*program, '--config=no', '--vo=null', '--ao=null', '--keep-open=yes', '--msg-level=all=error', f'--input-ipc-server={path}',
             f'--vf={before}@rife:rife:{filter}{after}', f'--log-file={self.log}', film],
            stdin=subprocess.PIPE,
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

    def call(self, *words):
        self.process.stdin.write(' '.join(map(str, words)).encode() + b'\n')
        self.process.stdin.flush()
        time.sleep(0.2)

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

    def start(film, app=False, **options):
        mpv, libmpv = request.config.getoption('mpv'), request.config.getoption('libmpv')
        program = [sys.executable, '-c', APP, libmpv] if app else [mpv]
        if not program[-1]:
            pytest.skip('needs --mpv, --libmpv and --library')
        files = {name: request.config.getoption(name) for name in ('library', 'model')}
        started.append(Mpv(program, tmp_path, film, **files, **options))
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
    assert (mpv.said['level'] == '180-2') == fits, mpv.said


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


@pytest.mark.parametrize(
    'gpus, faults, chosen, device, says',
    [
        ('', '', {}, 'stub', None),
        ('none', '', {}, 'stub processor', 'no GPU here runs the engine'),
        ('old', '', {}, 'stub processor', 'no GPU here runs the engine'),
        ('', 'plain=wrong', {}, 'stub processor', 'computes wrong pictures'),
        ('', '', {'gpu': -1}, 'stub processor', None),
        ('old', '', {'gpu': 0}, None, 'storageBuffer16BitAccess'),  # one that was asked for is not replaced
        ('', 'plain=wrong', {'gpu': 0}, None, 'computes wrong pictures'),
    ],
)
def test_the_processor_computes_where_no_gpu_can(play, film, tmp_path, monkeypatch, gpus, faults, chosen, device, says):
    monkeypatch.setenv('RIFE_STUB_GPUS', gpus)
    monkeypatch.setenv('RIFE_STUB_FAULTS', faults)
    mpv = play(film('24'), display=60, cache=tmp_path / 'cache', **chosen)
    mpv.reaches('working' if device else 'failed')
    on_processor = device == 'stub processor'
    if device:
        mpv.command('loadfile', str(film('25')))  # which takes the network over
        assert mpv.until(lambda: mpv.said.get('source-fps') == '25.000' and mpv.said['state'] == 'working')
        assert (mpv.said['device'], mpv.said['processor']) == (device, 'yes' if on_processor else 'no')
    lines = re.findall('.*the processor computes: stub processor', mpv.log.read_text())
    assert len(lines) == (on_processor and not chosen)
    if says:
        assert says in (lines[0] if lines else mpv.said['error'])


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
    assert mpv.until(lambda: mpv.said['level'] == '180-2') and mpv.said['left-out'] == '0'
    mpv.command('vf-command', 'rife', 'level', 'smooth')
    mpv.reaches('opening')
    mpv.shows(24)
    mpv.reaches('working')
    assert mpv.until(lambda: mpv.said['level'] == '180-1'), mpv.said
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


@pytest.mark.parametrize(
    'steps', [['filter', 'mpv_rife_rest 1'], ['mpv_rife_rest 1', 'filter'], ['filter', 'mpv_rife_drop']]
)
def test_no_network_stays_if_the_app_says_so(play, film, monkeypatch, steps):
    """The surface of a phone's app goes with it, and the filter with that, in any order"""
    monkeypatch.setenv('RIFE_STUB_PREPARE', '3')
    mpv = play(film('24'), app=True, display=60)
    mpv.reaches('working')
    filter = mpv['vf']
    for step in steps:
        mpv.command('set_property', 'vf', []) if step == 'filter' else mpv.call(step)
    mpv.call('mpv_rife_rest', 0)
    mpv.command('set_property', 'vf', filter)
    # `waiting` until the first frame comes; with a network that has stayed the next state is `working`
    assert mpv.until(lambda: (state := mpv.said['state']) != 'waiting' and state) == 'opening'


def test_leaving_while_the_network_is_compiled(play, film, monkeypatch):
    monkeypatch.setenv('RIFE_STUB_PREPARE', '60')
    mpv = play(film('24'), display=60)
    mpv.reaches('opening')
    began = time.monotonic()
    mpv.command('quit')
    assert mpv.process.wait(20) == 0 and time.monotonic() - began < 1


def test_a_single_picture_is_shown(play, film):
    mpv = play(film('1', seconds=1), display=60)
    assert mpv.until(lambda: mpv['eof-reached'] and mpv['video-out-params/w'] == 320), mpv['eof-reached']


def test_changes_while_it_plays(play, film):
    mpv = play(film('24'), display=60)
    mpv.reaches('working')
    mpv.command('vf-command', 'rife', 'level', 'smooth')
    assert mpv.until(lambda: mpv.said['level'] == '180-1'), mpv.said
    mpv.command('vf-command', 'rife', 'level', 'quality')  # step by step, ten seconds each
    assert mpv.until(lambda: mpv.said['level'] != '180-1'), mpv.said
    mpv.command('vf-command', 'rife', 'enabled', 'no')
    mpv.reaches('off')
    mpv.shows(24)
    mpv.command('vf-command', 'rife', 'enabled', 'yes')
    mpv.reaches('working')
    mpv.command('vf-command', 'rife', 'display', '100')
    mpv.shows(50)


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


def test_a_stream_begins_at_its_target(play, film, tmp_path):
    """One key frame at its beginning, and no more of it for now: nothing says how far mpv could go in what it holds"""
    whole = film('24', extra=('-x264-params', 'keyint=9999:scenecut=0'))
    stream = tmp_path / 'stream'
    os.mkfifo(stream)
    mpv = play(film('24'), display=60)
    mpv.command('loadfile', str(stream), 'replace', -1, 'start=20')
    with open(stream, 'wb', buffering=0) as to:
        to.write(whole.read_bytes()[: whole.stat().st_size // 2])
        assert mpv.until(lambda: (mpv['time-pos'] or 0) >= 20, 5), mpv['time-pos']
        assert mpv['time-pos'] < 23
        mpv.shows(60)
