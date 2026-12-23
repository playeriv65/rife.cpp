"""What the program for Windows needs to play videos: mpv, a VapourSynth with a Python of its own, the plugin with its model, and the licenses of these parts.

mpv is built under the GPL. Whoever passes it on has to offer its sources as well: docs/windows.md."""

import hashlib
import shutil
import subprocess
import urllib.request
import zipfile

MPV = '20261210', 'afd386480c'  # release of mpv-winbuild-cmake and commit of mpv
PYTHON = '3.13.9'
VAPOURSYNTH = '82'
FFMPEG = 'https://raw.githubusercontent.com/FFmpeg/FFmpeg/n9.1'  # for the text of a license
DOWNLOADS = {
    'mpv.7z': (
        f'https://github.com/shinchiro/mpv-winbuild-cmake/releases/download/{MPV[0]}/mpv-x86_64-{MPV[0]}-git-{MPV[1]}.7z',
        'f91b579ecbbf620c7dcd4de100e5a79589fb5ea224e9d2e95c78c792d5eea63a',
    ),
    'python.zip': (
        f'https://www.python.org/ftp/python/{PYTHON}/python-{PYTHON}-embed-amd64.zip',
        '91d828c2da3a029b41699e918674a0cb379c02cf20dab9c501306885f837402a',
    ),
    'vapoursynth.zip': (
        f'https://github.com/vapoursynth/vapoursynth/releases/download/R{VAPOURSYNTH}/VapourSynth64-Portable-R{VAPOURSYNTH}.zip',
        'f97ea50c4c9f778eeac4bc4e3e43f86fb3b71787371d06e584e0c47f396874ca',
    ),
    'GPL-3.0.txt': (f'{FFMPEG}/COPYING.GPLv3', '8ceb4b9ee5adedde47b31e975c1d90c73ad27b6b165a1dcd80c7c545eb65b903'),
}
PARTS = f"""rife.cpp comes with these programs and libraries. Their licenses are in this folder.

mpv {MPV[1]}, with FFmpeg and further libraries inside      GPL 3.0              GPL-3.0.txt
    https://github.com/mpv-player/mpv, built by https://github.com/shinchiro/mpv-winbuild-cmake (release {MPV[0]})
ModernZ, the controls on the picture                      LGPL 2.1             ModernZ-LICENSE.txt
    https://github.com/Samillion/ModernZ
VapourSynth R{VAPOURSYNTH}                                           LGPL 2.1             VapourSynth-LICENSE.txt
    https://github.com/vapoursynth/vapoursynth
Python {PYTHON}                                             PSF License          Python-LICENSE.txt
    https://www.python.org
FFmpeg, for the tools (folder tools)                      LGPL 2.1             ffmpeg-license.txt
    https://github.com/FFmpeg/FFmpeg, with dav1d (BSD) and libvpl (MIT)
Flutter and packages of Dart                              BSD, MIT, Apache 2.0
    their texts are packed in data/flutter_assets/NOTICES.Z
Microsoft Visual C++ runtime                              its terms allow programs to bring it along
"""


def fetch(folder):
    folder.mkdir(parents=True, exist_ok=True)
    for name, (url, sha256) in DOWNLOADS.items():
        file = folder / name
        if not file.exists():
            urllib.request.urlretrieve(url, file)
        if hashlib.sha256(file.read_bytes()).hexdigest() != sha256:
            raise SystemExit(f'{file} is not the expected file')
    return folder


def add(program, plugin, model, downloads):
    """Adds the folders `player` and `licenses` to the folder of the program."""
    fetch(downloads)
    player, licenses = program / 'player', program / 'licenses'
    licenses.mkdir()
    # Without its d3dcompiler_43.dll, which is Microsoft's and not open source: mpv takes the newer one of Windows
    subprocess.run(
        ['7z', 'x', '-y', f'-o{player}', downloads / 'mpv.7z', 'mpv.exe'], check=True, stdout=subprocess.DEVNULL
    )
    python = player / 'python'
    with zipfile.ZipFile(downloads / 'python.zip') as z:
        z.extractall(python)
    shutil.move(python / 'LICENSE.txt', licenses / 'Python-LICENSE.txt')
    packages = python / 'Lib/site-packages'
    with zipfile.ZipFile(downloads / 'vapoursynth.zip') as z:
        (wheel,) = (n for n in z.namelist() if n.endswith('.whl'))
        z.extract(wheel, downloads)
    with zipfile.ZipFile(downloads / wheel) as z:
        unused = ('.pdb', '.h', '.pyi', 'vspipe.exe', 'vsvfw.dll', 'avscompat.dll')
        z.extractall(packages, [n for n in z.namelist() if not n.endswith(unused)])
        (text,) = (n for n in z.namelist() if n.endswith('COPYING.LESSER'))
        (licenses / 'VapourSynth-LICENSE.txt').write_bytes(z.read(text))
    (search,) = python.glob('python*._pth')
    search.write_text(search.read_text() + 'Lib\\site-packages\n')
    for library in program.glob('*140*.dll'):  # VapourSynth needs more of Microsoft's runtime than Python brings
        for folder in (python, packages / 'vapoursynth'):
            if not (folder / library.name).exists():
                shutil.copy(library, folder)

    plugins = packages / 'vapoursynth/plugins'
    (plugins / 'models').mkdir(parents=True)
    shutil.copy(plugin, plugins)
    shutil.copy(model, plugins / 'models')

    shutil.copy(downloads / 'GPL-3.0.txt', licenses)
    shutil.move(player / 'settings/ModernZ-LICENSE.txt', licenses)
    for text in (program / 'tools').glob('*-license.txt'):
        shutil.move(text, licenses)
    (licenses / 'README.txt').write_text(PARTS, newline='\r\n')
