"""The short form of the command line, and picture files. Names, times, lines and exit status are those of rife-ncnn-vulkan: RIFE_NCNN names its released program
(20221029, with its models beside it), which then gets the same folder. The stand-in for the network shows the nearer of the two pictures."""

import json
import os
import re
import subprocess
from fractions import Fraction

import numpy as np
import pytest
from conftest import ABOUT, LAVAPIPE, random_state, run
from convert import layers
from convert import write as write_model
from test_program import FFMPEG, ffprobe, program, pytestmark  # noqa: F401

W, H, N = 160, 90, 5
NAMES = [f'f_{i + 1:03}.png' for i in range(N)]


def picture(i):
    """Stripes that move by 3 pixels, [H, W, 3]"""
    y, x = np.mgrid[:H, :W]
    colours = [100 + 60 * np.sin((x - 3 * i) / 9 + c) * np.cos(y / 7) for c in range(3)]
    return np.stack(colours, -1).round().astype(np.uint8)


def write(path, pictures):
    command = [FFMPEG, '-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', f'{W}x{H}', '-i', '-', path]
    subprocess.run(command, input=np.stack(pictures).tobytes(), check=True)


def read(path):
    raw = run(FFMPEG, '-v', 'error', '-i', path, '-pix_fmt', 'rgb24', '-f', 'rawvideo', '-')
    return np.frombuffer(raw, np.uint8).reshape(H, W, 3).astype(int)


@pytest.fixture
def folder(tmp_path):
    (tmp_path / 'in').mkdir()
    write(tmp_path / 'in/f_%03d.png', [picture(i) for i in range(N)])
    (tmp_path / 'in/notes.txt').write_text('no picture')
    return tmp_path


@pytest.fixture
def rife(program, folder, monkeypatch):  # noqa: F811
    monkeypatch.setenv('RIFE_FFMPEG', FFMPEG)

    def call(*arguments, status=0, program=program):
        r = subprocess.run([program, *map(str, arguments)], capture_output=True, cwd=folder, check=False)
        assert r.returncode == status, r.stderr.decode()
        return r.stderr.decode().replace('\r\n', '\n').splitlines()

    return call


def plan(count):
    """What rife-ncnn-vulkan computes for `count` files out of N: the first of the two pictures, and the time"""
    for i in range(count):
        at = np.float32(i * (N / count))
        first = int(at)
        yield (N - 2, 1.0) if first >= N - 1 else (first, float(at - np.float32(first)))


@pytest.mark.parametrize(
    'options, count, name',
    [([], 10, '%08d.png'), (['-n', 7, '-f', '%04d.jpg'], 7, '%04d.jpg'), (['-n3', '-vf', 'webp'], 3, '%08d.webp')],
)
def test_a_folder(rife, folder, options, count, name):
    lines = rife('-v', '-i', 'in', '-o', 'out/', *options)
    files = [name % (i + 1) for i in range(count)]
    times = list(plan(count))
    assert lines == [
        f'in/{NAMES[first]} in/{NAMES[first + 1]} {t:.6f} -> out//{file} done'
        for (first, t), file in zip(times, files, strict=True)
    ]
    assert sorted(p.name for p in (folder / 'out').iterdir()) == files
    for (first, t), file in zip(times, files, strict=True):
        error = abs(read(folder / 'out' / file) - picture(first + (t >= 0.5)))
        assert error.max() <= (0 if not name.endswith('jpg') else 12), file


def test_two_pictures(rife, folder):
    assert rife('-v', '-0', 'in/f_001.png', '-1', 'in/f_002.png', '-o', 'ü.webp', '-s', 0.7) == [
        'in/f_001.png in/f_002.png 0.700000 -> ü.webp done'
    ]
    assert (read(folder / 'ü.webp') == picture(1)).all()
    rife('-0', 'ü.webp', '-1', 'in/f_003.png', '-o', 'small.webp', '-q', 30, '-s', 0.2)
    assert (folder / 'small.webp').stat().st_size < (folder / 'ü.webp').stat().st_size / 2
    assert 0 < abs(read(folder / 'small.webp') - picture(1)).mean() < 6


