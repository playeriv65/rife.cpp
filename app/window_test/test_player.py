"""The player as a person uses it: the panel itself, a real mpv in its window, real mouse and keys. Needs a screen that nobody is using.

  uvx --with psutil,pynput,pillow pytest app/window_test --panel=<rife-player> [--shots=<folder>]

RIFE_MPV and RIFE_PROGRAM name the programs as for the panel, RIFE_FFMPEG the one that makes the videos. mpv is asked for its state over its own connection."""

import json
import os
import socket
import subprocess
import sys
import time

import desktop
import psutil
import pytest
from desktop import eventually
from pynput import keyboard, mouse

SECONDS = 20
WINDOWS = sys.platform == 'win32'
hand, keys = mouse.Controller(), keyboard.Controller()


def make_clip(file, size='1280x720', seconds=SECONDS):
    """A video on which a counter shows the number of the frame"""
    subprocess.run(
        [os.environ.get('RIFE_FFMPEG', 'ffmpeg'), '-v', 'error', '-f', 'lavfi', '-i', f'testsrc2=size={size}:rate=24:duration={seconds}',
         '-f', 'lavfi', '-i', f'sine=duration={seconds}', '-c:v', 'libx264', '-g', '48', file],
        check=True,
    )  # fmt: skip
    return file


@pytest.fixture(scope='session')
def clips(tmp_path_factory):
    folder = tmp_path_factory.mktemp('clips')
    for name in ('a.mkv', 'b.mkv'):
        make_clip(folder / name)
    return folder


class Panel:
    def __init__(self, program, video):
        self.process = psutil.Popen([program, str(video)])
        self.player = eventually(self._player)
        assert self.player, 'the panel did not start mpv'
        address = next(a.split('=', 1)[1] for a in self.player.cmdline() if a.startswith('--input-ipc-server='))
        self.connect(address)

    def _player(self):
        for p in self.process.children(recursive=True):
            try:
                if any(a.startswith('--input-ipc-server=') for a in p.cmdline()) and 'mpv' in p.name():
                    return p
            except psutil.NoSuchProcess:
                pass
        return None

    def connect(self, address):
        def attempt():
            try:
                if WINDOWS:
                    self.write = self.read = open(address, 'r+b', buffering=0)  # noqa: SIM115
                else:
                    s = socket.socket(socket.AF_UNIX)
                    s.connect(address)
                    self.write, self.read = s.makefile('wb', buffering=0), s.makefile('rb')
                return True
            except OSError:
                return False

        assert eventually(attempt)
        self.command('disable_event', 'all')

    def command(self, *command):
        self.write.write(json.dumps({'command': command}).encode() + b'\n')
        while True:
            answer = json.loads(self.read.readline())
            if 'error' in answer:
                return answer.get('data')

    def __getitem__(self, name):
        return self.command('get_property', name)

    def stop(self):
        for process in (self.process, self.player):
            if process.is_running():
                process.kill()
        psutil.wait_procs([self.process, self.player], 5)

    def shown(self):
        """The size at which mpv draws"""
        d = self['osd-dimensions']
        return d['w'], d['h']

    def fills(self):
        """Whether mpv's window ends at the right and bottom edge of ours and mpv draws in its size"""
        window, picture = desktop.inside(), desktop.picture()
        return (
            picture
            and picture.at(1, 1)[0] == window.at(1, 1)[0]
            and picture.y == window.y
            and self.shown() == picture.size
        )


@pytest.fixture
def panel(request, clips, shot):
    """Plays the first video; ends with everything closed"""
    p = Panel(request.config.getoption('panel'), clips / 'a.mkv')
    desktop.resize(960, 720)  # the screen of CI is small
    if not eventually(lambda: p.fills() and p['time-pos'], 30):
        shot('not_ready')
        pytest.fail(f'{desktop.inside()} {desktop.picture()} {p.shown()} {p["path"]}')
    yield p
    p.stop()


def point(at):
    hand.position = (at[0] - 3, at[1])
    hand.position = at


def click(at, times=1):
    point(at)
    hand.click(mouse.Button.left, times)


def test_the_picture_follows_the_window(panel, shot):
    sizes = {panel.shown()}
    for width, height in ((1300, 860), (820, 600), (1100, 700)):
        desktop.resize(width, height)
        assert eventually(lambda: panel.shown() not in sizes and panel.fills()), (desktop.inside(), panel.shown())
        sizes.add(panel.shown())
    assert panel['display-hidpi-scale'] == desktop.scale()
    shot('resized')


