"""The program `rife` on real files, with a stand-in for the network: its frames are the nearer of the two source frames. The brightness of a test frame is
its number, so what comes out of the decoder says which source frame was used."""

import json
import os
import re
import shutil
import subprocess
import time
from pathlib import Path

import check
import numpy as np
import pytest
from conftest import ABOUT, ROOT, built, random_state, run
from convert import layers, write

FFMPEG = os.environ.get('RIFE_FFMPEG') or shutil.which('ffmpeg')
pytestmark = pytest.mark.skipif(not FFMPEG, reason='needs ffmpeg')
W, H = 160, 90
NUMBERED = f"nullsrc=s={W}x{H}:r={{rate}},format=yuv444p,geq=lum='60+N+40*sin(X/9)*cos(Y/7)':cb=128:cr=128"


@pytest.fixture(scope='module')
def program(tmp_path_factory, small_model):
    folder = tmp_path_factory.mktemp('program')
    (folder / 'models').mkdir()
    shutil.copy(small_model, folder / 'models/rife-4.25.lite-exits.gguf')
    return Path(shutil.copy(built('rife_program_stub', program=True), folder))


@pytest.fixture(scope='module')
def clips(tmp_path_factory):
    folder = tmp_path_factory.mktemp('clips')
    (folder / 'text.srt').write_text('1\n00:00:01,000 --> 00:00:02,000\nhello\n')
    lossless = ['-c:v', 'libx264', '-qp', 0, '-preset', 'ultrafast', '-g', 24, '-bf', 0]

    def make(name, source, *options):
        run(FFMPEG, '-v', 'error', '-f', 'lavfi', '-i', source, '-f', 'lavfi', '-i', 'sine=duration=3', '-i', folder / 'text.srt', '-map', 0, '-map', 1, '-map', 2,
            '-t', 3, *lossless, *options, folder / name)  # fmt: skip

    hdr = ',setparams=range=tv:colorspace=bt2020nc:color_primaries=bt2020:color_trc=smpte2084'
    make('film.mkv', NUMBERED.format(rate='24000/1001'), '-pix_fmt', 'yuv420p')
    make('film ü.mp4', NUMBERED.format(rate='24000/1001'), '-pix_fmt', 'yuv420p', '-c:s', 'mov_text')
    make('hdr.mkv', NUMBERED.format(rate='24') + hdr, '-pix_fmt', 'yuv420p10le')
    make(
        'varying.mkv',
        NUMBERED.format(rate='30') + ",select='gt(t,1.5)+mod(n,5)'",
        '-pix_fmt',
        'yuv420p',
        '-fps_mode',
        'vfr',
    )
    return folder


@pytest.fixture
def rife(program, tmp_path, monkeypatch):
    monkeypatch.setenv('RIFE_STUB_LOG', str(tmp_path / 'log'))
    monkeypatch.setenv('RIFE_FFMPEG', FFMPEG)

    def call(action, *options, status=0, **values):
        r = subprocess.run(
            [program, action, *(f'{k}={v}' for k, v in values.items()), *options], capture_output=True, check=False
        )
        result = json.loads(r.stdout)
        assert r.returncode == status, result
        assert result['ok'] == (status == 0)
        return result if status == 0 else result['error']

    return call


def number_of(pictures):
    """Number of the source frame from the brightness of full-range pictures [n, H, W]."""
    return pictures.mean((1, 2)) / 255 * 219 + 16 - 59.6


def shown(path, *options):
    """Numbers of the source frames that a file shows, and its frames' times."""
    r = subprocess.run([str(c) for c in (FFMPEG, '-hide_banner', '-i', path, '-vf', 'showinfo', '-fps_mode', 'passthrough', '-pix_fmt', 'gray', *options, '-f', 'rawvideo', '-')], capture_output=True, check=True)  # fmt: skip
    frames = np.frombuffer(r.stdout, np.uint8).reshape(-1, H, W)
    return number_of(frames), [float(t) for t in re.findall(rb'pts_time:([\d.]+)', r.stderr)]


