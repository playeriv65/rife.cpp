"""Puts the packages of a release together, in steps, so that our files can be signed between them. <what> is `engine` or `kit`: both have versions and releases of their own.

  python tools/package.py tag <what>                             the tag of its release, by the version in include/rife.h or app/pubspec.yaml
  python tools/package.py model <folder>                         downloads the model that the packages bring, as models/models.json says
  python tools/package.py build <what> <parts> <assets> <work>   the folder of every package
  python tools/package.py take <what> <work> <unsigned>          copies of our own files for Windows, those that may be signed
  python tools/package.py put <what> <signed> <work>             puts them back, signed
  python tools/package.py pack <what> <parts> <work> <output>    the archives

<parts> has what the jobs of .github/workflows/native.yml and app.yml made: native-<system>/native.tar with `program`, `plugin` and `library` (and `kit`, the library of our player), the Python packages
(*.whl), and for the Kit the packed panel and mpv-windows-x64 with what players/mpv/build_windows.sh makes. <assets> has the model, and the demo of RIFE Kit. Prints a table of the packages with their sizes."""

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
SYSTEMS = 'windows-x64', 'linux-x64'
REPOSITORY = 'https://github.com/playeriv65/rife.cpp'
OURS = {
    'engine': ['rife.exe', 'rifecpp.dll', 'rife.dll', 'rife-cuda.dll'],
    'kit': ['RIFE-Kit.exe', 'rife.exe', 'rife-kit.dll', 'rife-cuda.dll', 'rifecpp.dll'],
}
DEFAULT_MODEL = 'rife-4.25.lite-exits.gguf'
# The demo: the name in the release with the models and in the folder `demo`, SHA-256
DEMO = 'tears-of-steel.mp4', 'daa30fba4399e71b007fb34c183b7f469399f8eb8d3b793d0785ba8781a131c2'


def version(what):
    if what == 'engine':
        header = (ROOT / 'include/rife.h').read_text(encoding='utf-8')
        return '.'.join(re.findall(r'^#define RIFE_VERSION_[A-Z]+ (\d+)$', header, re.M))
    return re.search(r'^version: *([\d.]+)', (ROOT / 'app/pubspec.yaml').read_text(encoding='utf-8'), re.M)[1]


def tag(what):
    return {'engine': 'v', 'kit': 'kit-v'}[what] + version(what)


def checksum(data):
    return hashlib.sha256(data).hexdigest()


def model(folder):
    catalog = json.loads((ROOT / 'models/models.json').read_text(encoding='utf-8'))
    (entry,) = (m for m in catalog['models'] if f'rife-{m["id"]}.gguf' == DEFAULT_MODEL)
    with urllib.request.urlopen(entry['url']) as r:
        data = r.read()
    if (found := checksum(data)) != entry['sha256']:
        raise SystemExit(f'{entry["url"]} is another file: {found}')
    (folder / DEFAULT_MODEL).write_bytes(data)


def archive(folder, out):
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
    name, expected = DEMO
    clip = (assets / name).read_bytes()
    if (found := checksum(clip)) != expected:
        raise SystemExit(f'{name} is another file: {found}')
    (program / 'demo').mkdir()
    (program / 'demo' / name).write_bytes(clip)
    (program / 'demo/LICENSE.txt').write_text(player.DEMO, encoding='utf-8', newline='\r\n')


def add_paper(path, to, what):
    """A text of the repository: its links lead to the same version there"""
    base = f'{REPOSITORY}/blob/{tag(what)}/'

    def there(link):
        place = (path.parent / link[2].split('#')[0]).resolve().relative_to(ROOT).as_posix()
        anchor = link[2][link[2].index('#') :] if '#' in link[2] else ''
        return (
            link[1]
            + (base.replace('/blob/', '/raw/') if place.endswith(('.svg', '.jpg')) else base)
            + place
            + anchor
            + link[3]
        )

    text = path.read_text(encoding='utf-8')
    for kind in (r'(\]\()(?!https?://|#)([^)\s]+)(\))', r'((?:src|srcset|href)=")(?!https?://|#)([^"]+)(")'):
        text = re.sub(kind, there, text)
    to.write_text(text, encoding='utf-8', newline='\n')


def finish(folder, models, assets, what):
    """What every package needs: the model and the papers"""
    models.mkdir()
    shutil.copy(assets / DEFAULT_MODEL, models)
    for paper in ('README.md', 'README.zh.md'):
        add_paper(ROOT / paper, folder / paper, what)
    for paper in ('LICENSE', 'NOTICE'):
        shutil.copy(ROOT / paper, folder)