def test_the_mouse_reaches_the_controls(panel, shot):
    picture = desktop.picture()
    middle = picture.at(0.5, 0.5)
    point(middle)
    assert eventually(lambda: panel['mouse-pos']['hover'])
    where = panel['mouse-pos']
    assert abs(where['x'] - picture.width / 2) <= 1 and abs(where['y'] - picture.height / 2) <= 1
    play = picture.x + 38 * desktop.scale(), picture.at(0, -32 * desktop.scale())[1]
    point(play)
    eventually(lambda: False, 1)
    shot('controls')
    click(play)
    assert eventually(lambda: panel['pause'])
    volume = panel['volume']
    point(middle)
    hand.scroll(0, -2)
    assert eventually(lambda: panel['volume'] < volume)


def test_keys_work_wherever_the_mouse_is(panel):
    for at in (desktop.picture().at(0.5, 0.5), desktop.inside().at(0.02, 0.98)):
        point(at)
        for paused in (True, False):
            keys.tap(keyboard.Key.space)
            assert eventually(lambda paused=paused: panel['pause'] == paused)
    keys.tap(keyboard.Key.space)
    panel.command('seek', 2, 'absolute+exact')
    keys.tap(keyboard.Key.right)
    assert eventually(lambda: panel['time-pos'] > 6)
    keys.tap('m')
    assert eventually(lambda: panel['mute'])


def test_full_screen(panel, shot):
    window = desktop.inside()
    for enter in (lambda: keys.tap('f'), lambda: click(desktop.picture().at(0.5, 0.4), 2)):
        enter()
        assert eventually(lambda: desktop.picture() == desktop.screen() and panel.shown() == desktop.screen().size), (
            desktop.picture()
        )
        shot('full_screen')
        keys.tap(keyboard.Key.esc)
        assert eventually(lambda: desktop.inside() == window and panel.fills()), (window, desktop.inside())


SLOW = """//!HOOK MAIN
//!BIND HOOKED
vec4 hook() {
    vec4 sum = vec4(0.0);
    for (int i = 0; i < ROUNDS; i++) sum += HOOKED_tex(HOOKED_pos + vec2(i % 7, i % 5) * HOOKED_pt * 1e-3 + sum.xy * 1e-9);
    return HOOKED_tex(HOOKED_pos) + sum * 1e-9;
}
"""


def test_a_slow_gpu_loses_frames_and_not_the_beat(panel, tmp_path):
    """Where the GPU cannot draw at every refresh of the screen, the film still plays at its speed and with its sound"""
    keys.tap(keyboard.Key.tab)  # no new frames: here the drawing is slow
    assert eventually(lambda: not panel['vf'])
    panel.command('set', 'display-fps-override', '100')

    def play(seconds):
        """Seconds of film and lost frames in so many seconds"""
        before = panel['time-pos'], panel['frame-drop-count'], time.monotonic()
        eventually(lambda: False, seconds)
        return (panel['time-pos'] - before[0]) / (time.monotonic() - before[2]), panel['frame-drop-count'] - before[1]

    for rounds in (4, 16, 64, 256, 1024):
        shader = tmp_path / f'slow{rounds}.glsl'
        shader.write_text(SLOW.replace('ROUNDS', str(rounds)))
        panel.command('set', 'glsl-shaders', str(shader))
        if play(1.5)[1] >= 5:
            break
    speed, lost = play(5)
    assert lost >= 10, 'the drawing was not slow enough'
    assert speed > 0.95 and abs(panel['avsync']) < 0.1, (rounds, speed, lost, panel['avsync'])


def test_the_end_of_a_video(panel, shot):
    panel.command('seek', SECONDS - 1, 'absolute')
    assert eventually(lambda: panel['eof-reached'])
    assert panel['path'].endswith('a.mkv') and panel.fills()
    shot('end')
    with keys.pressed(keyboard.Key.shift):  # as a keyboard makes a >
        keys.tap('.')
    assert eventually(lambda: (panel['path'] or '').endswith('b.mkv') and panel['time-pos'])
    assert not panel['pause']


def test_a_crash_of_mpv_leaves_the_panel(panel, shot):
    panel.player.kill()
    assert eventually(lambda: desktop.picture() is None)
    eventually(lambda: False, 1)
    assert panel.process.is_running()
    shot('crashed')


@pytest.mark.parametrize('end', ['closed', 'killed'])
def test_mpv_ends_with_the_panel(panel, end):
    desktop.close() if end == 'closed' else panel.process.kill()
    assert psutil.wait_procs([panel.process, panel.player], 10)[1] == []
