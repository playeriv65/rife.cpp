"""Puts the packages of a release together: python tools/package.py <parts> <models> <output folder>

<parts> has what the jobs of .github/workflows/release.yml made: the packed panel, and the folders native-<system> with `program` and `plugin`. Prints a table of the
packages with their sizes."""

import re
import shutil
import sys
import tarfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PAPERS = ['README.md', 'LICENSE', 'NOTICE']


def pack(folder, out):
    """An archive with the folder in it; those for Linux keep which files are programs"""
    name = f'{folder.name}.zip' if 'windows' in folder.name else f'{folder.name}.tar.gz'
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
    version = re.search(r'project\(rife VERSION ([\d.]+)', (ROOT / 'CMakeLists.txt').read_text())[1]
    work = out / 'work'
    print('| package | MB |\n|---|---:|')
    for system in ('windows-x64', 'linux-x64'):
        native = parts / f'native-{system}'
        for program in native.glob('*/rife*'):
            program.chmod(0o755)  # the storage between the jobs forgets it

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
        shutil.copytree(native / 'program', whole, dirs_exist_ok=True)

        plugin = work / f'rife.cpp-{version}-mpv-{system}'
        shutil.copytree(native / 'plugin', plugin)
        shutil.copytree(ROOT / 'players/mpv-lazy', plugin / 'mpv-lazy')
        for folder in (whole, plugin):
            shutil.copytree(models, folder / 'models')
            for paper in PAPERS:
                shutil.copy(ROOT / paper, folder)
            pack(folder, out)
    shutil.rmtree(work)


if __name__ == '__main__':
    main()
