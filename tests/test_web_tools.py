"""The tools of RIFE Kit in a browser (web/src/tools.ts) against the program `rife`: the same frames at the same times, sound, colours and what a file says of itself.
As test_web.py; it also needs ffmpeg, and a GPU (RIFE_GPU and RIFE_CHROME_FLAGS): on the processor the kernels of every job take most of a minute to compile."""

import json
import os
import re
import shutil
from pathlib import Path

import numpy as np
import pytest
from conftest import built, run
from test_web import WEB, browser

FFMPEG = os.environ.get('RIFE_FFMPEG') or shutil.which('ffmpeg')
pytestmark = [
    pytest.mark.engine,
    pytest.mark.skipif(
        not (
            FFMPEG and os.environ.get('RIFE_CHROME') and 'RIFE_GPU' in os.environ and (WEB / 'dist/tools.js').exists()
        ),
        reason='needs ffmpeg, RIFE_CHROME, RIFE_GPU and web/dist',
    ),
]
W, H = 192, 108
# The brightness is the number of the frame, over something that the network can follow
NUMBERED = f"nullsrc=s={W}x{H}:r={{rate}},format=yuv444p,geq=lum='60+N+40*sin((X+2*N)/9)*cos(Y/7)':cb='128+30*sin(X/30)':cr=128"
FILM = NUMBERED.format(rate='24000/1001')
VARYING = NUMBERED.format(rate=30) + ",select='gt(t,1.5)+mod(n,5)'"
HDR = ',setparams=range=tv:colorspace=bt2020nc:color_primaries=bt2020:color_trc=smpte2084'
H264 = ['-c:v', 'libx264', '-qp', 0, '-preset', 'ultrafast', '-g', 24, '-bf', 2, '-pix_fmt', 'yuv420p']
AAC, OPUS = ['-c:a', 'aac'], ['-c:a', 'libopus']
VP9 = ['-c:v', 'libvpx-vp9', '-lossless', 1, '-cpu-used', 8]
CLIPS = {
    'film ü.mp4': (FILM, *H264, *AAC),
    'film.mkv': (FILM, *H264, *AAC),
    'late.mp4': (FILM + ',setpts=PTS+0.4/TB', *H264, *AAC),
    'varying.mkv': (VARYING, '-fps_mode', 'vfr', *H264, *OPUS),
    'silent.webm': (FILM, *VP9, '-pix_fmt', 'yuv420p', '-an'),
    'deep.webm': (FILM + HDR, *VP9, '-pix_fmt', 'yuv420p10le', *OPUS),
    'full.mp4': (FILM + ',scale=out_range=full:out_color_matrix=bt709', *H264, '-color_range', 'pc', '-colorspace', 'bt709', '-an'),
}  # fmt: skip
PQ = ['-vf', 'setparams=color_trc=smpte2084', '-pix_fmt', 'yuv420p10le']
# What the result does not have, in the words of docs/cli.md
LOST = {
    'rgb.mp4': (['-c:v', 'libx264rgb', '-qp', 0, '-pix_fmt', 'rgb24'], ['4:4:4']),
    'rgb10.webm': ([*VP9, '-pix_fmt', 'gbrp10le'], ['4:4:4']),
    '444.mp4': ([*H264[:-1], 'yuv444p'], ['4:4:4']),
    '422.mp4': ([*H264[:-1], 'yuv422p'], ['4:2:2']),
    '12.webm': ([*VP9, '-pix_fmt', 'yuv420p12le'], ['12 bit']),
    'alpha.webm': (['-c:v', 'libvpx-vp9', '-crf', 5, '-b:v', 0, '-pix_fmt', 'yuva420p'], ['alpha']),
    # HDR metadata: in the pictures only, as most files have it, and in the container only
    'light.mp4': (['-c:v', 'libx264', '-qp', 0, *PQ, '-x264-params', 'cll=1234,321'], ['HDR metadata']),
    'light.mkv': (['-c:v', 'libsvtav1', '-crf', 5, *PQ, '-svtav1-params', 'content-light=1234,321'], ['HDR metadata']),
    'light box.mp4': ([*VP9, *PQ], ['HDR metadata']),
    'light box.webm': ([*VP9, *PQ], ['HDR metadata']),
    'text.mkv': ([*H264, '-c:s', 'srt'], ['subtitles']),
    'text.mp4': ([*H264, '-c:s', 'mov_text'], ['subtitles']),
    'chapters.mkv': (H264, ['chapters']),
    'chapters.mp4': (H264, ['chapters']),
    'both.mp4': ([*H264, '-c:s', 'mov_text'], ['subtitles', 'chapters']),
}
RED = 0xC8, 0x32, 0x14


