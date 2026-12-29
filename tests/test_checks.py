"""The test picture of the model file, which a GPU computes before its first film (src/checked.h): what is remembered, and what follows from a wrong picture, an
error and a crash. With the stand-in for the network; tests/test_engine.py does the same with the kernels."""

import json
import os
import re
import subprocess
import sys
import time

import check
import pytest
from conftest import ABOUT, ROOT, built, random_state
from convert import layers, write
from rife.library import Library

MATRIX, PLAIN = 'matrix 16x16x16', 'plain'
UNTRIED = {'RIFE_STUB_KERNELS': PLAIN, 'RIFE_STUB_UNTRIED': MATRIX}  # a GPU of an architecture that nobody has tested


def write_model(path):
    """The stand-in returns the nearer frame, so the first one is right for it. For players/mpv/test_filter.py this file is a program that writes one"""
    right = check.packed(check.frame(0))
    write(path, layers(random_state((32, 16), 2)), 'checked', [4, 2], levels=[(0, 0), (0, 1)], check=right, **ABOUT)


@pytest.fixture(scope='module')
def model(tmp_path_factory):
    path = tmp_path_factory.mktemp('model') / 'checked.gguf'
    write_model(path)
    return path


OPEN = f"""
import sys
sys.path.insert(0, {str(ROOT / 'python')!r})
from rife.library import Error, Library, Video
model, cache = sys.argv[1:]
library = Library({str(built('rife_stub_shared'))!r})
try:
    print(library.open(model, Video(64, 64, 8, 1, 1, 0), cache=cache or None).kernels())
except Error as e:
    print('error', e.code, e)
"""


@pytest.fixture
def start(model, tmp_path):
    """Opens a film in a process of its own; returns its kernels or its error, and how many networks were opened for the check"""
    log = tmp_path / 'log'

    def start(faults='', cache=tmp_path / 'cache', model=model, wait=True, **environment):
        log.write_text('')
        env = {**os.environ, 'RIFE_STUB_LOG': str(log), 'RIFE_STUB_KERNELS': MATRIX, 'RIFE_STUB_FAULTS': faults}
        command = [sys.executable, '-c', OPEN, model, cache]
        process = subprocess.Popen(command, stdout=subprocess.PIPE, text=True, env=env | environment)
        if not wait:
            return process
        said = process.communicate(timeout=60)[0].strip()
        return said, len(re.findall(f'open {check.W}x{check.H}', log.read_text()))

    return start


@pytest.fixture
def checks(tmp_path, monkeypatch):
    monkeypatch.setenv('RIFE_STUB_KERNELS', MATRIX)
    return lambda: Library(built('rife_stub_shared')).checks(0, tmp_path / 'cache')


def test_a_right_picture_is_computed_once(start, checks):
    assert start() == (MATRIX, 1)
    assert start() == (MATRIX, 0)
    assert checks() == [('checked 2026-12-22', MATRIX, 'right', 99.0, '')]


def test_wrong_with_matrices(start, checks):
    assert start('matrix=wrong') == (PLAIN, 2)
    assert start('matrix=wrong') == (PLAIN, 0)
    assert [c[1:3] for c in checks()] == [(MATRIX, 'wrong'), (PLAIN, 'right')]


def test_wrong_with_both(start):
    for opened in (2, 0):
        said, count = start('matrix=wrong plain=wrong')
        assert said.startswith('error 5 ') and MATRIX in said and PLAIN in said and count == opened


def test_an_error_with_matrices(start, checks):
    assert start('matrix=error') == (PLAIN, 2)
    assert start('matrix=error') == (PLAIN, 0)
    assert checks()[0][2:] == ('failed', 0, 'the "GPU" is gone')


def test_an_error_with_both_is_not_remembered(start):
    """Such as no memory left: another program had it"""
    assert start('matrix=error plain=error')[0].startswith('error 4 ')
    assert start() == (MATRIX, 1)


