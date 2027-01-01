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

LADDER = MATRIX, PLAIN, FP32 = 'matrix 16x16x16', 'plain', 'plain fp32'  # the fastest first
FAULTS = 'matrix', 'plain', 'fp32'  # their names in RIFE_STUB_FAULTS


def write_model(path):
    """The stand-in returns the nearer frame, so the first one is right for it. For players/mpv/test_filter.py this file is a program that writes one"""
    right = check.packed(check.frame(0))
    write(
        path,
        layers(random_state((32, 16), 2)),
        'checked',
        [4, 2],
        levels=[(0, 0), (0, 1)],
        check=right,
        check_levels=right,
        **ABOUT,
    )


@pytest.fixture(scope='module')
def model(tmp_path_factory):
    path = tmp_path_factory.mktemp('model') / 'checked.gguf'
    write_model(path)
    return path


OPEN = f"""
import sys
sys.path.insert(0, {str(ROOT / 'python')!r})
from rife.library import Error, Library, Video
model, cache, npu_wait = sys.argv[1:]
library = Library({str(built('rife_stub_shared'))!r})
try:
    print(library.open(model, Video(64, 64, 8, 1, 1, 0), cache=cache or None, npu_wait=npu_wait or None).kernels())
except Error as e:
    print('error', e.code, e)
"""


@pytest.fixture
def start(model, tmp_path):
    """Opens a film in a process of its own; returns its kernels or its error, and how many networks were opened for the check"""
    log = tmp_path / 'log'

    def start(faults='', cache=tmp_path / 'cache', model=model, wait=True, npu_wait='', **environment):
        log.write_text('')
        env = {**os.environ, 'RIFE_STUB_LOG': str(log), 'RIFE_STUB_KERNELS': MATRIX, 'RIFE_STUB_FAULTS': faults}
        command = [sys.executable, '-c', OPEN, model, cache, npu_wait]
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


def faults_of(steps, fault):
    """The first ones of the ladder all fail in this way"""
    return ' '.join(f'{name}={fault}' for name in FAULTS[:steps])


@pytest.mark.parametrize('failing', [1, 2])
@pytest.mark.parametrize(
    ('fault', 'why'), [('wrong', 'wrong picture'), ('error', 'the "GPU" is gone'), ('crash', 'two programs ended')]
)
def test_what_fails_makes_way_for_the_next(start, checks, capfd, fault, why, failing):
    """An error or a wrong picture at once, a crash when it comes again: somebody may have ended the program. Then it is remembered, and every start says why"""
    faults = faults_of(failing, fault)
    crashes = 2 * failing if fault == 'crash' else 0
    assert [start(faults) for _ in range(crashes)] == [('', 1)] * crashes
    for opened in (1 if crashes else failing + 1, 0):
        capfd.readouterr()
        assert start(faults) == (LADDER[failing], opened)
        said = capfd.readouterr().err
        assert said.count(f'"{LADDER[failing]}", which are slower than "{MATRIX}"') == 1 and why in said
    result = {'error': 'failed', 'crash': 'unfinished'}.get(fault, fault)
    times = 2 if crashes else 1
    assert results(checks) == [
        *[(k, result) for k in LADDER[:failing] for _ in range(times)],
        (LADDER[failing], 'right'),
    ]
    assert start() == (LADDER[failing], 0)
    assert start(RIFE_STUB_DRIVER='none 2') == (MATRIX, 1)


def test_wrong_with_all(start):
    for opened in (3, 0):
        said, count = start(faults_of(3, 'wrong'))
        assert said.startswith('error 5 ') and all(k in said for k in LADDER) and count == opened


def test_a_crash_with_all(start):
    faults = faults_of(3, 'crash')
    assert [start(faults) for _ in range(6)] == [('', 1)] * 6
    said, count = start(faults)
    assert said.startswith('error 5 ') and count == 0


def test_an_error_with_all_is_not_remembered(start):
    """Such as no memory left: another program had it"""
    assert start(faults_of(3, 'error'))[0].startswith('error 4 ')
    assert start() == (MATRIX, 1)