def test_pictures_of_two_scenes_are_not_mixed_in_a_folder(rife, folder):
    write(folder / 'in/f_002.png', [np.random.default_rng(0).integers(0, 255, (H, W, 3), np.uint8)])
    rife(
        '-i', 'in', '-o', 'out', '-n', 20
    )  # t = 0, 0.25, ...: the stand-in alone would show the second one from 0.5 on
    assert all((read(folder / f'out/{i:08}.png') == picture(0)).all() for i in (1, 2, 3, 4))
    assert (read(folder / 'out/00000009.png') == picture(2)).all()


REFUSED = {
    'nothing': [],
    'help': ['-h'],
    'no output': ['-i', 'in'],
    'unknown letter': ['-i', 'in', '-o', 'out', '-Q'],
    'time': ['-0', 'in/f_001.png', '-1', 'in/f_002.png', '-o', 'out/a.png', '-s', 1],
    'end of the output': ['-0', 'in/f_001.png', '-1', 'in/f_002.png', '-o', 'out/a.bmp'],
    'names': ['-i', 'in', '-o', 'out', '-f', 'bmp'],
    'count': ['-i', 'in', '-o', 'out', '-n', -3],
    'gpu': ['-i', 'in', '-o', 'out', '-g', 99],
    'empty value': ['-i', 'in', '-o', ''],
}


@pytest.mark.parametrize('arguments', REFUSED.values(), ids=REFUSED)
def test_refused(rife, folder, arguments):
    (folder / 'out').mkdir()
    assert rife(*arguments, status=255)
    assert not list((folder / 'out').iterdir())


def test_never_over_its_own_source(rife, folder):
    write(folder / 'clip.mkv', [picture(i) for i in range(N)])
    before = {p: p.read_bytes() for p in folder.rglob('*') if p.is_file()}
    for arguments in (
        ('-i', 'clip.mkv', '-o', '../' + folder.name + '/clip.mkv'),
        ('-i', 'in', '-o', 'in/'),
        ('-0', 'in/f_001.png', '-1', 'in/f_002.png', '-o', 'in/f_002.png'),
    ):
        assert 'itself' in rife(*arguments, status=255)[0]
    assert before == {p: p.read_bytes() for p in folder.rglob('*') if p.is_file()}


def test_a_video_needs_an_ending(rife, folder):
    write(folder / 'clip.mkv', [picture(i) for i in range(N)])
    assert '.mp4' in rife('-i', 'clip.mkv', '-o', 'out', status=255)[0]


def test_help_and_version(program):  # noqa: F811
    def said(option):
        return subprocess.run([program, option], capture_output=True, text=True, check=True).stdout

    assert 'rife -i clip.mp4 -o out.mp4' in said('--help') and re.fullmatch(r'rife \d+\.\d+\.\d+\n', said('--version'))


def test_what_only_the_other_program_can_do(rife, folder):
    assert 'rife-4.25-lite-enhanced' in rife('-i', 'in', '-o', 'a', '-m', 'models/rife-v4.6/')[0]
    assert rife('-i', 'in', '-o', 'b', '-m', 'models/rife-v4.25-lite', '-j', '1:2,2:2') == []
    # -u asks for 1080 lines and all 5 blocks of the released models
    five = folder / 'five.gguf'
    write_model(five, layers(random_state((32, 16, 16, 16, 16), 2)), 'five', [16, 8, 4, 2, 1], levels=[(0, 4)], **ABOUT)
    assert rife('-i', 'in', '-o', 'u', '-m', five, '-u') == []
    assert len(rife('-i', 'in', '-o', 'c', '-xz', '-g', '0,1')) == 2


def test_an_empty_argument_is_skipped(rife, folder):
    """REAL-Video-Enhancer 1.x passes one in the place of -u when that is off"""
    rife('-i', 'in', '-o', 'out', '', '-n', 6, '')
    assert len(list((folder / 'out').iterdir())) == 6