def test_a_crash_is_not_repeated(start, checks):
    both = 'matrix=crash plain=crash'
    assert start(both) == ('', 1)
    assert start(both) == ('', 1)  # with the plain ones
    assert start(both) == ('', 1)  # once more: somebody may have ended the program
    said, count = start(both)
    assert said.startswith('error 5 ') and count == 0
    assert [c[1:3] for c in checks()] == [(MATRIX, 'unfinished'), *[(PLAIN, 'unfinished')] * 2]


def test_after_a_crash_with_matrices_the_plain_kernels(start, model, tmp_path):
    start('matrix=crash')
    assert start('matrix=crash') == (PLAIN, 1)
    assert start('matrix=crash') == (PLAIN, 0)
    other = tmp_path / 'other.gguf'
    write(other, layers(random_state((32, 16), 2, 1)), 'other', [4, 2], check=check.packed(check.frame(0)) ^ 1, **ABOUT)  # fmt: skip
    assert start('matrix=crash', model=other) == (PLAIN, 1)  # no crash for every model


def test_another_driver_is_checked_again(start):
    start('matrix=wrong plain=wrong')
    assert start(RIFE_STUB_DRIVER='none 2') == (MATRIX, 1)


def test_a_driver_whose_name_has_lines(start):
    """Adreno: 'Driver Build: ..., Date: 12/03/25\\nCompiler Version: ...'"""
    assert [start(RIFE_STUB_DRIVER='Build: 1\nBranch:\t') for _ in range(2)] == [(MATRIX, 1), (MATRIX, 0)]


def test_two_programs_at_the_same_time(start, tmp_path):
    """The second one waits for the first: it has not crashed"""
    first = start(wait=False, RIFE_STUB_MS='1500', RIFE_STUB_LOG=str(tmp_path / 'other'))
    notes = tmp_path / 'cache'
    for _ in range(500):
        if any('begun' in p.read_text() for p in notes.glob('checks-*')):
            break
        time.sleep(0.01)
    assert start() == (MATRIX, 0)
    assert first.communicate()[0].strip() == MATRIX


def test_a_program_that_ends_by_itself_meanwhile(start, model, tmp_path):
    """Its handlers run, so this was no crash"""
    c_library = 'ucrtbase' if sys.platform == 'win32' else None
    code = OPEN.replace('import sys', 'import ctypes, sys, threading, time', 1).replace(
        'try:', f'threading.Timer(0.5, lambda: ctypes.CDLL({c_library!r}).exit(0)).start()\ntry:'
    )
    env = {**os.environ, 'RIFE_STUB_KERNELS': MATRIX, 'RIFE_STUB_MS': '3000'}
    ended = lambda cache: subprocess.run([sys.executable, '-c', code, model, tmp_path / cache], env=env, check=True)
    ended('cache')
    assert start() == (MATRIX, 1)
    ended('other')
    process = start(cache=tmp_path / 'other', wait=False, RIFE_STUB_MS='3000')
    time.sleep(1.5)
    process.kill()
    process.communicate()
    assert start(cache=tmp_path / 'other') == (PLAIN, 1)


def test_without_a_folder_to_write_to(start, tmp_path):
    """Checked in every process, once"""
    (tmp_path / 'file').touch()
    for _ in range(2):
        assert start(cache=tmp_path / 'file/cache') == (MATRIX, 1)
    assert start('matrix=wrong', cache=tmp_path / 'file/cache') == (PLAIN, 2)


def test_a_model_without_a_picture(start, small_model):
    assert start('matrix=wrong', model=small_model) == (MATRIX, 0)


def test_the_program_tells_it(start, model, tmp_path):
    """device.describe, for a report; and the error of an action"""
    program = built('rife_program_stub', program=True)

    def rife(action, *values, faults='matrix=wrong plain=wrong'):
        env = {
            **os.environ,
            'XDG_CACHE_HOME': str(tmp_path),
            'LOCALAPPDATA': str(tmp_path),
            'RIFE_STUB_KERNELS': MATRIX,
            'RIFE_STUB_FAULTS': faults,
        }
        done = subprocess.run([program, action, *values], capture_output=True, text=True, env=env, check=False)
        return done.returncode, json.loads(done.stdout)

    assert 'checks' not in rife('device.describe')[1]
    size = 'width=64', 'height=64', 'seconds=0.1'
    status, said = rife('device.benchmark', f'model={model}', 'device=0', *size)
    assert (status, said['error']['code']) == (1, 'wrong_picture')
    first, second = rife('device.describe')[1]['checks']
    assert (first['model'], first['kernels'], first['result']) == ('checked 2026-12-22', MATRIX, 'wrong')
    assert first['db'] < 50 and second['kernels'] == PLAIN


