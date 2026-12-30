"""The packages for Windows as a person uses them: unpack or install, open a video, see new frames, remove. On the machine of CI, or another one without RIFE Kit:

pytest app/window_test/test_package.py --portable=<zip> --setup=<installer> [--no-gpu]"""

import json
import os
import re
import subprocess
import threading
import time
import zipfile
from pathlib import Path

import desktop
import psutil
import pytest
from desktop import eventually
from panel import Panel, make_clip
from pynput import keyboard
from test_player import keys

winreg = pytest.importorskip('winreg', reason='packages for Windows')

ROAMING, LOCAL, TEMP = (Path(os.environ[name]) for name in ('APPDATA', 'LOCALAPPDATA', 'TEMP'))
START_MENU = ROAMING / 'Microsoft/Windows/Start Menu/Programs/RIFE Kit.lnk'
DESKTOP = Path.home() / 'Desktop/RIFE Kit.lnk'
UNINSTALL = r'Software\Microsoft\Windows\CurrentVersion\Uninstall'
OPEN_WITH = r'Software\Classes\Applications\RIFE-Kit.exe'


def key_exists(path):
    try:
        winreg.OpenKey(winreg.HKEY_CURRENT_USER, path).Close()
        return True
    except OSError:
        return False


def installed():
    """How Windows lists us: name, version and folder of every entry"""
    found = []
    with winreg.CreateKey(winreg.HKEY_CURRENT_USER, UNINSTALL) as entries:
        for i in range(winreg.QueryInfoKey(entries)[0]):
            with winreg.OpenKey(entries, winreg.EnumKey(entries, i)) as entry:
                try:
                    if winreg.QueryValueEx(entry, 'DisplayName')[0] == 'RIFE Kit':
                        found.append([winreg.QueryValueEx(entry, n)[0] for n in ('DisplayVersion', 'InstallLocation')])
                except FileNotFoundError:
                    pass
    return found


def user_path():
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, 'Environment') as key:
        try:
            return [p for p in winreg.QueryValueEx(key, 'Path')[0].split(';') if p]
        except FileNotFoundError:
            return []


def traces():
    """Everything of ours outside of the program's folder"""
    folders = [
        base / name for base in (ROAMING, LOCAL) for name in ('RIFE Kit', 'mpv', 'vapoursynth', 'com.playeriv65')
    ]
    links = [START_MENU, DESKTOP]
    temp = [p for p in TEMP.iterdir() if p.name.startswith(('rife', 'mpv'))]
    return (
        [str(p) for p in folders + links + temp if p.exists()] + installed() + [k for k in [OPEN_WITH] if key_exists(k)]
    )


class Windows:
    """Watches for windows that open, however shortly, beside that of the program"""

    def __enter__(self):
        self.known, self.new, self.watching = set(desktop.top_windows()), {}, True
        self.thread = threading.Thread(target=self._watch)
        self.thread.start()
        return self

    def _watch(self):
        while self.watching:
            for window, what in desktop.top_windows().items():
                if window not in self.known and what[0] != 'FLUTTER_RUNNER_WIN32_WINDOW':
                    self.new[window] = what
            time.sleep(0.005)

    def __exit__(self, *_):
        self.watching = False
        self.thread.join()


@pytest.fixture(scope='module')
def clip(tmp_path_factory):
    return make_clip(tmp_path_factory.mktemp('video') / '一部 film.mkv', '320x180', 400)


def plays(program, clip, shot, name, gpu):
    """Opens a video as Explorer does when it is dropped on the program: it plays, with a GPU new frames appear and Tab turns them off, nothing else opens."""
    with Windows() as others:
        p = Panel(program, clip)
        try:
            begin = time.monotonic()
            # At once, while the network is made ready beside it: on the CPU of this test that takes some minutes
            assert eventually(lambda: p.fills() and (p['time-pos'] or 0) > 1, 30), (p.shown(), p['time-pos'])
            assert Path(p['path']) == clip
            source = p['container-fps']
            if gpu:
                works = eventually(lambda: int(p.new_frames().get('made', 0)) > 0, 280)
                print(name, 'makes new frames after', round(time.monotonic() - begin), 's', p.new_frames())
                assert works
                assert float(p.new_frames()['fps']) > 1.9 * source
            shot(f'{name}_plays')
            keys.tap(keyboard.Key.tab)  # no new frames: kept among the settings
            assert eventually(lambda: abs((p['estimated-vf-fps'] or 0) - source) < 1, 30), p['estimated-vf-fps']
            desktop.close()
            assert psutil.wait_procs([p.process, p.player], 20)[1] == []
        finally:
            p.stop()
    assert not others.new, others.new


def names_of(file):
    """Product, version and company in the properties of a file"""
    ask = f"(Get-Item -LiteralPath '{file}').VersionInfo | Select ProductName, ProductVersion, CompanyName | ConvertTo-Json"
    answer = subprocess.run(['powershell', '-NoProfile', '-Command', ask], capture_output=True, text=True, check=True)
    return tuple((v or '').strip() for v in json.loads(answer.stdout).values())