def test_a_crash_is_remembered_when_all_others_have_an_error(start):
    """These errors are forgotten, the crashes are not"""
    start('matrix=crash'), start('matrix=crash')
    assert start('matrix=crash plain=error fp32=error')[0].startswith('error 4 ')
    assert start() == (PLAIN, 1)


def test_a_check_that_was_interrupted_once_costs_nothing(start, checks):
    start('matrix=crash')
    assert start() == (MATRIX, 1)
    assert start() == (MATRIX, 0)
    assert [c[1:3] for c in checks()] == [(MATRIX, 'right')]


def test_crashes_count_for_every_model(start, tmp_path, small_model):
    start('matrix=crash'), start('matrix=crash')
    other = tmp_path / 'other.gguf'
    write(other, layers(random_state((32, 16), 2, 1)), 'other', [4, 2], check=check.packed(check.frame(0)) ^ 1, **ABOUT)  # fmt: skip
    assert start('matrix=crash', model=other) == (PLAIN, 1)
    assert start('matrix=crash', model=small_model) == (PLAIN, 0)  # without a picture


def test_another_driver_is_checked_again(start):
    start(faults_of(3, 'wrong'))
    adreno = 'Driver Build: 1, Date: 12/03/25\nCompiler Version:\t'  # it has lines
    assert [start(RIFE_STUB_DRIVER=adreno) for _ in range(2)] == [(MATRIX, 1), (MATRIX, 0)]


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
    ended = lambda cache: subprocess.run([sys.executable, '-c', code, model, tmp_path / cache, ''], env=env, check=True)
    ended('cache')
    assert start() == (MATRIX, 1)
    ended('other')
    process = start(cache=tmp_path / 'other', wait=False, RIFE_STUB_MS='3000')
    time.sleep(1.5)
    process.kill()
    process.communicate()
    start('matrix=crash', cache=tmp_path / 'other')  # the second one that did not end by itself
    assert start(cache=tmp_path / 'other') == (PLAIN, 1)


def test_without_a_folder_to_write_to(start, tmp_path):
    """Checked in every process, once"""
    (tmp_path / 'file').touch()
    for _ in range(2):
        assert start(cache=tmp_path / 'file/cache') == (MATRIX, 1)
    assert start('matrix=wrong', cache=tmp_path / 'file/cache') == (PLAIN, 2)


def test_a_model_without_a_picture(start, small_model):
    assert start('matrix=wrong', model=small_model) == (MATRIX, 0)


def in_program(folder, action, *values, faults='', **environment):
    """What the program says, and its lines for a person"""
    env = {**os.environ, 'XDG_CACHE_HOME': str(folder), 'LOCALAPPDATA': str(folder), 'RIFE_STUB_FAULTS': faults}
    command = [built('rife_program_stub', program=True), action, *values]
    done = subprocess.run(command, capture_output=True, text=True, env=env | environment, check=False)
    return json.loads(done.stdout), [line for line in done.stderr.splitlines() if 'the processor computes' in line]


def computed(model, folder, *values, **options):
    size = 'width=64', 'height=64', 'seconds=0.1'
    return in_program(folder, 'device.benchmark', f'model={model}', *size, *values, **options)


def test_the_program_tells_it(model, tmp_path):
    """device.describe, for a report; and the error of an action. A GPU that was asked for is not replaced"""
    gpu = {'faults': faults_of(3, 'wrong'), 'RIFE_STUB_KERNELS': MATRIX}
    assert 'checks' not in in_program(tmp_path, 'device.describe', **gpu)[0]
    said, lines = computed(model, tmp_path, 'device=0', **gpu)
    assert said['error']['code'] == 'wrong_picture' and not lines
    first, second, _ = in_program(tmp_path, 'device.describe', **gpu)[0]['checks']
    assert (first['model'], first['kernels'], first['result']) == ('checked 2026-12-22', MATRIX, 'wrong')
    assert first['db'] < 50 and second['kernels'] == PLAIN


def test_the_processor_replaces_a_gpu_with_wrong_pictures(model, tmp_path):
    said, lines = computed(model, tmp_path, faults='plain=wrong')
    assert (said['device'], said['processor'], said['check_db']) == ('stub processor', True, 99) and len(lines) == 1
    assert 'stub (none 1) computes wrong pictures' in lines[0] and lines[0].endswith('computes: stub processor')