@pytest.fixture(scope='module')
def folder(tmp_path_factory, small_model):
    folder = tmp_path_factory.mktemp('films')
    shutil.copy(small_model, folder / 'model.gguf')
    for name, (source, *options) in CLIPS.items():
        run(
            FFMPEG,
            '-v',
            'error',
            '-f',
            'lavfi',
            '-i',
            source,
            '-f',
            'lavfi',
            '-i',
            'sine=440:duration=2:sample_rate=48000',
            '-t',
            2.4,
            *options,
            folder / name,
        )
    run(
        FFMPEG, '-v', 'error', '-display_rotation', 90, '-i', folder / 'film ü.mp4', '-c', 'copy', folder / 'turned.mov'
    )
    run(
        FFMPEG,
        '-v',
        'error',
        '-i',
        folder / 'silent.webm',
        '-c',
        'copy',
        '-bsf:v',
        'setts',
        '-aspect',
        '4:3',
        folder / 'narrow.mkv',
    )
    (folder / 'text.srt').write_text('1\n00:00:00,000 --> 00:00:00,400\nA line\n')
    (folder / 'chapters.txt').write_text(
        ';FFMETADATA1\n'
        + ''.join(f'[CHAPTER]\nTIMEBASE=1/10\nSTART={2 * i}\nEND={2 * i + 2}\ntitle={i}\n' for i in (0, 1))
    )
    for name, (options, _) in LOST.items():
        text = ['-i', folder / 'text.srt'] if '-c:s' in options else []
        chapters = ['-f', 'ffmetadata', '-i', folder / 'chapters.txt'] if name[:4] in ('chap', 'both') else []
        about = ['-map', 0, *(['-map', 1] if text else []), *(['-map_chapters', 2 if text else 1] if chapters else [])]
        source = f'color=0x{bytes(RED).hex()}:s={W}x{H}:r=24:d=0.4,format=gbrp'
        if 'gbrp10le' not in options and 'rgb24' not in options:
            source += ',scale=out_color_matrix=bt709:out_range=tv,format=yuv444p,setparams=colorspace=bt709'
        light = ['-content_light', '1234,321'] if 'box' in name else []
        run(
            FFMPEG,
            '-v',
            'error',
            *light,
            '-f',
            'lavfi',
            '-i',
            source,
            *text,
            *chapters,
            *about,
            *options,
            folder / name,
        )
    return folder


@pytest.fixture(scope='module')
def program(folder):
    (folder / 'models').mkdir()
    shutil.copy(folder / 'model.gguf', folder / 'models/rife-4.25.lite-exits.gguf')
    return Path(shutil.copy(built('rife_program_stub', program=True), folder))


def described(path):
    probe = Path(FFMPEG).with_name('ffprobe')
    entries = 'stream=codec_name,codec_type,width,height,pix_fmt,color_range,color_space,color_primaries,color_transfer,sample_aspect_ratio,avg_frame_rate:stream_side_data=rotation'
    streams = json.loads(run(probe, '-v', 'error', '-of', 'json', '-show_entries', entries, path))['streams']
    return {s['codec_type']: s for s in streams}


def times(path, kind='v'):
    """Of the packets, s"""
    probe = Path(FFMPEG).with_name('ffprobe')
    out = run(probe, '-v', 'error', '-select_streams', kind, '-show_entries', 'packet=pts_time', '-of', 'csv=p=0', path)
    return sorted(float(t) for t in re.findall(r'[-\d.]+', out.decode()))


def sound(path):
    """Checksum of the packets of the sound"""
    return run(FFMPEG, '-v', 'error', '-i', path, '-map', '0:a', '-c', 'copy', '-f', 'streamhash', '-').strip()


def loudest_pitch(path):
    pcm = np.frombuffer(
        run(FFMPEG, '-v', 'error', '-i', path, '-map', '0:a', '-ac', 1, '-ar', 48000, '-f', 'f32le', '-'), '<f4'
    )
    spectrum = np.abs(np.fft.rfft(pcm[4800:-4800]))
    return len(pcm) / 48000, spectrum.argmax() * 48000 / (len(pcm) - 9600)


