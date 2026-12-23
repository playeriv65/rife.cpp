"""Puts the packages of a release together, in steps, so that our files can be signed between them:

  python tools/package.py model <folder>                  downloads the model that the packages bring, as models/models.json says
  python tools/package.py build <parts> <assets> <work>   the folder of every package
  python tools/package.py take <work> <unsigned>          copies of our own files for Windows, those that may be signed
  python tools/package.py put <signed> <work>             puts them back, signed
  python tools/package.py pack <parts> <work> <output>    the archives

<parts> has what the jobs of .github/workflows/release.yml made: the packed panel, native-<system>/native.tar with `program`, `plugin` and `library`, and
mpv-windows-x64 with what players/mpv/build_windows.sh makes. <assets> has the model and the demo of RIFE Kit. Prints a table of the packages with their sizes. The Python packages (*.whl) go there as they are."""

import hashlib
import json
import re
import shutil
import sys
import tarfile
import urllib.request
import zipfile
from pathlib import Path

import player

ROOT = Path(__file__).resolve().parents[1]
PAPERS = ['README.md', 'LICENSE', 'NOTICE']
OURS = ['RIFE-Kit.exe', 'rife.exe', 'rifecpp.dll', 'rife.dll']
DEFAULT_MODEL = 'rife-4.25.lite-exits.gguf'
# The demo and its right half by other methods: the name in the release with the models and in the folder `demo`, SHA-256
DEMO = [
    ('tears-of-steel.mp4', 'tears-of-steel.mp4', 'fe6eed2eb85936b752279ec8c5b5a6c20ce5e2868f77b5ae40f3ec3260210f1b'),
    ('tears-of-steel-dis.mp4', 'methods/dis.mp4', '1d58244984454aadf631ca20e20d8c7c573133d15c55d4b8dede37258f15640d'),
    ('tears-of-steel-memc.mp4', 'methods/memc.mp4', '2b3eb032191977476be629bb27813eb6af09db5c9ee4766134a1e826e0e5832f'),
]


def model(folder):
    catalog = json.loads((ROOT / 'models/models.json').read_text(encoding='utf-8'))
    (entry,) = (m for m in catalog['models'] if f'rife-{m["id"]}.gguf' == DEFAULT_MODEL)
    with urllib.request.urlopen(entry['url']) as r:
        data = r.read()
    if (found := hashlib.sha256(data).hexdigest()) != entry['sha256']:
        raise SystemExit(f'{entry["url"]} is another file: {found}')
    (folder / DEFAULT_MODEL).write_bytes(data)


