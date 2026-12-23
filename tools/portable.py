"""One folder for trying everything on a Windows computer: panel, program, plugin, default model and an mpv with VapourSynth, nothing to install.

  python tools/portable.py <folder with the packages of release.yml> <output folder>

For private use: mpv is under the GPL, and a release with it would have to come with its sources."""

import hashlib
import re
import shutil
import subprocess
import sys
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PARTS = {
    'mpv.7z': (
        'https://github.com/shinchiro/mpv-winbuild-cmake/releases/download/20261210/mpv-x86_64-20261210-git-afd386480c.7z',
        'f91b579ecbbf620c7dcd4de100e5a79589fb5ea224e9d2e95c78c792d5eea63a',
    ),
    'python.zip': (
        'https://www.python.org/ftp/python/3.13.9/python-3.13.9-embed-amd64.zip',
        '91d828c2da3a029b41699e918674a0cb379c02cf20dab9c501306885f837402a',
    ),
    'vapoursynth.zip': (
        'https://github.com/vapoursynth/vapoursynth/releases/download/R82/VapourSynth64-Portable-R82.zip',
        'f97ea50c4c9f778eeac4bc4e3e43f86fb3b71787371d06e584e0c47f396874ca',
    ),
}
DEFAULT_MODEL = 'rife-4.25.lite-exits.gguf'

PLAY = r"""@echo off
rem Opens the player: drop a video into its window, or onto this file. Tab turns the new frames off and on, Shift+Tab shows what happens, 1 to 5 set the
rem quality. Everything that is written stays in this folder.
set "DATA=%~dp0player\data"
if not exist "%DATA%" mkdir "%DATA%"
set "APPDATA=%DATA%" & set "LOCALAPPDATA=%DATA%" & set "TEMP=%DATA%" & set "TMP=%DATA%"
set "VSSCRIPT_PATH=%~dp0player\python\Lib\site-packages\vapoursynth\vsscript.dll"
start "" "%~dp0player\mpv.exe" --player-operation-mode=pseudo-gui %*
"""
PANEL = r"""@echo off
rem The panel for whole files. Everything that is written stays in this folder.
set "DATA=%~dp0player\data"
if not exist "%DATA%" mkdir "%DATA%"
set "APPDATA=%DATA%" & set "LOCALAPPDATA=%DATA%" & set "TEMP=%DATA%" & set "TMP=%DATA%"
start "" "%~dp0rife-panel.exe"
"""
MPV = """# The times of every part that was played: player/data/rife-times.log
vo=gpu-next
hwdec=auto-copy
vd-queue-enable=yes
keep-open=yes
"""
KEYS = """TAB script-binding rife/switch
Shift+TAB script-binding rife/status
1 script-message-to rife quality fastest
2 script-message-to rife quality fast
3 script-message-to rife quality balanced
4 script-message-to rife quality high
5 script-message-to rife quality best
"""


def fetch(folder):
    folder.mkdir(parents=True, exist_ok=True)
    for name, (url, sha256) in PARTS.items():
        file = folder / name
        if not file.exists():
            urllib.request.urlretrieve(url, file)
        if hashlib.sha256(file.read_bytes()).hexdigest() != sha256:
            raise SystemExit(f'{file} is not the expected file')
    return folder


def main():
    packages, out = map(Path, sys.argv[1:])
    parts, trial = fetch(out / 'parts'), out / 'rife.cpp'
    for package in ('[0-9]*-windows-x64', '[0-9]*-mpv-windows-x64'):
        (archive,) = (p for p in packages.glob(f'rife.cpp-{package}.zip') if ('mpv' in p.name) == ('mpv' in package))
        zipfile.ZipFile(archive).extractall(out / 'unpacked')
    whole = next(p for p in (out / 'unpacked').iterdir() if 'mpv' not in p.name)
    plugin = next(p for p in (out / 'unpacked').iterdir() if 'mpv' in p.name)
    shutil.move(whole, trial)
    for model in (trial / 'models').iterdir():
        if model.name != DEFAULT_MODEL:
            model.unlink()

    player = trial / 'player'
    subprocess.run(['7z', 'x', '-y', f'-o{player}', parts / 'mpv.7z'], check=True, stdout=subprocess.DEVNULL)
    for unused in ('installer', 'doc', 'updater.bat', 'mpv-register.bat', 'mpv-unregister.bat'):
        path = player / unused
        shutil.rmtree(path) if path.is_dir() else path.unlink()

    python = player / 'python'
    zipfile.ZipFile(parts / 'python.zip').extractall(python)
    packages_folder = python / 'Lib/site-packages'
    with zipfile.ZipFile(parts / 'vapoursynth.zip') as z:
        (wheel,) = (n for n in z.namelist() if n.endswith('.whl'))
        z.extract(wheel, out / 'unpacked')
    with zipfile.ZipFile(out / 'unpacked' / wheel) as z:
        z.extractall(packages_folder, [n for n in z.namelist() if not n.endswith(('.pdb', '.h', '.pyi'))])
    (search,) = python.glob('python*._pth')
    search.write_text(search.read_text() + 'Lib\\site-packages\n')
    for library in trial.glob('*140*.dll'):  # VapourSynth needs more of Microsoft's runtime than Python brings
        if not (python / library.name).exists():
            shutil.copy(library, python)
            shutil.copy(library, packages_folder / 'vapoursynth')

    plugins = packages_folder / 'vapoursynth/plugins'
    shutil.copy(plugin / 'rifecpp.dll', plugins)
    (plugins / 'models').mkdir()
    shutil.copy(trial / 'models' / DEFAULT_MODEL, plugins / 'models')
    script = (plugin / 'mpv-lazy/MEMC_RIFE_VK.vpy').read_text(encoding='utf-8')
    script, n = re.subn(
        r'^Log = .*$', 'import os\nLog = os.environ["LOCALAPPDATA"] + "/rife-times.log"', script, flags=re.M
    )
    assert n == 1
    settings = player / 'portable_config'
    (settings / 'vs').mkdir(parents=True)
    (settings / 'vs/MEMC_RIFE_VK.vpy').write_text(script, encoding='utf-8')
    (settings / 'scripts').mkdir()
    shutil.copy(plugin / 'mpv-lazy/rife.lua', settings / 'scripts')
    (settings / 'mpv.conf').write_text(MPV)
    (settings / 'input.conf').write_text(KEYS)
    (trial / 'play.bat').write_text(PLAY, newline='\r\n')
    (trial / 'panel.bat').write_text(PANEL, newline='\r\n')
    shutil.rmtree(out / 'unpacked')

    files = [p for p in trial.rglob('*') if p.is_file()]
    archive = shutil.make_archive(out / 'rife.cpp-trial-windows-x64', 'zip', out, trial.name)
    unpacked, packed = sum(p.stat().st_size for p in files) / 1e6, Path(archive).stat().st_size / 1e6
    print(f'{trial}: {len(files)} files, {unpacked:.0f} MB; {archive}: {packed:.0f} MB')


if __name__ == '__main__':
    main()