def computed(model, folder, *values, faults):
    """What `device.benchmark` says, and its lines for a person"""
    program = built('rife_program_stub', program=True)
    env = {**os.environ, 'XDG_CACHE_HOME': str(folder), 'LOCALAPPDATA': str(folder), 'RIFE_STUB_FAULTS': faults}
    command = [program, 'device.benchmark', f'model={model}', 'width=64', 'height=64', 'seconds=0.1', *values]
    done = subprocess.run(command, capture_output=True, text=True, env=env, check=False)
    return json.loads(done.stdout), [line for line in done.stderr.splitlines() if 'the processor computes' in line]


def test_the_processor_replaces_a_gpu_with_wrong_pictures(model, tmp_path):
    for faults in ('plain=wrong', 'plain=wrong'):  # now, and when it is known
        said, lines = computed(model, tmp_path, faults=faults)
        assert (said['device'], said['processor'], said['check_db']) == ('stub processor', True, 99) and len(lines) == 1
        assert 'stub (none 1) computes wrong pictures' in lines[0] and lines[0].endswith('computes: stub processor')


def test_it_does_not_replace_a_gpu_that_was_asked_for(model, tmp_path):
    said, lines = computed(model, tmp_path, 'device=0', faults='plain=wrong')
    assert said['error']['code'] == 'wrong_picture' and not lines


def test_a_processor_with_wrong_pictures_is_an_error(model, tmp_path):
    said, _ = computed(model, tmp_path, faults='plain=wrong cpu=wrong')
    assert said['error']['code'] == 'wrong_picture' and 'stub processor' in said['error']['message']


def in_vapoursynth(model, folder, code, **environment):
    env = {**os.environ, 'XDG_CACHE_HOME': str(folder), 'LOCALAPPDATA': str(folder), **environment}
    code = (
        f"""
import vapoursynth as vs
vs.core.add_log_handler(lambda kind, text: 'RIFE' in text and print(text))
vs.core.std.LoadPlugin({str(built('rifecpp_stub'))!r})
clip = vs.core.std.BlankClip(width=64, height=64, format=vs.YUV420P8, length=5, fpsnum=24, fpsden=1)
options = dict(model={str(model)!r}, fps_num=60, fps_den=1)
"""
        + code
    )
    return subprocess.run([sys.executable, '-c', code], capture_output=True, text=True, env=env, check=True).stdout


def test_a_film_goes_on_with_the_processor(model, tmp_path):
    """Also behind a seek, when the script runs again; that is said once"""
    log = tmp_path / 'log'
    code = """
for _ in range(3):
    made = clip.rifecpp.RIFE(**options)
    assert made.fps == 60 and made.get_frame(1)
    del made
"""
    said = in_vapoursynth(model, tmp_path, code, RIFE_STUB_FAULTS='plain=wrong', RIFE_STUB_LOG=str(log))
    assert said.count('the processor computes: stub processor') == 1 and 'wrong pictures' in said
    assert len([line for line in log.read_text().splitlines() if line.startswith('open 64x64')]) == 1