SAME = [('film ü.mp4', '60'), ('film.mkv', '2x'), ('late.mp4', '60'), ('varying.mkv', '60'), ('silent.webm', '50')]
KEPT = ['full.mp4', 'turned.mov', 'narrow.mkv', 'deep.webm']
SLOW = ['slow', 'keep', 'none']
RIGHT = ['film', 'dis', 'memc']


@pytest.fixture(scope='module')
def results(folder):
    """What the page has made of the films, all in one go: the kernels are compiled once"""
    best = {'level': 'quality'}
    calls = {
        **{('same', name): ('tool', name, {'fps': fps, **best}) for name, fps in SAME},
        **{('kept', name): ('tool', name, {'fps': '30', **best}) for name in KEPT},
        **{
            ('slow', kind): ('tool', 'late.mp4', {'slowdown': 2 + i, 'sound': kind, **best})
            for i, kind in enumerate(SLOW)
        },
        **{('right', right): ('tool', 'full.mp4', {'fps': '60', 'right': right, **best}) for right in RIGHT},
        'stored': ('comparison', 'full.mp4', {'fps': '60', 'right': 'film', **best}),
        **{('lost', name): ('tool', name, {'fps': '30', **best}) for name in LOST},
        'cancelled': ('tool', 'film.mkv', {'fps': '240', **best}, {'cancelAt': 0.2}),
        'reached': ('tool', 'film.mkv', {'fps': '1x', **best}),
        'shots': ('shots', 'film ü.mp4', {'start': 1.0007, 'fps': 60, 'width': 96, 'height': 54}),
        'full': ('encoded', 'full.mp4', {'fps': '30', **best}),
        'deep': ('encoded', 'deep.webm', {'fps': '30', **best}),
    }
    return dict(zip(calls, browser('each', folder, list(calls.values())), strict=True))


@pytest.mark.parametrize('name, fps', SAME)
def test_the_same_frames_at_the_same_times_as_the_program(folder, results, program, tmp_path, name, fps):
    made = results['same', name]
    assert 'failed' not in made, made
    assert (made['kept'], made['left']) == (1, 0)
    assert made['last']['fraction'] == 1
    ours = folder / 'out' / made['name']
    theirs = tmp_path / ('out' + ours.suffix)
    expected = json.loads(run(program, 'video.interpolate', f'input={folder / name}', f'output={theirs}', f'fps={fps}'))
    assert made['frames'] == expected['frames'] == len(times(ours))
    assert made['fps'] == pytest.approx(expected['fps'], rel=1e-5)
    assert times(ours) == pytest.approx(times(theirs), abs=1.1e-3)
    if CLIPS[name][-1] != '-an':
        assert sound(ours) == sound(folder / name)
        assert times(ours, 'a') == pytest.approx(times(theirs, 'a'), abs=1.1e-3)
    default = json.loads(run(program, 'video.interpolate', f'input={folder / name}', f'fps={fps}', '--dry-run'))
    assert Path(default['output']).name == made['name']


@pytest.mark.parametrize('name', KEPT)
def test_the_picture_keeps_what_the_file_says_of_it(folder, results, name):
    made = results['kept', name]
    assert 'failed' not in made, made
    before, after = described(folder / name)['video'], described(folder / 'out' / made['name'])['video']
    for key in ('width', 'height', 'sample_aspect_ratio', 'side_data_list'):
        plain = '1:1' if key == 'sample_aspect_ratio' else None
        assert after.get(key, plain) == before.get(key, plain), key
    for key in ('color_range', 'color_space', 'color_primaries', 'color_transfer'):  # Chrome fills in what is missing
        assert key not in before or after[key] == before[key], key
    turned, narrow = name == 'turned.mov', name == 'narrow.mkv'
    size = [H, W] if turned else [144, H] if narrow else [W, H]
    assert [made['facts'][k] for k in ('width', 'height')] == size


@pytest.mark.parametrize('name, kind, form', [('full.mp4', 'u1', 'yuvj420p'), ('deep.webm', '<u2', 'yuv420p10le')])
def test_the_first_frame_reaches_the_encoder_code_by_code(folder, results, name, kind, form):
    first = run(FFMPEG, '-v', 'error', '-i', folder / name, '-frames:v', 1, '-pix_fmt', form, '-f', 'rawvideo', '-')
    assert np.array_equal(np.fromfile(folder / f'out/{name}-00000', kind), np.frombuffer(first, kind))