def test_a_processor_with_wrong_pictures_is_an_error(model, tmp_path):
    said, _ = computed(model, tmp_path, faults='plain=wrong cpu=wrong')
    assert said['error']['code'] == 'wrong_picture' and 'stub processor' in said['error']['message']


def in_vapoursynth(model, folder, code, **environment):
    pytest.importorskip('vapoursynth')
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


@pytest.mark.parametrize('failing', [0, 1, 2])
@pytest.mark.parametrize('fault', ['wrong', 'error', 'crash'])
def test_the_program_checks_in_a_process_of_its_own(model, tmp_path, fault, failing):
    """Whatever happens there, the film goes on, one step lower"""
    gpu = {'faults': faults_of(failing, fault), 'RIFE_STUB_KERNELS': MATRIX}
    said, _ = computed(model, tmp_path, 'device=0', **gpu)
    assert said['kernels'] == LADDER[failing]
    told = in_program(tmp_path, 'device.describe', **gpu)[0]
    assert told['kernels'] == LADDER[failing]
    assert len(told['checks']) == 1 + failing * (2 if fault == 'crash' else 1)
    assert told['features'][0]['use'] == ('not_used' if failing else 'used')


def test_a_driver_that_hangs(model, tmp_path):
    """`device.try` ends all the same. After the second time come the next kernels"""
    env = {**os.environ, 'XDG_CACHE_HOME': str(tmp_path), 'LOCALAPPDATA': str(tmp_path)}
    env |= {'RIFE_STUB_FAULTS': 'matrix=hang', 'RIFE_STUB_KERNELS': MATRIX}
    command = [built('rife_program_stub', program=True), 'device.try', f'model={model}', 'device=0', 'seconds=1']
    for status in (1, 1, 0):
        assert subprocess.run(command, env=env, capture_output=True, timeout=20, check=False).returncode == status
    assert computed(model, tmp_path, 'device=0', faults='matrix=hang', RIFE_STUB_KERNELS=MATRIX)[0]['kernels'] == PLAIN


def test_how_far_the_other_process_is(model, tmp_path):
    env = {**os.environ, 'XDG_CACHE_HOME': str(tmp_path), 'LOCALAPPDATA': str(tmp_path)}
    env |= {'RIFE_STUB_KERNELS': MATRIX, 'RIFE_STUB_MS': '1000'}
    command = [built('rife_program_stub', program=True), 'device.presets', f'model={model}', 'device=0', '--progress']
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env) as process:
        assert any('"test_picture"' in line for line in process.stderr)
        process.kill()


@pytest.mark.parametrize(('kernels', 'taken'), [(MATRIX, PLAIN), (PLAIN, PLAIN)])
def test_a_film_does_not_wait_for_a_program_that_hangs(start, tmp_path, kernels, taken):
    """It takes the next kernels this time, and what the other one has begun gets its second try later. Without next ones that is now"""
    gpu = {'RIFE_STUB_KERNELS': kernels}
    hangs = start('matrix=hang plain=hang', wait=False, **gpu)
    try:
        for _ in range(1000):
            if any('begun' in p.read_text() for p in (tmp_path / 'cache').glob('checks-*')):
                break
            time.sleep(0.01)
        assert start('matrix=hang', **gpu)[0] == taken
    finally:
        hangs.kill()
        hangs.wait()
    assert start(**gpu) == (kernels, 0 if kernels == taken else 1)


# ------------------------------------------------------------------------------------------- a DSP beside the GPU (docs/hexagon.md)
HEXAGON = {'RIFE_STUB_DSP': 'Hexagon v81 1a2b3c4d'}
BOTH = f'{MATRIX} + {HEXAGON["RIFE_STUB_DSP"]}'


def results(checks):
    return [(kernels, result) for _, kernels, result, _, _ in checks()]


def test_each_dsp_wait_is_checked_once(start):
    assert start(**HEXAGON) == (BOTH, 1)
    assert start(npu_wait='event', **HEXAGON) == (BOTH, 0)
    assert [start(npu_wait='semaphore', **HEXAGON) for _ in range(2)] == [
        (BOTH + ' semaphore', 1),
        (BOTH + ' semaphore', 0),
    ]
    assert start(**HEXAGON) == (BOTH, 0)


