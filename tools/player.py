"""What the program for Windows needs to play videos: our mpv (players/mpv), the library with its model, and the licenses of these parts."""

import re
import shutil
from pathlib import Path

RECIPE = Path(__file__).resolve().parents[1] / 'players/mpv'
PARTS = """RIFE Kit comes with these programs and libraries. Their licenses are in this folder.

mpv.exe, built from source for RIFE Kit under the LGPL 2.1 or later, with small changes. Everything that it was built from,
with the changes and the recipe, is in RIFE-Kit-{version}-mpv-sources.tar.xz beside this package:
    https://github.com/playeriv65/rife.cpp/releases
{mpv}
FFmpeg, for the tools in the folder tools (LGPL 2.1), with dav1d (BSD) and libvpl (MIT)
    https://github.com/FFmpeg/FFmpeg
Flutter and packages of Dart (BSD, MIT, Apache 2.0)
    their texts are packed in data/flutter_assets/NOTICES.Z
VapourSynth R72 (LGPL 2.1), https://github.com/vapoursynth/vapoursynth, and Python 3.12 (PSF License), https://www.python.org,
for PotPlayer. They are in tools/players/potplayer, their licenses in the folder rife-kit/licenses there
Microsoft Visual C++ runtime
    its terms allow programs to bring it along

{demo}"""
# The credit is worded as https://mango.blender.org/sharing asks for it
DEMO = """demo/tears-of-steel.mp4, 10 seconds of the film Tears of Steel
    (CC) Blender Foundation | mango.blender.org
    Creative Commons Attribution 3.0: https://creativecommons.org/licenses/by/3.0/
    Changed: an excerpt, half as large as the film in 4K, encoded again, without sound
"""


def sources():
    """Name, version, license and address of everything in mpv.exe"""
    listed = (RECIPE / 'sources.txt').read_text().split('# Only for Android')[0]
    lines = (line for line in listed.splitlines() if not line.startswith('#'))
    return [re.split(r' {2,}', line) for line in lines]


def add(program, mpv, library, version):
    """Adds what plays to the folder of the program, and all licenses. mpv: what players/mpv/build_windows.sh made; the model is in tools/models."""
    player, licenses = program / 'player', program / 'licenses'
    shutil.copytree(mpv / 'licenses', licenses)
    shutil.copy(mpv / 'mpv.exe', player)
    shutil.copy(library, player)
    # Only for an mpv of the system, which needs VapourSynth
    (player / 'settings/rife.vpy').unlink()
    for text in (program / 'tools').glob('*-license.txt'):
        shutil.move(text, licenses)
    listed = '\n'.join(f'    {name} {number}, {license}: {address}' for name, number, license, address in sources())
    (licenses / 'README.txt').write_text(
        PARTS.format(version=version, mpv=listed, demo=DEMO), encoding='utf-8', newline='\r\n'
    )