def describe(path):
    entries = 'stream=codec_name,codec_type,pix_fmt,color_range,color_space,color_primaries,color_transfer,duration:format=duration'
    probe = Path(FFMPEG).with_name(Path(FFMPEG).name.replace('ffmpeg', 'ffprobe'))
    probe = probe if probe.exists() else shutil.which('ffprobe')
    d = json.loads(run(probe, '-v', 'error', '-of', 'json', '-show_entries', entries, path))
    return {s['codec_type']: s for s in d['streams']}, float(d['format']['duration'])


@pytest.mark.parametrize(
    'clip, fps, rate',
    [('film.mkv', '60', 60), ('film ü.mp4', '2x', 48000 / 1001), ('varying.mkv', '60', 60), ('hdr.mkv', '60', 60)],
)
def test_every_output_frame_shows_its_time(rife, clips, tmp_path, clip, fps, rate):
    numbers, times = shown(clips / clip)
    result = rife('video.interpolate', input=clips / clip, output=tmp_path / f'out{Path(clip).suffix}', fps=fps)
    made, made_times = shown(result['output'])
    assert result['frames'] == len(made)
    assert made_times == pytest.approx([n / rate for n in range(len(made))], abs=2e-3)
    for number, t in zip(made, made_times, strict=True):
        distance = np.abs(np.array(times) - times[0] - t)
        nearest = numbers[np.flatnonzero(distance < distance.min() + 2e-3)]  # two in the middle between frames
        assert np.abs(nearest - number).min() < 0.7, t
    streams, duration = describe(result['output'])
    source, source_duration = describe(clips / clip)
    assert streams.keys() == source.keys() == {'video', 'audio', 'subtitle'}
    assert streams['audio']['codec_name'] == source['audio']['codec_name']
    for key in ('codec_name', 'pix_fmt', 'color_range', 'color_space', 'color_primaries', 'color_transfer'):
        assert streams['video'].get(key) == source['video'].get(key), key
    assert duration == pytest.approx(source_duration, abs=0.05)


@pytest.mark.parametrize('clip, bits, white', [('film.mkv', 8, 235), ('hdr.mkv', 10, 572)])  # 203 cd/m2, BT.2408
def test_a_comparison_has_the_film_in_its_right_half(rife, clips, tmp_path, clip, bits, white):
    def luma(path):
        format = 'gray' if bits == 8 else 'gray10le'
        raw = run(
            FFMPEG,
            '-v',
            'error',
            '-i',
            path,
            '-fps_mode',
            'passthrough',
            '-vf',
            'extractplanes=y',
            '-pix_fmt',
            format,
            '-f',
            'rawvideo',
            '-',
        )
        return np.frombuffer(raw, 'u1' if bits == 8 else '<u2').reshape(-1, H, W).astype(float)

    film = luma(clips / clip)
    result = rife('video.compare', input=clips / clip, output=tmp_path / 'out.mkv')
    made = luma(result['output'])
    assert len(made) == result['frames'] and result['fps'] == 60
    middle, step = W // 2, 2 ** (bits - 8)
    numbers = {}
    for name, half in (('left', np.s_[:, :, : middle - 8]), ('right', np.s_[:, :, middle + 8 :])):
        numbers[name] = (made[half].mean((1, 2)) - film[0][half[1:]].mean()) / step
    source = np.arange(len(made)) / 60 * (24 if bits == 10 else 24000 / 1001)
    # Not the last frames: they stand still, and the encoder leaves a change of one step out
    np.testing.assert_allclose(numbers['right'][:-3], np.floor(source + 1e-3)[:-3], atol=0.6)
    assert (numbers['left'] - numbers['right'] > 0.6).sum() > 40  # the stand-in shows the nearer frame
    line = made[:, :, middle : middle + 2]
    assert abs(line.mean() - white) < 12 * step and line.std() < 12 * step