def test_a_player_shows_the_film_as_it_is(model, tmp_path):
    """Where the processor cannot replace the GPU. The plugin gives the clip back, and the reason to its status file; who converts a film gets the error"""
    status = tmp_path / 'status'
    code = f"""
made = clip.rifecpp.RIFE(**options, realtime=1, status={str(status)!r})
assert made.fps == 24 and made.num_frames == 5 and made.get_frame(1)
try:
    clip.rifecpp.RIFE(**options)
except vs.Error as e:
    print(e)
"""
    said = in_vapoursynth(model, tmp_path, code, RIFE_STUB_FAULTS='plain=wrong', RIFE_STUB_CPU='lacks AVX2')
    assert 'wrong pictures' in said
    told = json.loads(status.read_text())
    assert told['new_frames'] is False and 'wrong pictures' in told['error']


def test_the_program_names_the_kernels_that_it_uses(model, tmp_path):
    program = built('rife_program_stub', program=True)
    env = {**os.environ, 'XDG_CACHE_HOME': str(tmp_path), 'LOCALAPPDATA': str(tmp_path)}
    env |= {'RIFE_STUB_KERNELS': MATRIX, 'RIFE_STUB_FAULTS': 'matrix=wrong'}
    command = [program, 'device.benchmark', f'model={model}', 'width=64', 'height=64', 'seconds=0.1']
    said = json.loads(subprocess.run(command, capture_output=True, env=env, check=True).stdout)
    assert (said['kernels'], said['check_db']) == (PLAIN, 99)
    listed = json.loads(subprocess.run([program, 'device.describe'], capture_output=True, env=env, check=True).stdout)
    assert listed['kernels'] == PLAIN


@pytest.fixture
def attempt(model, tmp_path):
    """`rife device.try`: its exit status, how long it took, and what `device.describe` says afterwards"""
    program = built('rife_program_stub', program=True)

    def attempt(faults='', seconds=30, **environment):
        env = {**os.environ, 'XDG_CACHE_HOME': str(tmp_path), 'LOCALAPPDATA': str(tmp_path)}
        env |= {'RIFE_STUB_FAULTS': faults, **UNTRIED, **environment}
        begun = time.monotonic()
        command = [program, 'device.try', f'model={model}', f'seconds={seconds}']
        status = subprocess.run(command, env=env, timeout=50, check=False).returncode
        took = time.monotonic() - begun
        told = subprocess.run([program, 'device.describe'], capture_output=True, env=env, check=True).stdout
        return status, took, json.loads(told)

    return attempt


def test_untried_matrices_wait_for_a_program_of_their_own(start, attempt, model, tmp_path):
    folder = tmp_path / 'rife.cpp'
    assert start(cache=folder, **UNTRIED) == (PLAIN, 1)
    status, _, told = attempt()
    assert (status, told['kernels'], told['features'][0]['use']) == (0, MATRIX, 'used') and 'untried' not in told
    assert start(cache=folder, **UNTRIED) == (MATRIX, 0)
    other = tmp_path / 'other.gguf'
    write(other, layers(random_state((32, 16), 2, 1)), 'other', [4, 2], check=check.packed(check.frame(0)) ^ 1, **ABOUT)  # fmt: skip
    # One right picture is enough to try the next model in a player
    assert start(cache=folder, model=other, **UNTRIED) == (MATRIX, 1)


@pytest.mark.parametrize('fault', ['wrong', 'error', 'crash', 'hang'])
def test_untried_matrices_that_fail(start, attempt, tmp_path, fault):
    """No player ever computes with them, and nobody tries them again"""
    _, took, told = attempt(f'matrix={fault}', seconds=1 if fault == 'hang' else 30)
    assert took < 20 and told['kernels'] == PLAIN and 'untried' not in told
    assert start(f'matrix={fault}', cache=tmp_path / 'rife.cpp', **UNTRIED)[0] == PLAIN


def test_a_film_does_not_wait_for_untried_matrices(start, model, tmp_path):
    program, folder = built('rife_program_stub', program=True), tmp_path / 'rife.cpp'
    env = {
        **os.environ,
        'XDG_CACHE_HOME': str(tmp_path),
        'LOCALAPPDATA': str(tmp_path),
        'RIFE_STUB_FAULTS': 'matrix=hang',
        **UNTRIED,
    }
    hangs = subprocess.Popen([program, 'device.try', f'model={model}'], env=env)
    try:
        for _ in range(1000):
            if any(f'{MATRIX}\tbegun' in p.read_text() for p in folder.glob('checks-*')):
                break
            time.sleep(0.01)
        begun = time.monotonic()
        assert start(cache=folder, **UNTRIED) == (PLAIN, 0)
        assert time.monotonic() - begun < 20
    finally:
        hangs.kill()
        hangs.wait()