@pytest.mark.parametrize('kind', SLOW)
def test_slow_motion(folder, results, kind):
    made, slowdown = results['slow', kind], 2 + SLOW.index(kind)
    assert made.get('name') == f'late_slow{slowdown}x.mp4', made
    path = folder / 'out' / made['name']
    assert made['duration_s'] == pytest.approx(2.42 * slowdown, abs=0.1)
    assert ('audio' in described(path)) == (kind != 'none')
    if kind != 'none':
        length, pitch = loudest_pitch(path)
        assert length == pytest.approx(2 * slowdown if kind == 'slow' else 2, abs=0.08)
        assert pitch == pytest.approx(440, abs=1.5)


def luma(path):
    raw = run(FFMPEG, '-v', 'error', '-i', path, '-pix_fmt', 'gray', '-f', 'rawvideo', '-')
    return np.frombuffer(raw, np.uint8).reshape(-1, H, W).astype(float)


def test_a_comparison_has_two_halves(folder, results):
    """The film shows its nearest frame, the other methods make new ones; a white line is before them, and the left half is always the same"""
    film, made = luma(folder / 'full.mp4'), {}
    for right in RIGHT:
        result = results['right', right]
        assert result.get('name') == f'full_60fps_{right}.mp4' and result['codec'] == 'h264', result
        made[right] = luma(folder / 'out' / result['name'])
        assert len(made[right]) == result['frames']
        assert made[right][:, :, W // 2 : W // 2 + 2].mean() > 245
    source = np.arange(result['frames'] - 3) / 60 * 24000 / 1001
    nearest = film[np.floor(source + 0.55).astype(int)]
    between = np.abs(source - np.round(source)) > 0.1
    away = lambda a, b, half: np.abs(a[: len(source)] - b)[between][:, :, half].mean()
    left, other = slice(0, W // 2 - 8), slice(W // 2 + 8, W)
    assert away(made['film'], nearest, other) < 1 < away(made['film'], nearest, left)
    for right in ('dis', 'memc'):
        assert away(made[right], made['film'][: len(source)], left) < 1
        assert away(made[right], nearest, other) > 1, right  # which ones they make: test_web.py


def test_a_comparison_stays_until_there_is_another_set(results):
    """It is there with its name once it is whole, and plays before that; what was cancelled is not, and leaves nothing. The oldest ones make room"""
    stored = dict(results['stored'])
    grown = stored.pop('grown')
    assert grown.pop('length') == pytest.approx(2.4, abs=0.1)
    assert grown == {'early': True, 'another': None}
    assert stored.pop('full') == ['a.mp4', 'b.mp4', 'c.mp4', 'film.mp4']
    assert stored.pop('room') == ['b.mp4', 'c.mp4']
    assert stored == {
        'before': False, 'cancelled': 'AbortError', 'parts': [], 'after': True, 'same': True, 'other': False, 'sets': ['other']
    }  # fmt: skip


@pytest.mark.parametrize('name', LOST)
def test_nothing_is_lost_in_silence(folder, results, name):
    made = results['lost', name]
    assert 'failed' not in made, made
    assert made['not_kept'] == made['told_first'] == LOST[name][1]
    first = run(FFMPEG, '-v', 'error', '-i', folder / 'out' / made['name'], '-frames:v', 1, '-pix_fmt', 'rgb24', '-f', 'rawvideo', '-')  # fmt: skip
    assert np.frombuffer(first, np.uint8).reshape(-1, 3).mean(0) == pytest.approx(RED, abs=5)


def test_what_is_kept_is_not_named(results):
    made = results['same', 'film.mkv']
    assert made['not_kept'] == [] and made['told_first'] is None


def test_what_is_cancelled_or_fails_leaves_nothing(results):
    for name, code in (('cancelled', 'AbortError'), ('reached', 'rate_reached')):
        assert (results[name]['failed'], results[name]['left']) == (code, 0)


def test_pictures_for_the_comparison(results):
    """The last frame whose time is not later, from the start of the picture on"""
    brightness = np.array(results['shots']['means'])
    source = np.floor((1.0027 + np.arange(len(brightness)) / 60) * 24000 / 1001)
    assert len(brightness) == pytest.approx(1.4 * 60, abs=3)
    line = np.polyfit(source, brightness, 1)
    assert np.abs(brightness - np.polyval(line, source)).max() < 0.6 * line[0]
