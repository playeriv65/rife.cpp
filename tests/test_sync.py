"""Picture and sound in a real mpv: a film whose frames carry their number shows which source frame is seen at which time."""

import os
import random
import subprocess
import time
from fractions import Fraction

import numpy as np
import pytest
from test_mpv import FFMPEG, MPV, Player, pytestmark, report, script  # noqa: F401

W, H, BITS = 64, 36, 20
FILM = Fraction(1001, 24000)


def numbered(n):
    """Pictures with the binary digits of n as fields of 8 x 12 pixels"""
    p = np.full((len(n), H, W), 16, np.uint8)
    for bit in range(BITS):
        y, x = divmod(bit, 8)
        p[:, 12 * y : 12 * y + 12, 8 * x : 8 * x + 8] = np.where(n >> bit & 1, 235, 16)[:, None, None]
    return p


def number(pictures):
    return sum((pictures[:, 12 * (b // 8) + 6, 8 * (b % 8) + 4].astype(int) > 125) << b for b in range(BITS))


def film(path, seconds):
    encoder = subprocess.Popen(
        [FFMPEG, '-v', 'error', '-f', 'rawvideo', '-pix_fmt', 'gray', '-s', f'{W}x{H}', '-r', str(1 / FILM), '-i', '-', '-f', 'lavfi', '-i', 'sine', '-shortest',
         '-c:v', 'libx264', '-qp', '10', '-preset', 'ultrafast', '-g', '48', '-pix_fmt', 'yuv420p', path],
        stdin=subprocess.PIPE,
    )  # fmt: skip
    count = int(seconds / FILM)
    for first in range(0, count, 5000):
        encoder.stdin.write(numbered(np.arange(first, min(first + 5000, count))).tobytes())
    encoder.stdin.close()
    assert encoder.wait() == 0
    return path


@pytest.mark.parametrize('options', [{}, {'Fps_Out': '2x'}, {'Keep_Source': 1}], ids=['60', '2x', 'keep'])
def test_a_film_through_mpv(small_model, tmp_path, options):
    """mpv writes what it would show, with its times. RIFE_FILM: length in seconds, 7200 is a film. Its mp4 file has exact times, which mpv rounds"""
    clip, seen = film(tmp_path / 'film.mp4', float(os.environ.get('RIFE_FILM', 120))), tmp_path / 'seen.nut'
    # every number is another picture, which would count as a cut
    options = {'Sc_Mode': 0, **options}
    file = script(small_model, tmp_path, options)
    command = [
        MPV,
        '--no-config',
        '--no-audio',
        f'--vf=vapoursynth={file}',
        f'--o={seen}',
        '--of=nut',
        '--ovc=rawvideo',
        clip,
    ]
    subprocess.run(command, check=True, capture_output=True)
    probe = str(FFMPEG).replace('ffmpeg', 'ffprobe')
    times = subprocess.run([probe, '-v', 'error', '-show_entries', 'packet=pts_time', '-of', 'csv=p=0', seen], capture_output=True, text=True, check=True).stdout  # fmt: skip
    raw = subprocess.run([FFMPEG, '-v', 'error', '-i', seen, '-fps_mode', 'passthrough', '-pix_fmt', 'gray', '-f', 'rawvideo', '-'], capture_output=True, check=True).stdout  # fmt: skip
    shown = number(np.frombuffer(raw, np.uint8).reshape(-1, H, W))
    late = (np.array(times.split(), float)[: len(shown)] - shown * float(FILM)) * 1e3  # ms
    # The stand-in for the network shows the nearer of the two frames: up to half a source frame early or late
    assert abs(late).max() < 1e3 * float(FILM) / 2 + (9.4 if 'Keep_Source' in options else 1.1)
    part = 1200
    means = [late[at : at + part].mean() for at in (0, len(late) // 2, len(late) - part)]
    print(
        f'{len(late)} frames; mean difference at the start, in the middle, at the end [ms]:',
        *(f'{m:.2f}' for m in means),
    )
    assert max(means) - min(means) < 0.7


def test_no_offset_after_seeks_and_pauses(small_model, tmp_path):
    clip, picture = film(tmp_path / 'film.mkv', 60), tmp_path / 'now.png'
    player = Player(clip, small_model, tmp_path, {'Sc_Mode': 0}, extra=['--loop-file=inf', '--screenshot-sw=yes'])
    while player.command('get_property', 'time-pos') is None:
        time.sleep(0.05)
    random.seed(1)
    differences, offsets = [], []
    for i in range(100):
        player.command('seek', random.uniform(1, 55), 'absolute', *(['exact'] if i % 2 else ['keyframes']))
        time.sleep(random.uniform(0.15, 0.3))
        if i % 5 == 4:  # what is seen, and when mpv says that it is
            player.command('set_property', 'pause', True)
            time.sleep(0.15)
            now = player.command('get_property', 'time-pos')
            player.command('screenshot-to-file', str(picture), 'video')
            raw = subprocess.run([FFMPEG, '-v', 'error', '-i', picture, '-pix_fmt', 'gray', '-f', 'rawvideo', '-'], capture_output=True, check=True).stdout  # fmt: skip
            shown = number(np.frombuffer(raw, np.uint8).reshape(1, H, W))[0]
            differences.append(1e3 * (now - shown * float(FILM)))
            player.command('set_property', 'pause', False)
            time.sleep(0.4)
            offsets.append(1e3 * player.command('get_property', 'avsync'))
    player.command('quit')
    player.process.communicate()
    player.needs_a_quiet_machine()
    print('picture against its time [ms]:', *(f'{d:.1f}' for d in differences))
    print('sound against picture [ms]:', *(f'{o:.1f}' for o in offsets))
    assert max(map(abs, differences)) < 1e3 * float(FILM) / 2 + 1.1
    assert max(map(abs, offsets)) < 20


def test_too_slow_a_gpu_costs_frames_and_not_time(small_model, tmp_path, monkeypatch):
    """Even the fastest level takes 60 ms for a new frame, and 48 are wanted in a second: the others show the nearer source frame, and nothing waits"""
    monkeypatch.setenv('RIFE_STUB_MS', '120')
    player = Player(film(tmp_path / 'film.mkv', 12), small_model, tmp_path, {'Sc_Mode': 0})
    begin = time.time()
    seen = player.watch()
    took = time.time() - begin
    player.needs_a_quiet_machine()
    position, offset, dropped, *_ = zip(*seen, strict=True)
    quarters = [max(map(abs, offset[i * len(seen) // 4 : (i + 1) * len(seen) // 4])) for i in range(4)]
    line = report(player)
    print(
        f'{took:.1f} s for 12; sound against picture in each quarter [s]:',
        *(f'{q:.2f}' for q in quarters),
        '; dropped by mpv:',
        dropped[-1],
    )
    assert line['left out'] > 200
    assert max(quarters) < 0.15 and quarters[3] < 0.05
    assert took < 14