def spans(path):
    """First and last time of picture and sound, from the packets, with the length of the last one"""
    probe = (
        str(FFMPEG).replace('ffmpeg', 'ffprobe')
        if Path(str(FFMPEG).replace('ffmpeg', 'ffprobe')).exists()
        else 'ffprobe'
    )
    out = {}
    for kind in 'va':
        lines = (
            run(
                probe,
                '-v',
                'error',
                '-select_streams',
                kind,
                '-show_entries',
                'packet=pts_time,duration_time',
                '-of',
                'csv=p=0',
                path,
            )
            .decode()
            .split()
        )
        packets = sorted(
            (float(t), float(d) if d not in ('', 'N/A') else 0) for t, d, *_ in (line.split(',') for line in lines)
        )
        out[kind] = packets[0][0], sum(packets[-1])
    return out


@pytest.mark.parametrize('late', ['picture', 'sound'])
@pytest.mark.parametrize('end', ['mkv', 'mp4'])
def test_picture_and_sound_keep_their_distance(rife, tmp_path, late, end):
    """Streams that do not start at 0 nor together: a recording that was cut out of a longer one"""
    offsets = ['-itsoffset', '0.7'] if late == 'picture' else [], ['-itsoffset', '0.7'] if late == 'sound' else []
    clip = tmp_path / f'clip.{end}'
    run(FFMPEG, '-v', 'error', *offsets[0], '-f', 'lavfi', '-i', NUMBERED.format(rate='24000/1001'), *offsets[1], '-f', 'lavfi', '-i', 'sine', '-t', 4, '-c:v', 'libx264',
        '-preset', 'ultrafast', '-bf', 0, '-output_ts_offset', 5, '-movflags', '+use_metadata_tags', clip)  # fmt: skip
    distance = lambda s: s['v'][0] - s['a'][0]
    before = spans(clip)
    if abs(distance(before)) < 0.1:
        pytest.skip('this ffmpeg starts the picture and the sound of an mp4 together (6.1 does)')
    assert abs(distance(before)) == pytest.approx(0.7, abs=0.06)
    after = spans(rife('video.interpolate', input=clip, output=tmp_path / f'out.{end}')['output'])
    assert distance(after) == pytest.approx(distance(before), abs=1 / 119)  # the grid of the new frames
    assert after['v'][1] - after['a'][1] == pytest.approx(before['v'][1] - before['a'][1], abs=1 / 23)


def test_slow_motion(rife, clips, tmp_path):
    result = rife('video.slow_motion', input=clips / 'film.mkv', output=tmp_path / 'slow.mkv', slowdown=4)
    assert result['duration_s'] == pytest.approx(12, abs=0.1) and result['fps'] == pytest.approx(23.976, abs=1e-3)
    numbers, _ = shown(result['output'])
    assert numbers == pytest.approx(np.arange(len(numbers)) / 4, abs=1.2)
    streams, duration = describe(result['output'])
    assert duration == pytest.approx(12, abs=0.1) and streams.keys() == {'video', 'audio'}
    assert describe(
        rife('video.slow_motion', input=clips / 'film.mkv', output=tmp_path / 'silent.mkv', sound='none')['output']
    )[0].keys() == {'video'}


def test_compress(rife, clips, tmp_path):
    before = rife('video.probe', input=clips / 'film.mkv')
    small = rife('video.compress', input=clips / 'film.mkv', output=tmp_path / 'a.mkv', codec='hevc', quality='low')
    assert (
        small['size_mb'] < before['size_mb'] / 4
        and abs(small['frames'] - before['frames']) <= 1
        and small['codec'] == 'hevc'
    )
    assert rife('video.compress', input=clips / 'film.mkv', output=tmp_path / 'b.mkv', size_mb=0.1)['size_mb'] <= 0.1


def test_cut(rife, clips, tmp_path):
    """There is a key frame every 24 frames."""
    copied = rife('video.cut', input=clips / 'film.mkv', output=tmp_path / 'a.mkv', start_s=1.001, end_s=2.5)
    assert copied['encoded_s'] == 0 and copied['key_frame_s'] == pytest.approx(1.001, abs=0.01)
    assert shown(copied['output'])[0][0] == pytest.approx(24, abs=0.5)
    encoded = rife('video.cut', input=clips / 'film.mkv', output=tmp_path / 'b.mkv', start_s=1.5, end_s=2.5)
    assert encoded['encoded_s'] == pytest.approx(1) and encoded['key_frame_s'] == pytest.approx(1.001, abs=0.01)
    numbers, times = shown(encoded['output'])
    assert numbers[0] == pytest.approx(36, abs=0.7) and len(numbers) == 24 and times[0] < 0.05