def test_our_files_say_what_they_are_and_nothing_is_non_free(request, tmp_path):
    zipfile.ZipFile(request.config.getoption('portable')).extractall(tmp_path)
    (folder,) = tmp_path.iterdir()
    setup = Path(request.config.getoption('setup'))
    version = setup.name.split('-')[2]
    find = lambda name: next(folder.rglob(name))
    assert {names_of(p) for p in (find('RIFE-Kit.exe'), setup)} == {('RIFE Kit', version, 'playeriv65')}
    header = (Path(__file__).parents[2] / 'include/rife.h').read_text(encoding='utf-8')
    engine = '.'.join(re.findall(r'^#define RIFE_VERSION_[A-Z]+ (\d+)$', header, re.M))  # has versions of its own
    assert {names_of(find(name)) for name in ('rife.exe', 'rife.dll')} == {('rife.cpp', engine, 'playeriv65')}
    built = subprocess.run([folder / 'tools/ffmpeg.exe', '-hide_banner', '-buildconf'], capture_output=True, text=True)
    assert '--enable-libdav1d' in built.stdout and 'nonfree' not in built.stdout and 'gpl' not in built.stdout
    assert not list(folder.rglob('d3dcompiler*'))
    papers = {p.name for p in (folder / 'licenses').iterdir()}
    assert 'Blender Foundation' in (folder / 'licenses/README.txt').read_text(encoding='utf-8')
    assert {'mpv-LICENSE.LGPL.txt', 'ffmpeg-COPYING.LGPLv2.1.txt', 'README.txt'} <= papers
    # Python and VapourSynth come only for PotPlayer, in the folder that `player.setup` copies from (tools/package.py, add_runtime)
    runtime = folder / 'tools/players/potplayer'
    assert not [
        p.name
        for p in folder.rglob('*')
        if ('python' in p.name.lower() or 'vapoursynth' in p.name.lower()) and runtime not in p.parents
    ]


def test_portable(request, clip, tmp_path, shot):
    clean, place = traces(), tmp_path / '解压 here'
    zipfile.ZipFile(request.config.getoption('portable')).extractall(place)
    (folder,) = place.iterdir()
    assert [p.name for p in folder.iterdir() if p.suffix in ('.exe', '.bat', '.cmd')] == ['RIFE-Kit.exe']
    assert not list(folder.rglob('*.bat')) and not list(folder.rglob('*.cmd'))
    gpu = not request.config.getoption('no_gpu')
    plays(folder / 'RIFE-Kit.exe', clip, shot, 'portable', gpu)
    # The choice of the user is kept, in the folder
    assert json.loads((folder / 'user/panel.json').read_text())['smooth'] is False
    assert traces() == clean


def test_installer(request, clip, tmp_path, shot):
    setup, clean, folder = request.config.getoption('setup'), traces(), tmp_path / '选的 place'
    silent = ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART']
    install = [
        setup,
        *silent,
        f'/DIR={folder}',
        '/TASKS=desktopicon,openwith,addtopath',
        f'/LOG={tmp_path / "setup.log"}',
    ]
    subprocess.run(install, check=True, timeout=300)
    program = folder / 'RIFE-Kit.exe'
    assert program.exists() and START_MENU.exists() and DESKTOP.exists() and key_exists(OPEN_WITH)
    ((version, location),) = installed()
    assert version in Path(setup).name and Path(location) == folder
    assert not (folder / 'user').exists()
    assert (folder / 'demo/tears-of-steel.mp4').exists()
    assert user_path()[-1] == str(folder / 'tools')

    plays(program, clip, shot, 'installed', not request.config.getoption('no_gpu'))
    assert json.loads((ROAMING / 'RIFE Kit/panel.json').read_text())['smooth'] is False

    # Over an older version: its files go, the settings stay, there is one entry
    old = folder / 'player/of an older version.dll'
    old.touch()
    subprocess.run([setup, *silent], check=True, timeout=300)
    assert not old.exists() and program.exists() and len(installed()) == 1
    assert (ROAMING / 'RIFE Kit/panel.json').exists()

    uninstall = [folder / 'unins000.exe', *silent]
    subprocess.run([*uninstall, '/DELETESETTINGS'], check=True, timeout=300)
    assert eventually(lambda: not folder.exists(), 30), list(folder.rglob('*'))[:20]
    assert traces() == clean


def test_settings_survive_an_uninstall(request, tmp_path):
    settings = ROAMING / 'RIFE Kit/panel.json'
    settings.parent.mkdir(exist_ok=True)
    settings.write_text('{}')
    silent = ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART']
    subprocess.run([request.config.getoption('setup'), *silent, f'/DIR={tmp_path / "x"}', '/TASKS='], check=True)
    assert START_MENU.exists() and not DESKTOP.exists() and not key_exists(OPEN_WITH)
    subprocess.run([tmp_path / 'x/unins000.exe', *silent], check=True)
    assert eventually(lambda: not (tmp_path / 'x').exists(), 30)
    assert settings.exists()
    settings.unlink()
    settings.parent.rmdir()
