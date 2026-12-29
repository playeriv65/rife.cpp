"""The program `rife` on real files, with a stand-in for the network: its frames are the nearer of the two source frames. The brightness of a test frame is
its number, so what comes out of the decoder says which source frame was used."""

import json
import os
import re
import shutil
import subprocess
import time
from fractions import Fraction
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


@pytest.mark.parametrize(
    'source, target',
    [
        ('24', '23.976'), ('24000/1001', '24'), ('25', '24'), ('24000/1001', '25'), ('30', '29.97'), ('30000/1001', '25'), ('60', '24'),
        ('60000/1001', '30'), ('50', '59.94'), ('60', '50'), ('60000/1001', '60'),
    ],
)  # fmt: skip
def test_every_rate_becomes_every_other(rife, tmp_path, source, target):
    """What an editor does with clips of several rates on one timeline: the length stays, and every frame is the one of its time"""
    clip = tmp_path / 'clip.mkv'  # its times are in milliseconds
    run(FFMPEG, '-v', 'error', '-f', 'lavfi', '-i', NUMBERED.format(rate=source), '-f', 'lavfi', '-i', 'sine', '-t', 2, '-c:v', 'libx264', '-qp', 0,
        '-preset', 'ultrafast', '-pix_fmt', 'yuv420p', clip)  # fmt: skip
    result = rife('video.interpolate', input=clip, output=tmp_path / 'out.mkv', fps=target)
    own, rate = (
        round(float(Fraction(r)) * 1.001) / 1.001 if '.' in r else float(Fraction(r)) for r in (source, target)
    )
    assert result['fps'] == pytest.approx(rate, rel=2e-6)
    numbers, times = shown(result['output'])
    assert len(numbers) == result['frames'] == pytest.approx(2 * rate, abs=1)
    assert times == pytest.approx(np.arange(len(times)) / rate, abs=2e-3)
    np.testing.assert_allclose(numbers[:-2], np.arange(len(numbers) - 2) / rate * own, atol=1.1)
    assert describe(result['output'])[1] == pytest.approx(describe(clip)[1], abs=0.05)


def ffmpeg_with(folder, encoders):
    """An ffmpeg that has only these encoders for pictures; '8 bit': none of them takes more; 'no HDR': before 9.0. For the bash 3.2 of macOS too"""
    folder.mkdir()
    probe = Path(FFMPEG).with_name('ffprobe')
    (folder / 'ffprobe').symlink_to(probe if probe.exists() else shutil.which('ffprobe'))
    (folder / 'ffmpeg').write_text(f"""#!/bin/bash
[[ " $* " != *" -encoders "* ]] || {{ {FFMPEG} "$@" | grep -E '^ [^V]|^ V.* ({'|'.join(encoders)}) '; exit; }}
for ((i = 1; i < $#; ++i)); do
  j=$((i + 1))
  [[ "{'8 bit' in encoders} $*" != "True "*lavfi*10*le* ]] || exit 1
  [[ {'no HDR' in encoders} != True || " -mastering_display -content_light " != *" ${{!i}} "* ]] || exit 1
  [[ ${{!i}} != -c:v || " {' '.join(encoders)} " == *" ${{!j}} "* ]] || exit 1
done
exec {FFMPEG} "$@"
""")
    (folder / 'ffmpeg').chmod(0o755)
    return str(folder / 'ffmpeg')


ANY = ['libx264', 'libx265', 'libsvtav1', 'prores_ks']


