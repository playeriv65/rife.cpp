"""Playback in a real mpv with the script for mpv-lazy: what a viewer would notice. No display and no sound card: mpv's null outputs keep the time."""

import json
import os
import re
import shutil
import socket
import subprocess
import sys
import time

import pytest
from conftest import ROOT, built, run

MPV, FFMPEG = (os.environ.get(f'RIFE_{name}') or shutil.which(name.lower()) for name in ('MPV', 'FFMPEG'))
pytestmark = [
    pytest.mark.skipif(not (MPV and FFMPEG), reason='needs mpv and ffmpeg, see .env.example'),
    pytest.mark.skipif(sys.platform == 'win32', reason='talks to mpv through a Unix socket'),
]
SECONDS = 8


@pytest.fixture(scope='module')
def clips(tmp_path_factory):
    folder = tmp_path_factory.mktemp('clips')
    varying = (
        "testsrc2=size=1280x720:rate=30,select='gt(t,4)+mod(n,5)'"  # 24 frames per second with uneven gaps, then 30
    )
    for name, source, format in (
        ('film', 'testsrc2=size=1280x720:rate=24000/1001', 'yuv420p'),
        ('film10', 'testsrc2=size=1280x720:rate=24000/1001', 'yuv420p10le'),
        ('varying', varying, 'yuv420p'),
    ):
        run(FFMPEG, '-loglevel', 'error', '-f', 'lavfi', '-i', source, '-f', 'lavfi', '-i', 'sine', '-t', SECONDS, '-fps_mode', 'vfr',
            '-c:v', 'libx264', '-preset', 'veryfast', '-g', 48, '-pix_fmt', format, folder / f'{name}.mkv')  # fmt: skip
    return folder


def script(model, folder, options, plugin='rifecpp_stub'):
    """The script for mpv-lazy with these options, and the plugin that it loads, in a folder"""
    text = (ROOT / 'players/mpv-lazy/MEMC_RIFE_VK.vpy').read_text(encoding='utf-8')
    for name, value in {'Log': str(folder / 'times.log'), **options}.items():
        text, n = re.subn(rf'^{name} = .*$', f'{name} = {value!r}', text, flags=re.M)
        assert n == 1
    plugins = folder / 'vs-plugins'
    (plugins / 'models').mkdir(parents=True)
    shutil.copy(built(plugin), plugins)
    shutil.copy(model, plugins / 'models/rife-4.25.lite-exits.gguf')
    file = folder / 'script.vpy'
    load = f'core.std.LoadPlugin({str(plugins / built(plugin).name)!r})'
    file.write_text(f'from vapoursynth import core\n{load}\n{text}', encoding='utf-8')
    return file


class Player:
    """mpv, asked for its properties while it plays"""

    def __init__(self, clip, folder, *options):
        self.log, self.times, pipe = folder / 'stub.log', folder / 'times.log', folder / 'mpv'
        self.process = subprocess.Popen(
            [MPV, '--vo=null', '--ao=null', '--terminal=yes', '--msg-level=all=warn', f'--input-ipc-server={pipe}', *options, clip],
            env={**os.environ, 'RIFE_STUB_LOG': str(self.log)}, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
        )  # fmt: skip
        self.socket = socket.socket(socket.AF_UNIX)
        for _ in range(100):
            time.sleep(0.1)
            if pipe.exists():
                break
        self.socket.connect(str(pipe))
        self.answers = self.socket.makefile()

    def command(self, *command):
        """The answer, or None when mpv has ended."""
        try:
            self.socket.sendall(json.dumps({'command': command}).encode() + b'\n')
            for line in self.answers:
                answer = json.loads(line)
                if 'error' in answer:
                    assert command[0] == 'get_property' or answer['error'] == 'success', (command, answer)
                    return answer.get('data')
        except (BrokenPipeError, ConnectionResetError):
            pass
        return None

    def watch(self):
        """Seen until the end: position, sound offset, dropped and late frames, frame rate."""
        names = ('time-pos', 'avsync', 'frame-drop-count', 'vo-delayed-frame-count', 'estimated-vf-fps')
        seen = []
        while self.process.poll() is None:
            now = [self.command('get_property', n) for n in names]
            if None not in now:
                seen.append(now)
            time.sleep(0.05)
        output = self.process.stdout.read()
        assert self.process.returncode == 0, output
        assert not re.search('error|fail|warn', output, re.I), output
        return seen


def play(clip, model, folder, options, *more):
    """With the script for mpv-lazy and these options of it"""
    return Player(clip, folder, '--no-config', f'--vf=vapoursynth={script(model, folder, options)}', *more)


