"""The player as a person uses it: the panel itself, a real mpv in its window, real mouse and keys. Needs a screen that nobody is using.

  uvx --with psutil,pynput,pillow pytest app/window_test --panel=<RIFE Kit> [--shots=<folder>]

RIFE_MPV and RIFE_PROGRAM name the programs as for the panel, RIFE_FFMPEG the one that makes the videos. mpv is asked for its state over its own connection."""

import json
import os
import time
from pathlib import Path

import desktop
import psutil
import pytest
from desktop import eventually
from panel import Panel, make_clip
from pynput import keyboard, mouse

SECONDS = 20
hand, keys = mouse.Controller(), keyboard.Controller()


@pytest.fixture(scope='session')
def clips(tmp_path_factory):
    folder = tmp_path_factory.mktemp('clips')
    for name in ('a.mkv', 'b.mkv'):
        make_clip(folder / name, seconds=SECONDS)
    return folder


@pytest.fixture
def panel(request, clips, shot, tmp_path, monkeypatch):
    """Plays the first video without new frames; ends with everything closed. Each start has settings and a log of its own: a dialog about new frames that fail or
    about a program that was killed would open as soon as the film is paused, and take mouse and keys"""
    if desktop.MAC:  # everything lies below HOME there, and the address of mpv's socket may have 103 letters
        home = Path(f'/tmp/kit-{os.getpid()}')
        home.symlink_to(tmp_path)
        request.addfinalizer(home.unlink)
        monkeypatch.setenv('HOME', str(home))
        settings = tmp_path / 'Library/Application Support/RIFE Kit'
    else:
        for name in ('APPDATA', 'LOCALAPPDATA') if desktop.WINDOWS else ('XDG_CONFIG_HOME', 'XDG_CACHE_HOME'):
            monkeypatch.setenv(name, str(tmp_path))
        settings = tmp_path / ('RIFE Kit' if desktop.WINDOWS else 'rife-kit')
    settings.mkdir(parents=True)
    (settings / 'panel.json').write_text(json.dumps({'smooth': False, 'sendSpeeds': False}))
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
    time.sleep(0.1)  # a Mac clicks where the mouse was before


def click(at, times=1):
    point(at)
    for _ in range(times):
        hand.click(mouse.Button.left)
        time.sleep(0.1)  # as fast as a hand


def with_held(held, key):
    """As a keyboard makes a > of a ."""
    if desktop.MAC:
        return desktop.with_held(held.name, key)
    with keys.pressed(held):
        keys.tap(key)


def test_the_picture_follows_the_window(panel, shot):
    sizes = {panel.shown()}
    for width, height in (
        ((1000, 600), (820, 500), (900, 560)) if desktop.MAC else ((1300, 860), (820, 600), (1100, 700))
    ):
        desktop.resize(width, height)
        assert eventually(lambda: panel.shown() not in sizes and panel.fills()), (desktop.inside(), panel.shown())
        sizes.add(panel.shown())
    assert panel['display-hidpi-scale'] == desktop.scale()
    shot('resized')


@pytest.mark.skipif(not desktop.WINDOWS, reason='the frame belongs to the window manager')
def test_the_picture_follows_a_dragged_edge(panel, shot):
    """Also before the button is released, when the page is not laid out again yet"""
    window = desktop.frame()
    edge = window.x + window.width - 3, window.y + window.height // 2  # its corner is behind the taskbar in CI
    hand.position = edge
    eventually(lambda: False, 0.3)
    contents = desktop.drags_contents(True)  # off on servers
    hand.press(mouse.Button.left)
    try:
        for step in range(1, 13):
            hand.position = edge[0] - 10 * step, edge[1]
            eventually(lambda: False, 0.03)
        shot('dragged')
        assert desktop.frame().width < window.width - 60

        def together():
            inside, picture = desktop.inside(), desktop.picture()
            right, bottom = inside.at(1, 1)
            return picture and abs(picture.at(1, 0)[0] - right) <= 3 and abs(picture.at(0, 1)[1] - bottom) <= 3

        assert eventually(together, 3), (desktop.inside(), desktop.picture())
    finally:
        hand.release(mouse.Button.left)
        desktop.drags_contents(contents)
    assert eventually(lambda: abs(desktop.frame().width - (window.width - 120)) <= 2), desktop.frame()
    assert eventually(panel.fills), (desktop.inside(), desktop.picture(), panel.shown())


def test_the_mouse_reaches_the_controls(panel, shot):
    picture = desktop.picture()
    middle = picture.at(0.5, 0.5)
    point(middle)
    scale = desktop.scale()
    play = picture.x + round(74 * scale), picture.at(0, -30 * scale)[1]
    white = lambda: max(shot().convert('L').crop((play[0] - 8, play[1] - 8, play[0] + 8, play[1] + 8)).tobytes()) > 200
    assert eventually(white), 'the controls do not reach the picture'
    shot('controls')
    click(play)
    assert eventually(lambda: panel['pause'])
    volume = panel['volume']
    point(middle)
    hand.scroll(0, -2)
    assert eventually(lambda: panel['volume'] < volume)