def engine(native, system, assets, work):
    name = f'rife.cpp-{version("engine")}'
    program, plugin, library = (work / f'{name}-{kind}-{system}' for kind in ('program', 'mpv', 'library'))
    shutil.copytree(native / 'program', program)
    add_paper(ROOT / 'docs/cli.md', program / 'cli.md', 'engine')
    shutil.copytree(native / 'plugin', plugin)
    add_paper(ROOT / 'vapoursynth/README.md', plugin / 'vapoursynth.md', 'engine')
    if system == 'windows-x64':  # mpv-lazy is an mpv for Windows
        shutil.copytree(ROOT / 'players/mpv-lazy', plugin / 'mpv-lazy')
    shutil.copytree(native / 'library', library, symlinks=True)
    shutil.copytree(ROOT / 'example', library / 'example')
    for folder in (program, plugin, library):
        finish(folder, folder / 'models', assets, 'engine')


def kit(native, system, parts, assets, work):
    whole = work / f'RIFE-Kit-{version("kit")}-{system}'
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
    finish(whole, whole / 'tools/models', assets, 'kit')
    add_demo(whole, assets)
    if system == 'windows-x64':
        # What `rife player.setup` puts into the players of others
        players = whole / 'tools/players'
        shutil.copytree(native / 'plugin', players)
        for name in ('MEMC_RIFE_VK.vpy', 'rife.lua'):
            shutil.copy(ROOT / 'players/mpv-lazy' / name, players)
        player.add(whole, parts / 'mpv-windows-x64', native / 'kit/rife-kit.dll', version('kit'))
        (whole / 'user').mkdir()  # app/lib/src/desktop/folders.dart: all that is written stays in there
        whole.rename(whole.with_name(f'{whole.name}-portable'))


def build(what, parts, assets, work):
    for system in SYSTEMS:
        shutil.unpack_archive(parts / f'native-{system}/native.tar', work, filter='data')
        native = work / 'native'
        if what == 'engine':
            engine(native, system, assets, work)
        else:
            kit(native, system, parts, assets, work)
        shutil.rmtree(native)
    if what == 'engine':
        node = work / f'rife.cpp-{version("engine")}-comfyui'
        shutil.copytree(ROOT / 'comfyui', node / 'rife-cpp', ignore=shutil.ignore_patterns('__pycache__'))
        for paper in ('LICENSE', 'NOTICE'):
            shutil.copy(ROOT / paper, node / 'rife-cpp')


def ours(what, work):
    """Every place of the files for Windows that are built from our own source. SignPath signs no others: not mpv, ffmpeg, Flutter or VapourSynth"""
    return {name: found for name in OURS[what] if (found := sorted(work.rglob(name)))}


def take(what, work, unsigned):
    unsigned.mkdir(parents=True)
    for name, places in ours(what, work).items():
        if len({checksum(p.read_bytes()) for p in places}) != 1:
            raise SystemExit(f'the copies of {name} differ: {places}')
        shutil.copy(places[0], unsigned)
    if missing := set(OURS[what]) - {p.name for p in unsigned.iterdir()}:
        raise SystemExit(f'not found: {missing}')


def put(what, signed, work):
    for name, places in ours(what, work).items():
        for place in places:
            shutil.copy(signed / name, place)


def pack(what, parts, work, out):
    out.mkdir(parents=True, exist_ok=True)
    print('| package | MB |\n|---|---:|')
    for folder in sorted(work.iterdir()):
        archive(folder, out)
    if what == 'engine':
        others = {p: p.name for p in sorted(parts.rglob('*.whl'))}
    else:  # of the mpv.exe in it, whose license asks for them
        others = {parts / 'mpv-windows-x64/mpv-sources.tar.xz': f'RIFE-Kit-{version("kit")}-mpv-sources.tar.xz'}
    for file, name in others.items():
        shutil.copy(file, out / name)
        print(f'| {name} | {file.stat().st_size / 1e6:.1f} |')


if __name__ == '__main__':
    step, *rest = sys.argv[1:]
    if step == 'tag':
        print(tag(*rest))
    elif step == 'model':
        model(Path(*rest))
    else:
        what, *folders = rest
        {'build': build, 'take': take, 'put': put, 'pack': pack}[step](what, *map(Path, folders))