def test_frames(rife, clips, program, tmp_path):
    """Picture n is the one that a player shows at start_s + n / fps."""
    r = subprocess.run([program, 'video.frames', f'input={clips / "film.mkv"}', 'output=-', 'start_s=1.02', 'fps=60', f'width={W}', f'height={H}'], capture_output=True, check=True)  # fmt: skip
    pictures = np.frombuffer(r.stdout, np.uint8).reshape(-1, H, W, 4)
    # Before ffmpeg 7 the times of a file include the lead-in of its sound, 6 ms here
    at = (1.02 + np.arange(100) / 60)[:, None] + (-0.008, 0, 0.004)
    distance = np.floor(at * 24000 / 1001 + 1e-6) - number_of(pictures[:100, ..., 1])[:, None]
    assert np.abs(distance).min(1).max() < 0.6
    assert json.loads(r.stderr)['ok']
    rife('video.frames', input=clips / 'film.mkv', output=tmp_path / 'pictures', start_s=2, fps=4, width=80, height=44)
    assert sorted(p.name for p in (tmp_path / 'pictures').iterdir())[:4] == [f'{n:08d}.png' for n in range(4)]


@pytest.mark.skipif(os.name == 'nt', reason='a shell script stands in for ffmpeg')
def test_pictures_come_without_examining_the_video(program, clips, tmp_path, monkeypatch):
    """With size and rate given only ffmpeg runs, once: every start of a program costs a good part of a second on some computers."""
    folder = tmp_path / 'programs'
    folder.mkdir()
    (folder / 'ffmpeg').write_text(f'#!/bin/sh\necho x >> {tmp_path}/started\nexec {FFMPEG} "$@"\n')
    (folder / 'ffmpeg').chmod(0o755)
    monkeypatch.setenv('RIFE_FFMPEG', str(folder / 'ffmpeg'))
    r = subprocess.run([program, 'video.frames', f'input={clips / "film.mkv"}', 'output=-', 'start_s=2', 'fps=24', f'width={W}', f'height={H}'], capture_output=True, check=True)  # fmt: skip
    assert len(r.stdout) // (W * H * 4) == pytest.approx(24, abs=1)
    assert (tmp_path / 'started').read_text() == 'x\n'
    broken = subprocess.run([program, 'video.frames', f'input={clips / "text.srt"}x', 'output=-', 'fps=24', 'width=8', 'height=8'], capture_output=True, check=False)  # fmt: skip
    assert json.loads(broken.stderr or broken.stdout)['error']['code'] == 'input_missing'


def test_quality(rife, clips, program, tmp_path):
    """Four speeds for this size of video: the best one is still `best`, and the name below them all means the fastest one"""
    path = program.parent / 'models/rife-four.gguf'
    speeds = [(1080, 0, k, 0) for k in (0, 0, 1, 1)]
    write(path, layers(random_state((32, 16), 2)), 'four', [4, 2], levels=[*speeds, (0, 0, 1, 0)], **ABOUT)
    try:
        offered = {m['id']: m['quality'] for m in rife('model.list')['items']}
        names, used = ['fastest', 'fast', 'balanced', 'high', 'best'], []
        for quality in names:
            rife(
                'video.interpolate',
                input=clips / 'film.mkv',
                output=tmp_path / f'{quality}.mkv',
                model='four',
                quality=quality,
            )
            used += re.findall(r'level (\d)', (tmp_path / 'log').read_text())[-1:]
    finally:
        path.unlink()
    assert offered == {'4.25.lite-exits': names[-2:], 'four': names[-4:]}
    assert used == ['0', '0', '1', '2', '3']


