"""The player as a person uses it: the panel itself, a real mpv in its window, real mouse and keys. Needs a screen that nobody is using.

  uvx --with psutil,pynput,pillow pytest app/window_test --panel=<RIFE Kit> [--shots=<folder>]

RIFE_MPV and RIFE_PROGRAM name the programs as for the panel, RIFE_FFMPEG the one that makes the videos. mpv is asked for its state over its own connection."""

import time
from pathlib import Path

import desktop
import psutil
import pytest
from desktop import eventually
from panel import Panel, make_clip
from PIL import ImageChops, ImageStat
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
    for _ in range(times):
        hand.click(mouse.Button.left)
        time.sleep(0.1)  # as fast as a hand


def shifted(key):
    """As a keyboard makes a >"""
    with keys.pressed(keyboard.Key.shift):
        keys.tap(key)


def test_the_picture_follows_the_window(panel, shot):
    sizes = {panel.shown()}
    for width, height in ((1300, 860), (820, 600), (1100, 700)):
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
    keys.tap(keyboard.Key.tab)  # the places of the film's own frames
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
    shifted('/')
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
    with keys.pressed(keyboard.Key.ctrl):
        keys.tap('p')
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


def demo_of(program):
    return Path(program).parent / 'demo/tears-of-steel.mp4'


def compares(program, shot, name, seconds):
    """Opens the demo and compares it with a key, in the window and in full screen; new frames have to begin within so many seconds"""
    p = Panel(program, demo_of(program))
    try:
        assert eventually(lambda: p.fills() and p['time-pos'], 30)
        assert p['loop-file'] == 'inf'
        point(desktop.picture().at(0.5, 0.5))
        keys.tap('c')  # brings new frames with it, also where the user has turned them off
        assert eventually(lambda: int(p.new_frames().get('made', 0)) > 0, seconds), p.new_frames()
        assert p['vf-metadata/rife']['compare'] == 'film'
        for size in ('window', 'full_screen'):
            assert p.halves(shot), size
            shot(f'{name}_{size}')
            keys.tap('f')
            eventually(lambda: False, 2)
        # At 5 s there is a frame of the film, which all of them show as it is
        p.command('set_property', 'pause', True)
        film = None
        for method in (None, 'dis', 'memc'):
            if method:
                keys.tap('c')
                assert eventually(lambda by=method: p['vf-metadata/rife']['compare'] == by), p['vf-metadata/rife']
            p.command('seek', 5, 'absolute+exact')
            eventually(lambda: False, 5)
            shot(f'{name}_{method or "film"}')
            picture = p.halves(shot)
            assert picture
            film = film or picture
            right = (film.width // 2 + 4, film.height // 4, film.width, film.height)
            assert max(ImageStat.Stat(ImageChops.difference(film.crop(right), picture.crop(right))).mean) < 6, method
        p.command('set_property', 'pause', False)
        keys.tap('c')
        assert eventually(lambda: p['vf-metadata/rife']['compare'] == 'no'), p['vf-metadata/rife']
    finally:
        p.stop()


def test_the_demo_is_compared_with_itself(request, shot):
    program = request.config.getoption('panel')
    if not demo_of(program).exists():
        pytest.skip('the packages have the demo')
    compares(program, shot, 'demo', 60)


def test_the_end_of_a_video(panel, shot):
    panel.command('seek', SECONDS - 1, 'absolute')
    assert eventually(lambda: panel['eof-reached'])
    assert panel['path'].endswith('a.mkv') and panel.fills()
    shot('end')
    shifted('.')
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