def test_the_program_checks_a_different_wait_in_its_own_process(model, tmp_path):
    gpu = {'RIFE_STUB_KERNELS': MATRIX, **HEXAGON}
    assert in_program(tmp_path, 'device.try', f'model={model}', **gpu)[0]['ok']
    said, _ = computed(model, tmp_path, 'npu_wait=semaphore', faults='dsp=crash matrix=wrong', **gpu)
    assert said['kernels'] == PLAIN


def test_unknown_npu_wait_is_refused_before_the_check(start):
    said, opened = start(npu_wait='unknown', **HEXAGON)
    assert said.startswith('error 1 ') and 'npu_wait' in said and opened == 0


def test_missing_timeline_does_not_silently_select_gpu_only(start, checks):
    said, _ = start('dsp=no_timeline', npu_wait='semaphore', **HEXAGON)
    assert said.startswith('error 1 ') and 'timeline' in said
    assert not checks()
    assert start('dsp=no_timeline', npu_wait='event', **HEXAGON) == (BOTH, 1)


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
    if fault == 'crash':
        start(f'dsp={fault}', **HEXAGON)
    assert start(f'dsp={fault}', **HEXAGON) == (MATRIX, 1 if fault == 'crash' else 0)
    assert start(**HEXAGON) == (MATRIX, 0)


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
import sys
import numpy as np
sys.path[:0] = [{str(ROOT / 'python')!r}, {str(ROOT / 'tests')!r}]
from concurrent.futures import ThreadPoolExecutor
from rife.library import Library, Video, frame
model, cache, realtime, npu_wait = sys.argv[1:]
video = Video(64, 64, 8, 1, 1, 0)
net = Library({str(built('rife_stub_shared'))!r}).open(model, video, cache=cache, realtime=realtime == '1', npu_wait=npu_wait or None)
planes = [[np.full(s, 5 * n, video.dtype) for s in video.shapes()] for n in range(40)]
frames = [frame(p, n) for n, p in enumerate(planes)]
levels = []
def show(n):
    level = net.pick_level(1000, 1)
    levels.append(level)
    if level >= 0:
        out = net.interpolate(frames[n], frames[n + 1], 0.25, level)
        assert all((plane == 5 * n).all() for plane in out)
before = net.kernels()
print(before)
with ThreadPoolExecutor(3) as threads:
    list(threads.map(show, range(39)))
unready = levels.count(-1)
show(38)
if before.startswith({BOTH!r}) and net.kernels() == {MATRIX!r}:
    assert any(result == 'lost' and detail for _, _, result, _, detail in net.library.checks(0, cache))