@pytest.mark.skipif(os.name == 'nt', reason='a shell script stands in for ffmpeg')
@pytest.mark.parametrize(
    'source, encoders, options, end, codec, pixels, lost',
    [
        # an editing format stays one
        ('prores_ks yuv422p10le mov', ANY, {}, 'mov', 'prores', 'yuv422p10le', []),
        ('prores_ks yuva444p10le mov', ANY, {}, 'mov', 'prores', 'yuv422p10le', ['alpha', '4:4:4', '12 bit']),
        ('dnxhd yuv422p10le mov', ANY, {}, 'mov', 'prores', 'yuv422p10le', []),
        # what is above 8 bits has 10, if need be with another codec
        ('libx264 yuv420p10le mp4', ANY, {}, 'mp4', 'h264', 'yuv420p10le', []),
        ('libx264 yuv422p10le mp4', ANY, {}, 'mp4', 'h264', 'yuv422p10le', []),
        ('libx265 yuv420p12le mkv', ANY, {}, 'mkv', 'hevc', 'yuv420p10le', ['12 bit']),
        ('libx264 yuv420p10le mp4', ['libopenh264', 'libsvtav1', 'prores_ks'], {}, 'mp4', 'av1', 'yuv420p10le', []),
        ('libx264 yuv422p10le mp4', ['libopenh264', 'libsvtav1', 'prores_ks'], {}, 'mp4', 'av1', 'yuv420p10le', ['4:2:2']),
        ('libx264 yuv420p10le mp4', ['libopenh264', 'prores_ks'], {}, 'mov', 'prores', 'yuv422p10le', []),
        ('libx264 yuv420p10le mkv', ['libopenh264', 'prores_ks'], {}, 'mkv', 'prores', 'yuv422p10le', []),
        ('libx264 yuv420p10le mp4', ['libx264', '8 bit'], {}, 'mp4', 'h264', 'yuv420p', ['10 bit']),
        # the range stays, and what is not said in a ProRes file is the usual one
        ('libx264 yuvj420p mp4', ANY, {}, 'mp4', 'h264', 'yuvj420p', []),
        # 16 bits per channel, and transparency
        ('ffv1 gbrp16le mkv', ANY, {}, 'mkv', 'h264', 'yuv444p10le', ['16 bit']),
        ('png rgb48be mov', ANY, {}, 'mov', 'h264', 'yuv444p10le', ['16 bit']),
        ('png rgba mov', ANY, {}, 'mov', 'h264', 'yuv444p', ['alpha']),
        ('libvpx-vp9 yuva420p webm', ANY, {}, 'mkv', 'h264', 'yuv420p', ['alpha']),
        ('ffv1 gray mkv', ANY, {}, 'mkv', 'h264', 'yuv420p', []),
        # for an editing program
        ('libx264 yuv420p mp4', ANY, {'format': 'editing'}, 'mov', 'prores', 'yuv422p10le', []),
        ('libx264 yuvj420p mp4', ANY, {'format': 'editing'}, 'mov', 'prores', 'yuv422p10le', []),
        ('libx264 yuv444p mkv', ANY, {'format': 'editing'}, 'mov', 'prores', 'yuv422p10le', ['4:4:4']),
    ],
)  # fmt: skip
def test_nothing_is_lost_in_silence(
    program, tmp_path, monkeypatch, source, encoders, options, end, codec, pixels, lost
):
    encoder, format, container = source.split()
    clip = tmp_path / f'clip.{container}'
    size = '1280x720' if encoder == 'dnxhd' else f'{W}x{H}'
    how = {'dnxhd': ['-profile:v', 'dnxhr_hqx'], 'libx264': ['-qp', 0], 'libvpx-vp9': ['-crf', 5, '-b:v', 0]}
    picture = f'nullsrc=s={size}:r=24,format=yuv444p16le,geq=lum=65535*(0.3+0.2*X/W):cb=32768:cr=32768'
    run(FFMPEG, '-v', 'error', '-f', 'lavfi', '-i', picture, '-frames:v', 5, '-c:v', encoder, *how.get(encoder, []), '-pix_fmt', format, clip)  # fmt: skip
    monkeypatch.setenv('RIFE_FFMPEG', ffmpeg_with(tmp_path / 'tools', encoders))
    call = [program, 'video.interpolate', f'input={clip}', *(f'{k}={v}' for k, v in options.items())]
    plan = json.loads(run(*call, '--dry-run'))
    r = subprocess.run([*map(str, call), '--progress'], capture_output=True, check=False)
    result = json.loads(r.stdout)
    assert result['ok'], result
    first = json.loads(r.stderr.splitlines()[0])
    assert result['not_kept'] == plan['not_kept'] == lost
    assert first.get('not_kept', []) == lost and (not lost or first['progress'] == 0)
    assert (result['output'], result['codec']) == (str(tmp_path / f'clip_60fps.{end}'), codec) == (plan['output'], plan['codec'])  # fmt: skip
    made = describe(result['output'])[0]['video']
    assert (made['codec_name'], made['pix_fmt']) == (codec, pixels)

    def luma(path):
        raw = run(FFMPEG, '-v', 'error', '-i', path, '-frames:v', 1, '-vf', 'scale=out_range=tv:out_color_matrix=bt709,format=yuv444p16le,extractplanes=y',
                  '-f', 'rawvideo', '-')  # fmt: skip
        return np.frombuffer(raw, '<u2').astype(float) / 257

    assert abs(luma(clip) - luma(result['output'])).mean() < 1.5  # of 255
    bits = 10 if '10' in pixels else 8
    if bits == 10 and format not in ('yuv420p', 'yuvj420p', 'yuv444p'):  # the steps of the ramp are really there
        row = luma(result['output']).reshape(-1, int(size.split('x')[0]))[H // 2]
        assert len(np.unique(row)) > 60


@pytest.mark.parametrize(
    'encoder, format', [('png', 'rgb24'), ('png', 'rgb48be'), ('ffv1', 'gbrp10le'), ('qtrle', 'argb')]
)
@pytest.mark.parametrize('kind', ['source', 'editing'])
def test_rgb_keeps_its_colours(rife, tmp_path, encoder, format, kind):
    clip = tmp_path / 'clip.mov' if encoder != 'ffv1' else tmp_path / 'clip.mkv'
    run(FFMPEG, '-v', 'error', '-f', 'lavfi', '-i', f'color=0xC83214:s={W}x{H}:r=24:d=0.2,format=gbrp', '-c:v', encoder, '-pix_fmt', format, clip)  # fmt: skip
    result = rife('video.interpolate', input=clip, format=kind)
    raw = run(FFMPEG, '-v', 'error', '-i', result['output'], '-frames:v', 1, '-pix_fmt', 'rgb24', '-f', 'rawvideo', '-')
    assert np.frombuffer(raw, np.uint8).reshape(-1, 3).mean(0) == pytest.approx([0xC8, 0x32, 0x14], abs=4)


def test_a_file_for_editing(rife, clips, tmp_path):
    """Sound that is compressed becomes PCM, other PCM is copied, and subtitles that a .mov cannot hold are named"""
    result = rife('video.interpolate', input=clips / 'film.mkv', output=tmp_path / 'a.mov', format='editing', fps=25)
    assert result['not_kept'] == ['subtitles']
    streams, duration = describe(result['output'])
    assert streams.keys() == {'video', 'audio'} and streams['audio']['codec_name'] == 'pcm_s24le'
    assert duration == pytest.approx(3, abs=0.05)
    clip = tmp_path / 'pcm.mov'
    run(FFMPEG, '-v', 'error', '-i', clips / 'film ü.mp4', '-map', 0, '-c', 'copy', '-c:a', 'pcm_s16le', clip)
    result = rife('video.interpolate', input=clip, output=tmp_path / 'b.mov', format='editing')
    streams, _ = describe(result['output'])
    assert result['not_kept'] == [] and streams['audio']['codec_name'] == 'pcm_s16le' and 'subtitle' in streams
    result = rife('video.slow_motion', input=clip, output=tmp_path / 'c.mov', format='editing')
    streams, duration = describe(result['output'])
    assert streams['audio']['codec_name'] == 'pcm_s24le' and duration == pytest.approx(6, abs=0.1)


def light(path):
    """Mastering display and light levels, as the first frame has them"""
    probe = Path(FFMPEG).with_name(Path(FFMPEG).name.replace('ffmpeg', 'ffprobe'))
    probe = probe if probe.exists() else shutil.which('ffprobe')
    out = run(probe, '-v', 'error', '-of', 'json', '-select_streams', 'v:0', '-read_intervals', '%+#1', '-show_entries', 'frame_side_data', path)  # fmt: skip
    both = [d for d in json.loads(out)['frames'][0].get('side_data_list', []) if 'red_x' in d or 'max_content' in d]
    return {k: float(Fraction(v)) for d in both for k, v in d.items() if k != 'side_data_type'}


MASTERING = 'G(13250,34500)B(7500,3000)R(34000,16000)WP(15635,16450)L(10000000,50)'
MASTERED = {
    'green_x': 0.265, 'green_y': 0.69, 'blue_x': 0.15, 'blue_y': 0.06, 'red_x': 0.68, 'red_y': 0.32,
    'white_point_x': 0.3127, 'white_point_y': 0.329, 'max_luminance': 1000, 'min_luminance': 0.005,
}  # fmt: skip
LEVELS = {'max_content': 1234, 'max_average': 321}


@pytest.fixture
def hdr_clip(tmp_path):
    def make(x265='', transfer='smpte2084', end='mp4'):
        """As most files are: only the pictures say it, not the container"""
        clip = tmp_path / f'clip.{end}'
        source = f'color=gray:s={W}x{H}:r=24:d=0.3,setparams=range=tv:colorspace=bt2020nc:color_primaries=bt2020:color_trc={transfer}'
        run(FFMPEG, '-v', 'error', '-f', 'lavfi', '-i', source, '-c:v', 'libx265', '-pix_fmt', 'yuv420p10le', '-x265-params', 'log-level=error' + x265, clip)  # fmt: skip
        return clip

    return make


@pytest.mark.skipif(os.name == 'nt', reason='a shell script stands in for ffmpeg')
@pytest.mark.parametrize(
    'encoder, end',
    [('libx265', 'mp4'), ('libx265', 'mkv'), ('libsvtav1', 'mp4'), ('libsvtav1', 'mkv'), ('libx264', 'mp4'), ('libvpx-vp9', 'mkv'), ('prores_ks', 'mov')],
)  # fmt: skip
def test_hdr_keeps_its_light(rife, hdr_clip, tmp_path, monkeypatch, encoder, end):
    if b'-mastering_display' not in run(FFMPEG, '-hide_banner', '-h', 'long'):
        pytest.skip('this ffmpeg cannot write it (before 9.0)')
    clip = hdr_clip(f':master-display={MASTERING}:max-cll=1234,321')
    assert light(clip) == pytest.approx(MASTERED | LEVELS)
    monkeypatch.setenv('RIFE_FFMPEG', ffmpeg_with(tmp_path / 'programs', [encoder]))
    result = rife(
        'video.interpolate' if end != 'mov' else 'video.slow_motion', input=clip, output=tmp_path / f'out.{end}'
    )
    assert result['not_kept'] == []
    assert light(result['output']) == pytest.approx(MASTERED | LEVELS, rel=2e-3)  # AV1 has steps of its own


@pytest.mark.skipif(os.name == 'nt', reason='a shell script stands in for ffmpeg')
@pytest.mark.parametrize(
    'x265, transfer, able, lost',
    [
        (f':master-display={MASTERING}', 'smpte2084', None, ['HDR metadata']),
        (':max-cll=1234,321', 'smpte2084', None, ['HDR metadata']),
        ('', 'smpte2084', None, []),
        (f':master-display={MASTERING}:max-cll=1234,321', 'bt709', None, []),
        # each comes alone too, and with HLG; x265 itself writes the zeros
        (':max-cll=1234,321', 'smpte2084', LEVELS, []),
        (f':master-display={MASTERING}', 'arib-std-b67', MASTERED | dict.fromkeys(LEVELS, 0), []),
    ],
)
def test_hdr_that_cannot_be_kept_is_named(rife, hdr_clip, tmp_path, monkeypatch, x265, transfer, able, lost):
    if able and b'-mastering_display' not in run(FFMPEG, '-hide_banner', '-h', 'long'):
        pytest.skip('this ffmpeg cannot write it (before 9.0)')
    encoders = ['libx265'] if able else ['libx265', 'no HDR']
    monkeypatch.setenv('RIFE_FFMPEG', ffmpeg_with(tmp_path / 'programs', encoders))
    result = rife('video.interpolate', input=hdr_clip(x265, transfer), output=tmp_path / 'out.mp4')
    assert result['not_kept'] == lost
    assert light(result['output']) == pytest.approx(able or {})


# What follows a picture of Dolby Vision, without its header: made by `dovi_tool generate` (2.3.5) for profiles 5 and 8.1
RPU = {
    5: '190809004061b6506f003ff801ffc00fffd0000008000006800000400000340000030200000301a2000031f06912000fc5b04432000010bea57000000300008000000300800000042b9'
       'fea3fea3fea342b9fea3fea3fea342b9ffff000000300000300000300064200f80e1530100a0000030000030000030024180fa000040fa0064002f4c74380',
    8: '19080908406136506f003ff801ffc00fffd0000008000006800000400000340000030200000301a2566000035ea2566f9fceb1c256644ca00000100000030080000003008000000301c'
       '36224301860a5e308e0514000001a63e5affff000000300000300000300060200f80e1530100a0000030000030000030024180fa000040fa00640a3c503f380',
}  # fmt: skip


def hdr10_plus():
    """The message of a picture with one window (SMPTE ST 2094-40): the brightness of the screen, that of the picture, no curve"""
    fields = [(1, 2), (400, 27), (0, 1), *[(5000, 17)] * 3, (1000, 17), (0, 4), (300, 10), (0, 1), (0, 1), (0, 1)]
    bits = ''.join(f'{value:0{n}b}' for value, n in fields)
    bits += '0' * (-len(bits) % 8)
    data = bytes.fromhex('b5003c00010401') + int(bits, 2).to_bytes(len(bits) // 8, 'big')
    escaped = re.sub(rb'\x00\x00(?=[\x00-\x03])', b'\0\0\3', bytes([4, len(data)]) + data)
    return b'\x4e\1' + escaped + b'\x80'


def with_record(mp4, profile, compatible):
    """The file with the box that names the profile of Dolby Vision"""
    record = bytes([1, 0, profile << 1, 1 << 3 | 0b101, compatible << 4]) + bytes(19)
    box = (8 + len(record)).to_bytes(4, 'big') + (b'dvcC' if profile < 8 else b'dvvC') + record
    data = mp4.read_bytes()
    at = data.index(b'hvcC') - 4
    data = data[:at] + box + data[at:]
    for name in (
        b'moov',
        b'trak',
        b'mdia',
        b'minf',
        b'stbl',
        b'stsd',
        b'hev1',
    ):  # behind the pictures, whose places stay
        size = data.rindex(name) - 4
        data = (
            data[:size]
            + (int.from_bytes(data[size : size + 4], 'big') + len(box)).to_bytes(4, 'big')
            + data[size + 4 :]
        )
    mp4.write_bytes(data)


@pytest.fixture
def dynamic_clip(hdr_clip, tmp_path):
    def make(end, plus, rpu, record, transfer='smpte2084'):
        """HDR10+ and Dolby Vision as they are in films: with every picture, and Dolby Vision in the container too"""
        run(FFMPEG, '-v', 'error', '-i', hdr_clip(':bframes=0', transfer), '-c', 'copy', '-y', tmp_path / 'plain.hevc')
        units = re.split(rb'\x00{2,3}\x01', (tmp_path / 'plain.hevc').read_bytes())[1:]
        after = [b'\x7c\1' + bytes.fromhex(RPU[rpu])] if rpu else []
        stream = []
        for unit in units:
            picture = unit[0] >> 1 < 32
            stream += [*([hdr10_plus()] if plus and picture else []), unit, *(after if picture else [])]
        raw, boxed, clip = tmp_path / 'raw.hevc', tmp_path / 'boxed.mp4', tmp_path / f'film.{end}'
        raw.write_bytes(b''.join(b'\0\0\0\1' + unit for unit in stream))
        run(FFMPEG, '-v', 'error', '-r', 24, '-i', raw, '-c', 'copy', '-tag:v', 'hev1', '-y', boxed)
        if record:
            with_record(boxed, *record)
        run(FFMPEG, '-v', 'error', '-i', boxed, '-c', 'copy', '-strict', 'unofficial', '-y', clip)
        return clip

    return make


@pytest.mark.parametrize(
    'end, plus, rpu, record, transfer, lost',
    [
        ('mp4', True, None, None, 'smpte2084', ['HDR10+']),
        ('mkv', True, None, None, 'smpte2084', ['HDR10+']),
        ('mp4', False, 8, (8, 1), 'smpte2084', ['Dolby Vision']),
        ('mkv', True, 8, (8, 1), 'smpte2084', ['HDR10+', 'Dolby Vision']),
        ('mp4', False, 8, (8, 4), 'arib-std-b67', ['Dolby Vision']),
        ('mp4', False, 8, (8, 0), 'smpte2084', ['Dolby Vision']),  # old records are too short to name what it is compatible with
        ('ts', False, 8, None, 'smpte2084', ['Dolby Vision']),  # only the pictures say it
        ('mp4', False, None, None, 'smpte2084', []),
    ],
)  # fmt: skip
def test_hdr_that_changes_with_the_picture_is_named(
    rife, dynamic_clip, tmp_path, end, plus, rpu, record, transfer, lost
):
    clip = dynamic_clip(end, plus, rpu, record, transfer)
    plan = rife('video.interpolate', '--dry-run', input=clip, output=tmp_path / 'out.mkv')
    assert plan['not_kept'] == lost
    assert rife('video.interpolate', input=clip, output=tmp_path / 'out.mkv')['not_kept'] == lost


@pytest.mark.parametrize(
    'end, rpu, record, transfer',
    [
        ('mp4', 5, (5, 0), 'unknown'),
        ('mkv', 5, (5, 0), 'smpte2084'),  # since 2023 with the names of PQ and BT.2020
        ('mp4', None, (10, 0), 'unknown'),
        ('ts', 5, None, 'unknown'),
    ],
)
def test_dolby_vision_without_other_colours_is_refused(rife, dynamic_clip, tmp_path, end, rpu, record, transfer):
    clip = dynamic_clip(end, False, rpu, record, transfer)
    before = sorted(tmp_path.iterdir())
    for action in ('video.interpolate', 'video.slow_motion', 'video.compare'):
        for options in ([], ['--dry-run']):
            error = rife(action, *options, input=clip, output=tmp_path / 'out.mkv', status=1)
            assert error['code'] == 'dolby_vision_only' and 'Dolby Vision' in error['message']
    assert sorted(tmp_path.iterdir()) == before
    assert rife('video.probe', input=clip)['codec'] == 'hevc'


def test_a_person_reads_what_is_not_kept(program, tmp_path, monkeypatch):
    monkeypatch.setenv('RIFE_FFMPEG', FFMPEG)
    clip = tmp_path / 'clip.mov'
    run(FFMPEG, '-v', 'error', '-f', 'lavfi', '-i', f'color=red@0.5:s={W}x{H}:d=0.2,format=rgba', '-c:v', 'png', clip)
    for call in ['video.interpolate', f'input={clip}'], ['-i', clip, '-o', tmp_path / 'out.mov']:
        r = subprocess.run([program, *call], capture_output=True, check=True)
        assert r.stderr.decode().splitlines() == ['not kept: alpha']


@pytest.mark.parametrize('clip, bits, white', [('film.mkv', 8, 235), ('hdr.mkv', 10, 572)])  # 203 cd/m2, BT.2408
@pytest.mark.parametrize('right', ['film', 'dis', 'memc'])
def test_a_comparison_has_something_else_in_its_right_half(rife, clips, tmp_path, clip, bits, white, right):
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
    result = rife('video.compare', input=clips / clip, right=right, output=tmp_path / 'out.mkv')
    assert result['codec'] == 'h264'
    made = luma(result['output'])
    assert len(made) == result['frames'] and result['fps'] == 60
    middle, step = W // 2, 2 ** (bits - 8)
    numbers = {}
    for name, half in (('left', np.s_[:, :, : middle - 8]), ('right', np.s_[:, :, middle + 8 :])):
        numbers[name] = (made[half].mean((1, 2)) - film[0][half[1:]].mean()) / step
    source = np.arange(len(made)) / 60 * (24 if bits == 10 else 24000 / 1001)
    # Not the last frames: they stand still, and the encoder leaves a change of one step out
    # The nearest frame, the later one in the middle; the stand-in for the network shows the nearer one too
    nearest = np.floor(source + 0.55)
    # For the other methods it shows the farther one
    farther, new = 2 * np.floor(source) + 1 - nearest, source != np.round(source)
    other = nearest if right == 'film' else np.where(new, farther, nearest)
    for half, expected in (('left', nearest), ('right', other)):
        np.testing.assert_allclose(numbers[half][:-3], expected[:-3], atol=0.6)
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


def test_a_speed_curve(rife, clips, tmp_path):
    """Picture and sound of a film whose frames last differently: both are at the time of the curve, to the end, and the pitch stays"""
    sound = tmp_path / 'sound.wav'  # 440 Hz, and 3 kHz instead for 0.1 s from every whole second on
    run(
        FFMPEG,
        '-v',
        'error',
        '-f',
        'lavfi',
        '-i',
        'aevalsrc=0.5*sin(2*PI*t*if(lt(mod(t\\,1)\\,0.1)\\,3000\\,440)):d=3:s=44100',
        sound,
    )
    clip = tmp_path / 'clip.mkv'
    run(
        FFMPEG,
        '-v',
        'error',
        '-i',
        clips / 'varying.mkv',
        '-i',
        sound,
        '-map',
        '0:v',
        '-map',
        '1:a',
        '-c:v',
        'copy',
        '-c:a',
        'pcm_s16le',
        clip,
    )
    file = tmp_path / 'curve.json'
    file.write_text('{"points": [[0, 2], [1, 0.5], [1.5, 0.5], ["100%", 1]]}')
    result = rife('video.speed', input=clip, output=tmp_path / 'out.mkv', curve=file, fps=60, format='editing')

    points = np.array([(0, 2), (1, 0.5), (1.5, 0.5), (3, 1)])  # each of them a turn of the curve, so level there
    source = np.linspace(0, 3, 30001)
    i = np.clip(np.searchsorted(points[:, 0], source, 'right') - 1, 0, 2)
    x = (source - points[i, 0]) / (points[i + 1, 0] - points[i, 0])
    speed = np.exp(np.log(points[i, 1]) + x * x * (3 - 2 * x) * np.log(points[i + 1, 1] / points[i, 1]))
    output = np.concatenate([[0], np.cumsum(np.diff(source) / 2 * (1 / speed[1:] + 1 / speed[:-1]))])
    assert result['duration_s'] == pytest.approx(output[-1], abs=1 / 30)

    numbers, times = shown(clip)
    made, made_times = shown(result['output'])
    wanted = np.interp(made_times, output, source)
    nearest = np.abs(np.subtract.outer(wanted, times))
    shown_by = np.where(
        nearest < nearest.min(1, keepdims=True) + 2e-3, np.abs(np.subtract.outer(made, numbers)), np.inf
    )
    assert shown_by.min(1).max() < 0.7

    heard = subprocess.run([FFMPEG, '-v', 'error', '-i', result['output'], '-ac', '1', '-ar', '48000', '-f', 'f32le', '-'], capture_output=True, check=True)  # fmt: skip
    heard = np.frombuffer(heard.stdout, np.float32)
    assert len(heard) / 48000 == pytest.approx(output[-1], abs=0.05)
    high = np.convolve(np.abs(np.convolve(heard, [1, -2, 1], 'same')), np.ones(480) / 480, 'same') > 0.02
    starts = np.flatnonzero(np.diff(high.astype(int)) == 1) / 48000
    assert starts == pytest.approx(np.interp((1, 2), source, output), abs=0.05)
    end = heard[-24000:-4800]
    assert np.abs(np.fft.rfft(end * np.hanning(len(end)))).argmax() * 48000 / len(end) == pytest.approx(440, abs=3)
    assert [p.name for p in tmp_path.glob('out*')] == ['out.mkv']


def test_a_part_with_a_speed_curve(rife, clips, tmp_path):
    result = rife(
        'video.speed', input=clips / 'film.mkv', output=tmp_path / 'x.mkv', curve='0:0.5', **{'from': 1, 'to': 2}
    )
    numbers, _ = shown(result['output'])
    assert numbers == pytest.approx(24 + np.arange(48) / 2, abs=1.2)
    streams, duration = describe(result['output'])
    assert duration == pytest.approx(2, abs=0.05) and streams.keys() == {'video', 'audio'}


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


def test_levels(rife, clips, program, tmp_path):
    """Presets and single levels by name; what a level takes in playback does not count for files"""
    path = program.parent / 'models/rife-five.gguf'
    places = ((1080, ((360, 0), (480, 0), (720, 0), (720, 1), (0, 1))), (0, ((480, 0), (0, 1))))
    levels = [(frame, *place) for frame, some in places for place in some]
    write(path, layers(random_state((32, 16), 2)), 'five', [4, 2], levels=levels, **ABOUT)
    try:
        offered = {m['id']: m['levels'] for m in rife('model.list')['items']}['five']
        used = {}
        for level in ('smooth', 'balanced', 'quality', '480/0', 'all/0', '1080/1'):
            output = tmp_path / f'{level.replace("/", "_")}.mkv'
            rife('video.interpolate', input=clips / 'film.mkv', output=output, model='five', level=level)
            used[level] = int(re.findall(r'level (\d)', (tmp_path / 'log').read_text())[-1])
    finally:
        path.unlink()
    names = [f'{lines or "all"}/{block}' for lines, block in places[0][1]]
    assert [size['lines'] for size in offered] == [1080, 1440, 2160]
    assert offered[0] == {
        'lines': 1080,
        'all': names,
        'automatic': names,
        'smooth': '360/0',
        'balanced': '720/0',
        'quality': 'all/1',
    }
    assert offered[2]['all'] == ['480/0', 'all/1']
    assert used == {'smooth': 0, 'balanced': 2, 'quality': 4, '480/0': 1, 'all/0': 2, '1080/1': 4}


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
    assert hidden == {'off', 'output_filter', 'arithmetic', 'backend'}


@pytest.mark.parametrize(
    'ms, timed, presets', [(10, 'all/0 all/1', 'all/0 all/0 all/1'), (100, 'all/0', 'all/0 all/0 all/0')]
)
def test_presets_of_this_computer(rife, monkeypatch, ms, timed, presets):
    """Of 20.8 ms for a new frame balanced takes up to 9.4 and quality 12.5"""
    monkeypatch.setenv('RIFE_STUB_MS', str(ms))
    found = rife('device.presets')
    assert [size['lines'] for size in found['sizes']] == [1080, 1440, 2160] and found['cpu_mean_ms'] > 0
    assert found['rates'] == {'read_gb_s': 100, 'fp16_tflops': 8}
    for size in found['sizes']:
        assert sorted(x['level'] for x in size['items']) == timed.split()
        assert all(x['gpu_mean_ms'] == x['gpu_p99_ms'] == ms / (1 + (x['level'] == 'all/0')) for x in size['items'])
        at_60, at_120 = size['presets']
        assert (at_60['fps'], at_120['fps']) == (60, 120)
        assert [at_60[name] for name in ('smooth', 'balanced', 'quality')] == presets.split()
        assert (at_60['keeps_up'], at_120['keeps_up']) == (ms == 10, ms == 10)


def test_presets_from_times_that_are_known(rife):
    """Without a GPU: `rife device.list` of this computer need not have one"""
    old = [
        {
            'lines': lines,
            'items': [
                {'level': level, 'gpu_mean_ms': 1, 'gpu_p99_ms': ms}
                for level, ms in (('all/0', 5), ('all/1', p99), ('gone', 1))
            ],
            'presets': [{'fps': 60, 'smooth': 'all/0', 'balanced': 'all/0', 'quality': 'all/0', 'keeps_up': True}],
        }
        for lines, p99 in ((1080, 9), (2160, 11.5))
    ]
    found = rife('device.presets', known=json.dumps(old))['sizes']
    assert [size['items'] for size in found] == [size['items'] for size in old]
    names = [[one[name] for name in ('smooth', 'balanced', 'quality')] for size in found for one in size['presets']]
    slow = ['all/0', 'all/0', 'all/0']
    assert names == [['all/0', 'all/1', 'all/1'], slow, ['all/0', 'all/0', 'all/1'], slow]
    assert rife('device.presets', known='x', status=2)['code'] == 'bad_argument'


@pytest.mark.alone
def test_a_brief_look_at_the_presets(rife, monkeypatch):
    monkeypatch.setenv('RIFE_STUB_MS', '10')
    begin = time.monotonic()
    found = rife('device.presets', extent='brief')
    assert time.monotonic() - begin < 3
    (size,) = found['sizes']
    assert size['lines'] == 1080 and [x['level'] for x in size['items']] == ['all/0', 'all/1']
    assert found['rates'] == {'read_gb_s': 100, 'fp16_tflops': 8}


def test_the_progress_says_which_presets_are_ready(program, monkeypatch):
    """Kernels that are counted, then the presets that are known, one after the other; the first of them before the search is over"""
    monkeypatch.setenv('RIFE_STUB_MS', '10')
    monkeypatch.setenv('RIFE_STUB_PREPARE', '0.6')
    done = subprocess.run([program, 'device.presets', 'extent=brief', '--progress'], capture_output=True, text=True)
    lines = [json.loads(line) for line in done.stderr.splitlines()]
    counts = [line['kernels'] for line in lines if 'kernels' in line]
    assert any(0 < c['all/0'][0] < c['all/0'][1] and c['all/1'][0] == 0 for c in counts)
    assert counts[-1] == {'all/0': [10, 10], 'all/1': [10, 10]}
    known = [set(line['sizes'][0]['presets'][0]) - {'fps', 'keeps_up'} for line in lines if 'sizes' in line]
    assert known[0] == {'smooth'} and known[-1] == {'smooth', 'balanced', 'quality'}
    assert lines[-1]['progress'] == 1


def test_the_progress_names_the_level_that_is_timed(program, monkeypatch):
    monkeypatch.setenv('RIFE_STUB_MS', '10')
    done = subprocess.run([program, 'device.presets', '--progress'], capture_output=True, text=True)
    lines = [json.loads(line) for line in done.stderr.splitlines()]
    named = [(line['timing']['lines'], line['timing']['level']) for line in lines if 'timing' in line]
    found = json.loads(done.stdout)['sizes']
    assert list(dict.fromkeys(named)) == [(size['lines'], x['level']) for size in found for x in size['items']]
    # A level that is named has no time yet when it is first named, and the sizes grow into those of the result
    first = next(line for line in lines if 'timing' in line)
    assert 'sizes' not in first
    assert lines[-1]['sizes'] == found


@pytest.mark.alone
def test_a_long_film_is_not_read_to_describe_it(rife, tmp_path):
    for name, seconds in ('short.mp4', 1), ('long.mp4', 120):
        run(
            FFMPEG,
            '-v',
            'error',
            '-f',
            'lavfi',
            '-i',
            f'testsrc2=s=1280x720:r=60:d={seconds}',
            '-c:v',
            'libx264',
            '-preset',
            'ultrafast',
            tmp_path / name,
        )

    def time_of(name):
        begin = time.monotonic()
        rife('video.probe', input=tmp_path / name)
        return time.monotonic() - begin

    assert time_of('long.mp4') < 2 * time_of('short.mp4') + 0.3


@pytest.mark.alone
def test_benchmark(rife, monkeypatch):
    monkeypatch.setenv('RIFE_STUB_MS', '20')
    fast, best = rife('device.benchmark', width=W, height=H, seconds=0.5)['items']
    assert (fast['level'], best['level']) == ('all/0', 'all/1')
    assert (
        fast['frames'] == 24 >= best['frames'] > 10
    )  # of 30 every fifth is one of the film; the best level may be too slow for all of them
    for name in 'gpu_mean_ms', 'gpu_p95_ms':
        assert (fast[name], best[name]) == (10, 20)
    assert fast['cpu_mean_ms'] == pytest.approx(fast['mean_ms'] - 10, abs=1e-3)
    for item in fast, best:
        assert (
            0 < item['mean_ms'] <= item['max_ms']
            and item['p90_ms'] <= item['p95_ms'] <= item['p99_ms'] <= item['max_ms']
        )
    assert fast['late'] < 0.5 and best['late'] == 1  # a frame is shown for 16.7 ms

    late = rife('device.benchmark', width=W, height=H, seconds=0.5, fps=240)['items'][1]
    assert 10 < late['frames'] <= 26  # half a second of them, though 108 belong to it


def test_a_device_is_described_and_measured(rife):
    device = rife('device.describe')
    assert (device['name'], device['vulkan'], device['memory_gb'], device['runs']) == ('stub', '1.3.0', 8, True)
    matrix = {'id': 'matrix', 'name': 'matrix units', 'technical': 'none', 'value': '16x16x16', 'present': True}
    assert device['features'] == [{**matrix, 'use': 'not_used'}]
    rates = rife('device.rates')
    assert rates['read_gb_s'] == 100 and 'matrix_tflops' not in rates  # it has none

    old = rife('device.describe', device=1)
    assert (old['runs'], old['missing']) == (False, 'the driver has no scalarBlockLayout; update the graphics driver')
    refused = rife('device.rates', device=1, status=2)
    assert (refused['code'], refused['message']) == (
        'no_device',
        'the driver has no scalarBlockLayout; update the graphics driver',
    )
    assert rife('device.describe', device=2, status=2)['code'] == 'no_device'


def test_benchmark_tells_a_wrong_picture(rife, program, tmp_path, monkeypatch):
    """The stand-in for the network returns the nearer frame, so the one at time 0 is right for it"""
    for name in ('XDG_CACHE_HOME', 'LOCALAPPDATA'):  # where it is remembered
        monkeypatch.setenv(name, str(tmp_path))
    path = program.parent / 'models/rife-checked.gguf'
    first, second = check.frame(0), check.frame(1)
    try:
        for right, status in ((first, 0), (second, 1)):
            write(path, layers(random_state((32, 16), 2)), 'checked', [4, 2], check=check.packed(right), **ABOUT)
            result = rife('device.benchmark', model='checked', device=0, width=W, height=H, seconds=0.1, status=status)
            assert result.get('check_db') == 99 if status == 0 else result['code'] == 'wrong_picture'
    finally:
        path.unlink()


def test_a_dry_run_writes_nothing(rife, clips, tmp_path):
    plan = rife('video.interpolate', '--dry-run', input=clips / 'film.mkv', output=tmp_path / 'x.mkv')
    assert (
        plan['frames'] == pytest.approx(180, abs=1)
        and plan['fps'] == 60
        and plan['expected_s'] >= 0
        and plan['size_mb'] > 0
    )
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
        ('rate_reached', 1, 'video.interpolate', {'input': film, 'fps': '23.976'}),
        ('rate_reached', 1, 'video.interpolate', {'input': film, 'fps': '1x'}),
        ('bad_argument', 2, 'video.interpolate', {'input': film, 'format': 'editing', 'output': tmp_path / 'x.mp4'}),
        ('bad_argument', 2, 'video.interpolate', {'input': film, 'level': 'low'}),
        ('bad_argument', 2, 'video.slow_motion', {'input': film, 'slowdown': 0.5}),
        ('bad_argument', 2, 'video.speed', {'input': film, 'curve': '0:1 2:30'}),
        ('bad_argument', 2, 'video.speed', {'input': film, 'curve': 'hero', 'from': 4}),
        ('input_missing', 1, 'video.speed', {'input': film, 'curve': 'none.json'}),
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
        ('output_unwritable', 1, 'video.interpolate', {'input': film, 'output': tmp_path / 'no folder/x.mkv'}),
    ]:
        assert rife(action, status=status, **values)['code'] == expected, (action, values)
    assert (tmp_path / 'there.mkv').read_text() == 'keep me'
    rife('video.interpolate', '--yes', input=film, output=tmp_path / 'there.mkv')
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