def test_parts_of_the_engine_can_be_turned_off(rife, clips, tmp_path):
    film, log = {'input': clips / 'film.mkv', 'output': tmp_path / 'x.mkv'}, tmp_path / 'log'
    rife('video.interpolate', **film, off='shared_run,correction', output_filter='bilinear')
    assert ', off 5, filter bilinear, fp16' in log.read_text()
    rife('video.interpolate', '--yes', **film)
    assert ', off 0, filter of the model' in log.read_text()
    assert rife('video.interpolate', '--yes', **film, off='sound', status=2)['code'] == 'bad_argument'
    refused = rife('video.interpolate', '--yes', **film, arithmetic='int8', status=2)
    assert refused['code'] == 'bad_argument' and 'does not hold the network in 8 bit' in refused['message']
    # The panel leaves them out
    hidden = {
        n for a in rife('actions')['actions'] for n, p in a['parameters']['properties'].items() if p.get('advanced')
    }
    assert hidden == {'off', 'output_filter', 'arithmetic'}


@pytest.mark.alone
def test_benchmark(rife, monkeypatch):
    monkeypatch.setenv('RIFE_STUB_MS', '20')
    fast, best = rife('device.benchmark', width=W, height=H, seconds=0.5)['items']
    assert (fast['quality'], best['quality']) == ('high', 'best')
    assert fast['frames'] == best['frames'] == 24  # of 30 every fifth is one of the film
    for name in 'gpu_mean_ms', 'gpu_p95_ms':
        assert (fast[name], best[name]) == (10, 20)
    assert fast['cpu_mean_ms'] == pytest.approx(fast['mean_ms'] - 10, abs=1e-3)
    for item in fast, best:
        assert (
            0 < item['mean_ms'] <= item['max_ms']
            and item['p90_ms'] <= item['p95_ms'] <= item['p99_ms'] <= item['max_ms']
        )
    assert fast['late'] < 0.5 and best['late'] == 1  # a frame is shown for 16.7 ms


def test_a_device_is_described_and_measured(rife):
    device = rife('device.describe')
    assert (device['name'], device['vulkan'], device['memory_gb'], device['runs']) == ('stub', '1.3.0', 8, True)
    matrix = {'id': 'matrix', 'name': 'matrix units', 'technical': 'none', 'value': '16x16x16', 'present': True}
    assert device['features'] == [{**matrix, 'use': 'not_used'}]
    rates = rife('device.rates')
    assert rates['read_gb_s'] == 100 and 'matrix_tflops' not in rates  # it has none

    old = rife('device.describe', device=1)
    assert (old['runs'], old['missing']) == (False, 'it needs Vulkan 1.3')
    refused = rife('device.rates', device=1, status=2)
    assert (refused['code'], refused['message']) == ('no_device', 'it needs Vulkan 1.3')
    assert rife('device.describe', device=2, status=2)['code'] == 'no_device'


def test_benchmark_tells_a_wrong_picture(rife, program):
    """The stand-in for the network returns the nearer frame, so the one at time 0 is right for it"""
    path = program.parent / 'models/rife-checked.gguf'
    first, second = check.frame(0), check.frame(1)
    try:
        for right, status in ((first, 0), (second, 1)):
            write(path, layers(random_state((32, 16), 2)), 'checked', [4, 2], check=check.packed(right), **ABOUT)
            result = rife('device.benchmark', model='checked', width=W, height=H, seconds=0.1, status=status)
            assert result.get('check_db') == 99 if status == 0 else result['code'] == 'wrong_picture'
    finally:
        path.unlink()


def test_a_dry_run_writes_nothing(rife, clips, tmp_path):
    plan = rife('video.interpolate', '--dry-run', input=clips / 'film.mkv', output=tmp_path / 'x.mkv')
    assert plan['frames'] == pytest.approx(180, abs=1) and plan['fps'] == 60 and plan['expected_s'] >= 0
    for action, values in {'video.compress': {}, 'video.cut': {'start_s': 1}}.items():
        assert rife(action, '--dry-run', input=clips / 'film.mkv', output=tmp_path / 'x.mkv', **values)['size_mb'] > 0
    assert [p.name for p in tmp_path.iterdir()] == ['log']