def test_a_video(rife, folder):
    write(folder / 'in/f_006.png', [picture(9)])
    run(FFMPEG, '-v', 'error', '-framerate', 24, '-i', folder / 'in/f_%03d.png', '-pix_fmt', 'yuv420p', folder / 'clip.mkv')  # fmt: skip

    def frames(*options):
        assert rife('-i', 'clip.mkv', '-o', 'out.mkv', *options) == []
        (video,) = ffprobe(folder / 'out.mkv', 'stream=nb_read_packets,avg_frame_rate', '-count_packets')['streams']
        return int(video['nb_read_packets']), Fraction(video['avg_frame_rate'])

    assert frames() == (12, 48)
    assert frames('-r', 60) == (15, 60)
    assert frames('-n', 16) == (16, 64)
    assert rife('-i', 'clip.mkv', '-o', 'out.mkv', '-r', 24, status=255)
    assert rife('-i', 'none.mkv', '-o', 'out.mkv', status=255)


def test_the_actions_behind_it(program, folder):  # noqa: F811
    def call(action, *options, **values):
        given = [f'{k}={v}' for k, v in values.items()]
        r = subprocess.run([program, action, *given, *options], capture_output=True, cwd=folder, check=False)
        result = json.loads(r.stdout)
        return result if result['ok'] else result['error']['code']

    plan = {'ok': True, 'output': 'out', 'frames': 2 * N}
    assert call('images.interpolate', '--dry-run', input='in', output='out') == plan
    assert not (folder / 'out').exists()
    assert call('images.interpolate', input='in', output='out', count=6)['frames'] == 6
    assert call('images.interpolate', input='in', output='out') == 'output_exists'
    assert call('images.interpolate', input='none', output='new') == 'input_missing'
    assert call('images.interpolate', input='in', output='new', names='%s%n.png') == 'bad_argument'
    two = {'first': 'in/f_001.png', 'second': 'in/f_002.png'}
    assert call('images.between', **two, output='a.png') == {'ok': True, 'output': 'a.png'}
    assert call('images.between', **two, output='a.png') == 'output_exists'
    (folder / 'in/f_002.png').write_bytes((folder / 'in/f_001.png').read_bytes()[:3000])
    assert call('images.between', **two, output='b.png') == 'input_unreadable'
    run(FFMPEG, '-v', 'error', '-f', 'lavfi', '-i', 'color=s=64x64', '-frames:v', 1, '-y', folder / 'in/f_002.png')
    assert call('images.between', **two, output='b.png') == 'input_unreadable'


@pytest.mark.skipif(not (os.environ.get('RIFE_NCNN') and LAVAPIPE), reason='needs RIFE_NCNN and lavapipe')
def test_against_the_released_program(rife, folder):
    theirs = os.environ['RIFE_NCNN']
    (folder / 'in/notes.txt').unlink()  # it would crash there

    def both(*arguments, status=0):
        seen = []
        for name, options in (('ours', {}), ('theirs', {'program': theirs})):
            (folder / 'out').mkdir()
            lines = rife(*arguments, '-m', 'rife-v4.6', status=status, **options)
            files = sorted(p.name for p in (folder / 'out').iterdir())
            seen.append((sorted(x for x in lines if x.endswith(' done')), files))
            (folder / 'out').rename(folder / f'{name} {len(list(folder.iterdir()))}')
        assert seen[0] == seen[1]
        return seen[0]

    assert len(both('-v', '-i', 'in', '-o', 'out')[0]) == 2 * N
    for count in (1, 3, 4, 7, 12, 13, 31):
        assert len(both('-v', '-i', 'in/', '-o', 'out', '-n', count, '-f', 'jpg')[1]) == count
    both('-v', '-i', 'in', '-o', 'out/', '-n', 6, '-f', 'a%03d.webp', '-j', '4:4:4')
    both('-v', '-0', 'in/f_001.png', '-1', 'in/f_002.png', '-o', 'out/x.png', '-s', 0.3)
    both('-0', 'in/f_001.png', '-1', 'in/f_002.png', '-o', 'out/x.jpg', '-u')
    for arguments in REFUSED.values():
        both(*arguments, status=255)