print(net.kernels())
print(levels[0], unready, levels[-1])
"""


@pytest.fixture
def film(model, tmp_path):
    def film(realtime, faults='dsp=lost', npu_wait='', **environment):
        log = tmp_path / 'frames.log'
        log.write_text('')
        env = {
            **os.environ,
            'RIFE_STUB_KERNELS': MATRIX,
            'RIFE_STUB_FAULTS': faults,
            'RIFE_STUB_LOSE': '6',
            'RIFE_STUB_LOG': str(log),
        }
        command = [sys.executable, '-c', FILM, model, tmp_path / 'cache', str(int(realtime)), npu_wait]
        done = subprocess.run(
            command, capture_output=True, text=True, env=env | HEXAGON | environment, check=False, timeout=60
        )
        assert not done.returncode, done.stderr
        if npu_wait:  # Both the opening check and the film must use the chosen wait.
            assert log.read_text().count(f'npu_wait {npu_wait}\n') == 2
        assert 'pass ' not in log.read_text(), 'the failed interpolation must run again on the GPU'
        before, after, numbers = done.stdout.splitlines()
        return before, after, [float(n) for n in numbers.split()], done.stderr

    return film


@pytest.mark.parametrize('realtime', [True, False])
@pytest.mark.parametrize('fault', ['lost', 'timeout', 'remote_crash'])
@pytest.mark.parametrize('npu_wait', ['event', 'semaphore'])
def test_a_film_goes_on_when_the_dsp_stops(film, checks, realtime, fault, npu_wait):
    before, after, (first, _, last), said = film(realtime, f'dsp={fault}', npu_wait)
    expected = BOTH if npu_wait == 'event' else BOTH + ' semaphore'
    assert (before, after, first, last) == (expected, MATRIX, 1, 1)
    assert results(checks) == [(expected, 'lost'), (MATRIX, 'right')]
    reason = checks()[0][4]
    assert reason and said.count(reason + '; the GPU goes on alone') == 1


@pytest.mark.parametrize(
    'fault', ['program', 'permission', 'absent', 'other', 'matrix', 'wrong', 'timeout', 'remote_crash']
)
def test_dsp_rejection_returns_gpu_frames(film, fault):
    before, after, _, _ = film(True, f'dsp={fault}', RIFE_STUB_LOSE='')
    assert before == after == MATRIX


def test_lost_dsp_reason_is_readable_without_a_writable_cache(film, tmp_path):
    (tmp_path / 'cache').touch()
    _, after, _, said = film(True)
    assert after == MATRIX and 'the "DSP" is gone' in said


def test_a_film_when_the_gpu_alone_fails_too(film, start, checks):
    """The caller receives the failure of the GPU retry."""
    with pytest.raises(AssertionError, match='computes wrong pictures'):
        film(False, 'dsp=lost ' + faults_of(3, 'wrong'))


def test_a_dsp_that_stops_in_every_film_is_given_up(film, start, checks):
    assert [film(False)[0] for _ in range(4)] == [BOTH, BOTH, BOTH, MATRIX]
    assert results(checks).count((BOTH, 'lost')) == 3
    assert start(**HEXAGON) == (MATRIX, 0)


def test_the_program_tells_why_the_dsp_is_not_used(model, tmp_path):
    gpu = {'faults': 'dsp=absent', 'RIFE_STUB_KERNELS': MATRIX, **HEXAGON}
    assert computed(model, tmp_path, **gpu)[0]['kernels'] == MATRIX
    features = in_program(tmp_path, 'device.describe', **gpu)[0]['features']
    dsp = next(f for f in features if f['id'] == 'dsp')
    assert (dsp['use'], dsp['why']) == ('not_used', 'the "DSP" does not start')


if __name__ == '__main__':
    write_model(sys.argv[1])


@pytest.mark.parametrize('npu_wait', ['event', 'semaphore'])
def test_no_room_for_the_dsp_requires_a_checked_gpu(start, npu_wait):
    assert start('dsp=small matrix=wrong', npu_wait=npu_wait, **HEXAGON) == (PLAIN, 3)


@pytest.mark.parametrize('route', ['mixed', 'staged'])
def test_a_level_that_needs_the_gpu_alone(film, checks, route):
    """The DSP can start before the GPU-only check. A larger level or a speed comparison needs a checked GPU."""
    before, after, _, _ = film(False, f'dsp={route} matrix=first')
    assert (before, after) == (BOTH, PLAIN)
    assert results(checks) == [(BOTH, 'right'), (MATRIX, 'wrong'), (PLAIN, 'right')]


def test_another_exit_is_checked_even_after_takeover(start, film, checks):
    assert start('matrix=first') == (PLAIN, 2)
    assert film(False, 'dsp=lost matrix=first')[1] == PLAIN
    assert (MATRIX, 'wrong') in results(checks)


def test_options_from_0_2_3_end_after_backend(model, tmp_path):
    """The word following the old struct belongs to the caller, even when it looks like an invalid wait."""
    import ctypes as c

    from rife.library import Options, Video

    lib = Library(built('rife_stub_shared')).lib
    video = Video(64, 64, 8, 1, 1, 0)
    options = Options(model=bytes(model), cache=bytes(tmp_path), npu_wait=b'poison')
    handle = lib.rife_open(c.byref(options), c.byref(video))
    assert handle, lib.rife_error()
    lib.rife_close(c.c_void_p(handle))
    assert lib.rife_try_kernels(c.byref(options)) == 0
    assert not lib.rife_open_sized(c.byref(options), Options.npu_wait.offset - 1, c.byref(video))
    assert b'size' in lib.rife_error()