def report(player):
    """The plugin's own numbers about the last part that was played, and into the output of the test"""
    line = player.times.read_text().splitlines()[-1]
    print(line)
    names = ('mean', 'P90', 'P95', 'P99', 'maximum')
    return {n: float(re.search(rf'{n} ([\d.]+)', line)[1]) for n in names} | {
        'late': float(re.search(r'([\d.]+)% late', line)[1]),
        'left out': int(re.search(r'(\d+) left out', line)[1]),
    }


@pytest.mark.parametrize(
    'clip, options, rate',
    [('film', {}, 60), ('film10', {'Keep_Source': 1}, 60), ('varying', {}, 60), ('varying', {'Fps_Out': '2x'}, 60)],
)
def test_plays_in_time(clips, small_model, tmp_path, clip, options, rate):
    player = play(clips / f'{clip}.mkv', small_model, tmp_path, options)
    seen = player.watch()
    position, offset, dropped, late, fps = zip(*seen, strict=True)
    assert max(map(abs, offset)) < 0.02
    assert dropped[-1] == 0 and late[-1] == 0
    assert fps[-1] == pytest.approx(rate, rel=0.01)
    assert report(player)['late'] == 0
    # Without a filter mpv ends at 7.93. Durations as from a constant rate would end the varying clip 0.8 seconds early
    assert position[-1] == pytest.approx(SECONDS, abs=0.15)


def test_seeks_without_loading_the_network_again(clips, small_model, tmp_path):
    player = play(clips / 'film.mkv', small_model, tmp_path, {})
    for position in (5, 1, 6, 2, 3, 0, 7, 4) * 2:
        time.sleep(0.2)
        player.command('seek', position, 'absolute')
    player.command('set_property', 'pause', True)
    time.sleep(0.3)
    player.command('set_property', 'pause', False)
    player.command('seek', 6, 'absolute')
    player.watch()
    assert player.log.read_text().count('open') == 1


def test_a_slow_gpu_gets_the_fast_level(clips, small_model, tmp_path, monkeypatch):
    """The best level takes 40 ms, a source frame lasts 42 ms, 70% of that may be used: only the level with half the time keeps up."""
    monkeypatch.setenv('RIFE_STUB_MS', '40')
    player = play(clips / 'film.mkv', small_model, tmp_path, {'Fps_Out': '2x'})
    seen = player.watch()
    assert set(re.findall(r'level (\d)', player.log.read_text())) == {'0'}
    assert seen[-1][2:4] == [0, 0]


def test_goes_on_after_a_pause(clips, small_model, tmp_path):
    """Longer than the engine keeps times, between any two frames"""
    player = play(clips / 'film.mkv', small_model, tmp_path, {}, '--loop-file=inf')
    time.sleep(1)
    for i in range(3):
        player.command('set_property', 'pause', True)
        time.sleep(3.5)
        player.command('set_property', 'pause', False)
        time.sleep(0.5 + 0.11 * i)
        assert player.command('get_property', 'time-pos') is not None, player.process.communicate()[0]
    player.command('quit')
    player.process.communicate()


def test_options_from_the_program_that_starts_mpv(clips, small_model, tmp_path):
    """user-data of mpv's filter; the panel and rife.lua use it"""
    file, status = script(small_model, tmp_path, {}), tmp_path / 'status.json'
    player = Player(clips / 'film.mkv', tmp_path, '--no-config', '--loop-file=inf')
    for quality, used in (('best', 'best'), ('fastest', 'high')):  # two levels
        options = json.dumps({'Quality': quality, 'Status': str(status)})
        player.command(
            'set_property', 'vf', [{'name': 'vapoursynth', 'params': {'file': str(file), 'user-data': options}}]
        )
        for _ in range(100):
            time.sleep(0.1)
            if status.exists() and json.loads(status.read_text())['quality'] == used:
                break
        else:
            pytest.fail(f'{used} is not in use after 10 s')
    options = json.dumps({'Screen_W': 800, 'Screen_H': 300})
    player.command('set_property', 'vf', [{'name': 'vapoursynth', 'params': {'file': str(file), 'user-data': options}}])
    for _ in range(100):
        time.sleep(0.1)
        shown = player.command('get_property', 'video-out-params')
        if shown and (shown['w'], shown['h']) == (534, 300):  # 1280 x 720 in even numbers
            break
    else:
        pytest.fail(f'mpv shows {shown}')
    assert (shown.get('crop-w', 534), shown.get('crop-h', 300)) == (534, 300) and shown['aspect'] == pytest.approx(
        16 / 9, rel=0.002
    )
    player.command('set_property', 'vf', [])
    time.sleep(0.5)
    assert not status.exists()
    player.command('quit')
    output = player.process.communicate()[0]
    assert not re.search('error|fail|warn', output, re.I), output
    assert player.log.read_text().count('open') == 2  # another size