def test_only_untried_matrices_are_tried(attempt):
    status, _, told = attempt('matrix=crash plain=crash', RIFE_STUB_KERNELS=MATRIX, RIFE_STUB_UNTRIED='')
    assert (status, told['kernels']) == (0, MATRIX) and 'checks' not in told
    assert attempt('matrix=crash', RIFE_STUB_DRIVER='none 2', seconds=30)[2]['kernels'] == PLAIN


# ------------------------------------------------------------------------------------------- a DSP beside the GPU (docs/hexagon.md)
HEXAGON = {'RIFE_STUB_DSP': 'Hexagon v81 1a2b3c4d'}
BOTH = f'{MATRIX} + {HEXAGON["RIFE_STUB_DSP"]}'


def results(checks):
    return [(kernels, result) for _, kernels, result, _, _ in checks()]


def test_the_dsp_is_checked_and_used(start):
    assert [start(**HEXAGON) for _ in range(2)] == [(BOTH, 1), (BOTH, 0)]


def test_a_dsp_that_does_not_start(start, checks):
    """The GPU computes alone, and the next film asks again: another program may have had it"""
    assert start('dsp=absent', **HEXAGON) == (MATRIX, 1)
    assert start('dsp=absent', **HEXAGON) == (MATRIX, 0)
    assert checks()[-1][1:3] == (BOTH, 'not started') and checks()[-1][4] == 'the "DSP" does not start'
    assert start(**HEXAGON) == (BOTH, 1)
    assert start('dsp=absent', **HEXAGON) == (MATRIX, 0)  # after a right picture too


@pytest.mark.parametrize('fault', ['wrong', 'error', 'crash'])
def test_the_gpu_alone_comes_before_the_plain_kernels(start, fault):
    first = start(f'dsp={fault}', **HEXAGON)
    assert first == (('', 1) if fault == 'crash' else (MATRIX, 2))
    assert start(f'dsp={fault}', **HEXAGON) == (MATRIX, 1 if fault == 'crash' else 0)
    assert start(**HEXAGON) == (MATRIX, 0)


def test_a_dsp_and_matrices_with_wrong_pictures(start):
    assert start('dsp=wrong matrix=wrong', **HEXAGON) == (PLAIN, 3)


def test_the_gpu_alone_does_not_answer_for_the_dsp(start):
    assert start() == (MATRIX, 1)
    assert start('dsp=wrong', **HEXAGON) == (MATRIX, 1)


def test_another_program_for_the_dsp_is_checked_again(start):
    start('dsp=wrong', **HEXAGON)
    assert start(RIFE_STUB_DSP='Hexagon v81 ffffffff') == (f'{MATRIX} + Hexagon v81 ffffffff', 1)


def test_a_model_that_the_dsp_does_not_compute(start, small_model):
    assert start('dsp=other', **HEXAGON) == (MATRIX, 2)
    assert start(model=small_model, **HEXAGON) == (MATRIX, 0)  # nor one without a picture to check it with


FILM = f"""
import os, sys, time
import numpy as np
sys.path[:0] = [{str(ROOT / 'python')!r}, {str(ROOT / 'tests')!r}]
from concurrent.futures import ThreadPoolExecutor
from rife.library import Library, Video, frame
model, cache, realtime = sys.argv[1:]
video = Video(64, 64, 8, 1, 1, 0)
net = Library({str(built('rife_stub_shared'))!r}).open(model, video, cache=cache, realtime=realtime == '1')
planes = [[np.full(s, 5 * n, video.dtype) for s in video.shapes()] for n in range(40)]
frames = [frame(p, n) for n, p in enumerate(planes)]
levels = []
def show(n):
    level = net.pick_level(1000, 1)
    levels.append(level)
    if level >= 0:
        out = net.interpolate(frames[n], frames[n + 1], 0.25, level)
        assert (out[0] == 5 * n).all()
    time.sleep(0.02)
print(net.kernels())
with ThreadPoolExecutor(3) as threads:
    list(threads.map(show, range(39)))
unready = levels.count(-1)
if 'RIFE_STUB_HOLD' in os.environ:
    os.remove(os.environ['RIFE_STUB_HOLD'])
show(38)
while levels[-1] < 0:  # a film that plays does not wait: it goes on until the GPU alone is there
    show(38)
print(net.kernels())
print(levels[0], unready, levels[-1])
"""