def pack(folder, out):
    """An archive with the folder in it; those for Linux keep which files are programs"""
    name = f'{folder.name}.zip' if 'linux' not in folder.name else f'{folder.name}.tar.gz'
    if name.endswith('.zip'):
        with zipfile.ZipFile(out / name, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
            for p in sorted(folder.rglob('*')):
                z.write(p, p.relative_to(folder.parent))
    else:
        with tarfile.open(out / name, 'w:gz') as t:
            # Not of the user who packed it, whom the reader's computer does not know
            t.add(folder, folder.name, filter=lambda f: f.replace(uid=0, gid=0, uname='root', gname='root', deep=False))
    print(f'| {name} | {(out / name).stat().st_size / 1e6:.1f} |')


def add_demo(program, assets):
    (program / 'demo/methods').mkdir(parents=True)
    for asset, name, checksum in DEMO:
        clip = (assets / asset).read_bytes()
        if (found := hashlib.sha256(clip).hexdigest()) != checksum:
            raise SystemExit(f'{asset} is another file: {found}')
        (program / 'demo' / name).write_bytes(clip)
    (program / 'demo/LICENSE.txt').write_text(player.DEMO, encoding='utf-8', newline='\r\n')


def build(parts, assets, work):
    version = '.'.join(re.findall(r'^#define RIFE_VERSION_[A-Z]+ (\d+)$', (ROOT / 'include/rife.h').read_text(), re.M))
    for system in ('windows-x64', 'linux-x64'):
        shutil.unpack_archive(parts / f'native-{system}/native.tar', work, filter='data')
        native = work / 'native'

        whole = work / f'RIFE-Kit-{version}-{system}'
        # The jobs hand their archives over as they are; a zip arrives unpacked in a folder of its name
        panel = next(p for p in parts.rglob(f'RIFE-Kit-*-{system}.*') if p.is_file() or not list(p.glob(p.name)))
        if panel.is_file():
            shutil.unpack_archive(panel, work / 'panel')
        else:
            shutil.copytree(panel, work / 'panel')
        inside = work / 'panel' / whole.name  # packed with or without its folder
        shutil.move(inside if inside.is_dir() else work / 'panel', whole)
        shutil.rmtree(work / 'panel', ignore_errors=True)
        # One program to start; what it starts itself is in the folders `tools` and `player`
        shutil.copytree(native / 'program', whole / 'tools', dirs_exist_ok=True)
        (whole / 'tools/models').mkdir()
        shutil.copy(assets / DEFAULT_MODEL, whole / 'tools/models')
        add_demo(whole, assets)
        if system == 'windows-x64':
            player.add(whole, parts / 'mpv-windows-x64', native / 'library/bin/rife.dll', version)
            (whole / 'user').mkdir()  # app/lib/src/desktop/folders.dart: all that is written stays in there
            whole = whole.rename(whole.with_name(f'{whole.name}-portable'))

        plugin = work / f'rife.cpp-{version}-mpv-{system}'
        shutil.copytree(native / 'plugin', plugin)
        shutil.copytree(ROOT / 'players/mpv-lazy', plugin / 'mpv-lazy')

        library = work / f'rife.cpp-{version}-library-{system}'
        shutil.copytree(native / 'library', library, symlinks=True)
        shutil.copytree(ROOT / 'example', library / 'example')
        shutil.rmtree(native)
        for folder in (plugin, library):
            (folder / 'models').mkdir()
            shutil.copy(assets / DEFAULT_MODEL, folder / 'models')
        for folder in (whole, plugin, library):
            for paper in PAPERS:
                shutil.copy(ROOT / paper, folder)
    node = work / f'rife.cpp-{version}-comfyui'
    shutil.copytree(ROOT / 'comfyui', node / 'rife-cpp')
    shutil.copy(ROOT / 'LICENSE', node / 'rife-cpp')


def ours(work):
    """Every place of the files for Windows that are built from our own source. SignPath signs no others: not mpv, ffmpeg, Flutter or VapourSynth"""
    return {name: found for name in OURS if (found := sorted(work.rglob(name)))}


def take(work, unsigned):
    unsigned.mkdir(parents=True)
    for name, places in ours(work).items():
        if len({hashlib.sha256(p.read_bytes()).hexdigest() for p in places}) != 1:
            raise SystemExit(f'the copies of {name} differ: {places}')
        shutil.copy(places[0], unsigned)
    if missing := set(OURS) - {p.name for p in unsigned.iterdir()}:
        raise SystemExit(f'not found: {missing}')


def put(signed, work):
    for name, places in ours(work).items():
        for place in places:
            shutil.copy(signed / name, place)


def pack_all(parts, work, out):
    out.mkdir(parents=True, exist_ok=True)
    print('| package | MB |\n|---|---:|')
    (portable,) = work.glob('*-windows-x64-portable')
    version = portable.name.split('-')[2]
    sources = out / f'rife.cpp-{version}-mpv-sources.tar.xz'
    shutil.copy(parts / 'mpv-windows-x64/mpv-sources.tar.xz', sources)  # of the mpv.exe in it
    print(f'| {sources.name} | {sources.stat().st_size / 1e6:.1f} |')
    for folder in sorted(work.iterdir()):
        pack(folder, out)
    for wheel in sorted(parts.rglob('*.whl')):
        shutil.copy(wheel, out)
        print(f'| {wheel.name} | {wheel.stat().st_size / 1e6:.1f} |')


if __name__ == '__main__':
    step, *folders = sys.argv[1:]
    {'model': model, 'build': build, 'take': take, 'put': put, 'pack': pack_all}[step](*map(Path, folders))