def test_a_click_on_the_bar_is_quick_and_a_slow_drag_exact(panel, shot):
    """A click goes to the key frame before it, here one every two seconds"""
    picture, scale = desktop.picture(), desktop.scale()
    panel.command('set_property', 'pause', True)

    def on_bar(second):
        edge = 18 * scale
        return round(picture.x + edge + (picture.width - 2 * edge) * second / SECONDS), picture.at(0, -64 * scale)[1]

    point(picture.at(0.5, 0.5))
    point(on_bar(11))
    eventually(lambda: False, 1)
    shot('glance')
    hand.press(mouse.Button.left)
    try:
        assert eventually(lambda: abs(panel['time-pos'] - 10) < 0.05), panel['time-pos']
        for tenths in range(110, 131, 2):
            hand.position = on_bar(tenths / 10)
            eventually(lambda: False, 0.1)
    finally:
        hand.release(mouse.Button.left)
    assert eventually(lambda: abs(panel['time-pos'] - 13) < 0.2), panel['time-pos']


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


def test_the_film_has_the_whole_window_and_stays_where_it_is(panel, shot):
    """The bars go, a panel opens and closes, and neither moves the picture or stops the film"""
    desktop.resize(1100, 700)
    assert eventually(panel.fills)
    picture = desktop.picture()
    assert picture == desktop.inside()
    space = panel['osd-dimensions']
    point(picture.at(0.5, 0.5))
    with_held(keyboard.Key.shift, '/')
    before = panel['time-pos']
    assert eventually(lambda: panel['time-pos'] > before)
    eventually(lambda: False, 1)
    shot('keys')
    assert (desktop.picture(), panel['osd-dimensions']) == (picture, space)
    click(picture.at(0.2, 0.5))  # beside the panel: closes it and does not pause
    eventually(lambda: False, 4)
    shot('bars_gone')
    assert (desktop.picture(), panel['osd-dimensions']) == (picture, space)
    assert not panel['pause']


def test_a_click_pauses_at_once_and_two_leave_it_as_it_was(panel):
    middle = desktop.picture().at(0.5, 0.4)
    point(middle)
    hand.click(mouse.Button.left)
    assert eventually(lambda: panel['pause'])
    eventually(lambda: False, 0.5)
    click(middle)
    assert eventually(lambda: not panel['pause'])
    eventually(lambda: False, 0.5)
    click(middle, 2)
    assert eventually(lambda: panel['fullscreen'] and not panel['pause'])
    eventually(lambda: False, 2)  # macOS hears no key while the window grows
    keys.tap(keyboard.Key.esc)
    assert eventually(lambda: not panel['fullscreen'])


def test_the_menu_of_the_right_button(panel, shot):
    scale = desktop.scale()
    at = desktop.picture().at(0.3, 0.12)  # with room below: else the menu moves up
    point(at)
    hand.click(mouse.Button.right)
    eventually(lambda: False, 1)
    shot('menu')
    assert not panel['pause']
    click((at[0] + round(60 * scale), at[1] + round(20 * scale)))  # its first line
    assert eventually(lambda: panel['pause'])


def test_a_small_window(panel, shot):
    window = desktop.inside()
    with_held(keyboard.Key.cmd if desktop.MAC else keyboard.Key.ctrl, 'p')
    assert eventually(lambda: desktop.inside().width < window.width and panel.fills()), desktop.inside()
    eventually(lambda: False, 1)  # drawn in the new size
    shot('small')
    keys.tap(keyboard.Key.esc)
    assert eventually(lambda: desktop.inside().size == window.size and panel.fills()), (window, desktop.inside())


def test_full_screen(panel, shot):
    window = desktop.inside()
    for enter in (lambda: keys.tap('f'), lambda: click(desktop.picture().at(0.5, 0.4), 2)):
        enter()
        assert eventually(lambda: desktop.picture() == desktop.screen() and panel.shown() == desktop.screen().size), (
            desktop.picture()
        )
        eventually(lambda: False, 1)  # drawn in the new size
        shot('full_screen')
        keys.tap(keyboard.Key.esc)
        assert eventually(lambda: desktop.inside() == window and panel.fills()), (window, desktop.inside())
        eventually(lambda: False, 1)  # macOS hears nothing before its animation ends


SLOW = """//!HOOK MAIN
//!BIND HOOKED
vec4 hook() {
    vec4 sum = vec4(0.0);
    for (int i = 0; i < ROUNDS; i++) sum += HOOKED_tex(HOOKED_pos + vec2(i % 7, i % 5) * HOOKED_pt * 1e-3 + sum.xy * 1e-9);
    return HOOKED_tex(HOOKED_pos) + sum * 1e-9;
}
"""


@pytest.mark.skipif(desktop.MAC, reason='the virtual GPU of a Mac in CI is now quick, now slow')
def test_a_slow_gpu_loses_frames_and_not_the_beat(panel, tmp_path):
    """Where the GPU cannot draw at every refresh of the screen, the film still plays at its speed and with its sound"""
    assert not panel['vf']  # no new frames: here the drawing is slow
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
    with_held(keyboard.Key.shift, '.')
    assert eventually(lambda: (panel['path'] or '').endswith('b.mkv') and panel['time-pos'])
    assert not panel['pause']


@pytest.mark.skipif(desktop.MAC, reason='mpv is in the process of the panel')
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