@pytest.fixture
def film(model, tmp_path):
    def film(realtime, faults='dsp=lost', **environment):
        env = {**os.environ, 'RIFE_STUB_KERNELS': MATRIX, 'RIFE_STUB_FAULTS': faults, 'RIFE_STUB_LOSE': '6'}
        command = [sys.executable, '-c', FILM, model, tmp_path / 'cache', str(int(realtime))]
        done = subprocess.run(
            command, capture_output=True, text=True, env=env | HEXAGON | environment, check=False, timeout=60
        )
        assert not done.returncode, done.stderr
        before, after, numbers = done.stdout.splitlines()
        return before, after, [float(n) for n in numbers.split()], done.stderr

    return film


@pytest.mark.parametrize('realtime', [True, False])
def test_a_film_goes_on_when_the_dsp_stops(film, checks, realtime):
    before, after, (first, _, last), said = film(realtime)
    assert (before, after, first, last) == (BOTH, MATRIX, 1, 1)
    assert said.count('the "DSP" is gone; the GPU goes on alone') == 1
    assert results(checks) == [(BOTH, 'lost'), (MATRIX, 'right')]


def test_a_film_does_not_wait_for_the_gpu_alone(film, tmp_path):
    """Its test picture is held back until the whole film has been shown, as it is: a call that waited for it would never return"""
    (tmp_path / 'hold').touch()
    _, after, (_, unready, last), _ = film(True, RIFE_STUB_LOSE='2', RIFE_STUB_HOLD=str(tmp_path / 'hold'))
    assert after == MATRIX and unready > 2 and last == 1


def test_a_film_when_the_gpu_alone_fails_too(film, start, checks):
    """The reason comes back as an error, not as a crash. Without `realtime` the film waits for it, else it may be over before"""
    with pytest.raises(AssertionError, match='computes wrong pictures'):
        film(False, 'dsp=lost matrix=wrong plain=wrong')


def test_a_dsp_that_stops_in_every_film_is_given_up(film, start, checks):
    assert [film(False)[0] for _ in range(4)] == [BOTH, BOTH, BOTH, MATRIX]
    assert results(checks).count((BOTH, 'lost')) == 3
    assert start(**HEXAGON) == (MATRIX, 0)


def test_the_program_tells_whether_the_dsp_is_used(model, tmp_path):
    program = built('rife_program_stub', program=True)

    def told(faults):
        env = {
            **os.environ,
            'XDG_CACHE_HOME': str(tmp_path),
            'LOCALAPPDATA': str(tmp_path),
            'RIFE_STUB_KERNELS': MATRIX,
        }
        env |= {'RIFE_STUB_FAULTS': faults, **HEXAGON}
        film = [program, 'device.benchmark', f'model={model}', 'width=64', 'height=64', 'seconds=0.1']
        used = json.loads(subprocess.run(film, capture_output=True, env=env, check=True).stdout)['kernels']
        described = subprocess.run([program, 'device.describe'], capture_output=True, env=env, check=True).stdout
        dsp = next(f for f in json.loads(described)['features'] if f['id'] == 'dsp')
        return used, dsp['use'], dsp.get('why')

    assert told('dsp=absent') == (MATRIX, 'not_used', 'the "DSP" does not start')
    assert told('') == (BOTH, 'used', None)


if __name__ == '__main__':
    write_model(sys.argv[1])