def test_errors(rife, clips, tmp_path):
    film = clips / 'film.mkv'
    (tmp_path / 'text.mp4').write_text('no video')
    (tmp_path / 'there.mkv').write_text('keep me')
    for expected, status, action, values in [
        ('bad_argument', 2, 'video.fly', {}),
        ('bad_argument', 2, 'video.interpolate', {}),
        ('bad_argument', 2, 'video.interpolate', {'input': film, 'speed': 2}),
        ('bad_argument', 2, 'video.interpolate', {'input': film, 'fps': 'fast'}),
        ('rate_reached', 1, 'video.interpolate', {'input': film, 'fps': 24}),
        ('bad_argument', 2, 'video.interpolate', {'input': film, 'quality': 'low'}),
        ('bad_argument', 2, 'video.slow_motion', {'input': film, 'slowdown': 0.5}),
        ('model_missing', 2, 'video.interpolate', {'input': film, 'model': 'other', 'output': tmp_path / 'x.mkv'}),
        ('no_device', 2, 'video.interpolate', {'input': film, 'device': 3, 'output': tmp_path / 'x.mkv'}),
        ('input_missing', 1, 'video.probe', {'input': tmp_path / 'none.mp4'}),
        (
            'input_missing',
            1,
            'video.frames',
            {'input': tmp_path / 'none.mp4', 'output': tmp_path / 'f', 'fps': 4, 'width': 8, 'height': 8},
        ),
        (
            'ffmpeg_failed',
            1,
            'video.frames',
            {'input': tmp_path / 'text.mp4', 'output': tmp_path / 'f', 'fps': 4, 'width': 8, 'height': 8},
        ),
        ('input_unreadable', 1, 'video.probe', {'input': tmp_path / 'text.mp4'}),
        ('output_exists', 1, 'video.interpolate', {'input': film, 'output': tmp_path / 'there.mkv'}),
        ('output_unwritable', 1, 'video.cut', {'input': film, 'output': tmp_path / 'no folder/x.mkv'}),
    ]:
        assert rife(action, status=status, **values)['code'] == expected, (action, values)
    assert (tmp_path / 'there.mkv').read_text() == 'keep me'
    rife('video.cut', '--yes', input=film, output=tmp_path / 'there.mkv')
    assert (tmp_path / 'there.mkv').stat().st_size > 1000


@pytest.mark.alone
def test_progress_and_cancel(clips, program, tmp_path, monkeypatch):
    """The end of standard input stops the work and removes the unfinished file."""
    monkeypatch.setenv('RIFE_FFMPEG', FFMPEG)
    monkeypatch.setenv('RIFE_STUB_MS', '40')
    p = subprocess.Popen([program, 'video.interpolate', f'input={clips / "film.mkv"}', f'output={tmp_path / "x.mkv"}', '--progress', '--watch-stdin'],
                         stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)  # fmt: skip
    lines = [json.loads(p.stderr.readline()) for _ in range(5)]
    assert [x['progress'] for x in lines] == sorted(x['progress'] for x in lines) and 'remaining_s' in lines[-1]
    from_here = time.monotonic()
    out, rest = p.communicate()
    assert time.monotonic() - from_here < 2 and p.returncode == 1
    assert json.loads(out)['error']['code'] == 'cancelled'
    assert all(json.loads(line) for line in rest.splitlines())
    assert not list(tmp_path.iterdir())


def test_ends_while_standard_input_is_open(clips, program):
    p = subprocess.Popen(
        [program, 'video.probe', f'input={clips / "film.mkv"}', '--watch-stdin'],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
    )
    assert p.wait(timeout=20) == 0 and json.loads(p.stdout.read())['ok']


def test_the_list_of_actions_is_whole(program):
    listed = json.loads(run(program, 'actions'))
    guide, contract = run(program, 'guide').decode(), (ROOT / 'docs/cli.md').read_text(encoding='utf-8')
    ids = [a['id'] for a in listed['actions']]
    for a in listed['actions']:
        assert a['risk'] in ('read', 'write') and a['description'].endswith('.')
        assert f'## {a["id"]}' in guide and a['id'] in contract
        for name, p in a['parameters']['properties'].items():
            kind = {'string': str, 'number': (int, float), 'integer': int}[p['type']]
            assert all(
                isinstance(v, kind) for v in [*p.get('examples', []), *([p['default']] if 'default' in p else [])]
            )
            assert f'`{name}`' in guide and p.get('values_from', ids[0]) in ids
