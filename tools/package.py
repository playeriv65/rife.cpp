"""Puts the packages of a release together: python tools/package.py <parts> <models> <output folder>

<parts> has what the jobs of .github/workflows/release.yml made: the packed panel, and native-<system>/native.tar with `program`, `plugin` and `library`. Prints a
table of the packages with their sizes. The Python packages (*.whl) go there as they are."""

import re
import shutil
import sys
import tarfile
import zipfile
from pathlib import Path

import player

ROOT = Path(__file__).resolve().parents[1]
PAPERS = ['README.md', 'LICENSE', 'NOTICE']
PLAYER_MODEL = 'rife-4.25.lite-exits.gguf'


def pack(folder, out):
    """An archive with the folder in it; those for Linux keep which files are programs"""
    name = f'{folder.name}.zip' if 'linux' not in folder.name else f'{folder.name}.tar.gz'
    if name.endswith('.zip'):
        with zipfile.ZipFile(out / name, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
            for p in sorted(folder.rglob('*')):
                z.write(p, p.relative_to(folder.parent))
    else:
        with tarfile.open(out / name, 'w:gz') as t:
            t.add(folder, folder.name)
    print(f'| {name} | {(out / name).stat().st_size / 1e6:.1f} |')


def main():
    parts, models, out = map(Path, sys.argv[1:])
    version = '.'.join(re.findall(r'^#define RIFE_VERSION_[A-Z]+ (\d+)$', (ROOT / 'include/rife.h').read_text(), re.M))
    work = out / 'work'
    print('| package | MB |\n|---|---:|')
    for system in ('windows-x64', 'linux-x64'):
        shutil.unpack_archive(parts / f'native-{system}/native.tar', work, filter='data')
        native = work / 'native'

        whole = work / f'rife.cpp-{version}-{system}'
        # The jobs hand their archives over as they are; a zip arrives unpacked in a folder of its name
        panel = next(p for p in parts.rglob(f'rife.cpp-*-{system}.*') if p.is_file() or not list(p.glob(p.name)))
        if panel.is_file():
            shutil.unpack_archive(panel, work / 'panel')
        else:
            shutil.copytree(panel, work / 'panel')
        inside = work / 'panel' / whole.name  # packed with or without its folder
        shutil.move(inside if inside.is_dir() else work / 'panel', whole)
        shutil.rmtree(work / 'panel', ignore_errors=True)
        # One program to start; what it starts itself is in the folders `tools` and `player`
        shutil.copytree(native / 'program', whole / 'tools', dirs_exist_ok=True)
        shutil.copytree(models, whole / 'tools/models')
        if system == 'windows-x64':
            player.add(whole, native / 'plugin/rifecpp.dll', models / PLAYER_MODEL, work / 'downloads')
            (whole / 'user').mkdir()  # app/lib/src/desktop/folders.dart: everything that is written stays in there
            whole = whole.rename(whole.with_name(f'{whole.name}-portable'))

        plugin = work / f'rife.cpp-{version}-mpv-{system}'
        shutil.copytree(native / 'plugin', plugin)
        shutil.copytree(ROOT / 'players/mpv-lazy', plugin / 'mpv-lazy')

        library = work / f'rife.cpp-{version}-library-{system}'
        shutil.copytree(native / 'library', library, symlinks=True)
        shutil.copytree(ROOT / 'example', library / 'example')
        shutil.rmtree(native)
        for folder in (whole, plugin, library):
            if folder != whole:
                shutil.copytree(models, folder / 'models')
            for paper in PAPERS:
                shutil.copy(ROOT / paper, folder)
            pack(folder, out)
    node = work / f'rife.cpp-{version}-comfyui'
    shutil.copytree(ROOT / 'comfyui', node / 'rife-cpp')
    shutil.copy(ROOT / 'LICENSE', node / 'rife-cpp')
    pack(node, out)
    for wheel in sorted(parts.rglob('*.whl')):
        shutil.copy(wheel, out)
        print(f'| {wheel.name} | {wheel.stat().st_size / 1e6:.1f} |')
    shutil.rmtree(work)


if __name__ == '__main__':
    main()
