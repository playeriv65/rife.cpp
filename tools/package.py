"""Puts the packages of a release together, in steps, so that our files can be signed between them.

  python tools/package.py tag                              the tag of the release, by the version in include/rife.h
  python tools/package.py model <folder>                   downloads the model that the packages bring, as models/models.json says
  python tools/package.py build <parts> <models> <work>    the folder of every package
  python tools/package.py take <work> <unsigned>           copies of our own files for Windows, those that may be signed
  python tools/package.py put <signed> <work>              puts them back, signed
  python tools/package.py pack <parts> <work> <output>     the archives
  python tools/package.py dart <sha256sum.txt>             the Dart package takes the libraries of this version, by the list of its release
  python tools/package.py pages <aar or apk>...            whether its libraries run on phones with memory pages of 16 KB, and those for ARM64 are protected
  python tools/package.py protected <library or program>... whether those for Android on ARM64 check returns and jumps (PAC, BTI)
  python tools/package.py check                            whether the files of the Dart package name one version, and none that is still to come

<parts> has what the jobs of .github/workflows/native.yml made: native-<system>/native.tar with `program`, `plugin` and `library`, and the Python packages (*.whl). Prints a table of the packages with their
sizes."""

import hashlib
import json
import re
import shutil
import struct
import sys
import tarfile
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SYSTEMS = 'windows-x64', 'windows-arm64', 'linux-x64', 'linux-arm64', 'macos-arm64', 'ios'
UPDATED = 'windows-x64', 'linux-x64'  # where RIFE Kit replaces its engine by itself (docs/release.md)
REPOSITORY = 'https://github.com/playeriv65/rife.cpp'
OURS = {
    'windows-x64': ('rife.exe', 'rifecpp.dll', 'rife.dll', 'rife-cuda.dll'),
    'windows-arm64': ('rife.exe', 'rife.dll'),
}
DEFAULT_MODEL = 'rife-4.25-lite-enhanced-20261223.gguf'
# Its name in the packages, where the weights of a later day take its place: programs of others name our files one by one
PACKED_MODEL = 'rife-4.25-lite-enhanced.gguf'
# The libraries that the build hook of the Dart package takes, by its name of the target: the package and the file in it. {abi} as in cmake/install.cmake
DART = {
    'ios_arm64': ('ios', 'iphoneos/librife.dylib'),
    'ios_arm64_simulator': ('ios', 'iphonesimulator/librife.dylib'),
    'linux_arm64': ('linux-arm64', 'lib/librife.so.{abi}'),
    'linux_x64': ('linux-x64', 'lib/librife.so.{abi}'),
    'macos_arm64': ('macos-arm64', 'lib/librife.{abi}.dylib'),
    'windows_arm64': ('windows-arm64', 'bin/rife.dll'),
    'windows_x64': ('windows-x64', 'bin/rife.dll'),
}
# Dart's names of Android's processors. Which of them have a library, the list of the release says
ANDROID = {'arm64': 'arm64', 'armeabi-v7a': 'arm', 'x86_64': 'x64'}


def version():
    header = (ROOT / 'include/rife.h').read_text(encoding='utf-8')
    return '.'.join(re.findall(r'^#define RIFE_VERSION_[A-Z]+ (\d+)$', header, re.M))


def ending(name):
    return '.tar.gz' if re.search(r'\b(linux|macos|ios)\b', name) else '.zip'


def tag():
    return 'v' + version()


def update_file(system):
    return f'rife.cpp-{version()}-update-{system}' + ending(system)


def checksum(data):
    return hashlib.sha256(data).hexdigest()


def model(folder):
    catalog = json.loads((ROOT / 'models/models.json').read_text(encoding='utf-8'))
    (entry,) = (m for m in catalog['models'] if m['url'].endswith(f'/{DEFAULT_MODEL}'))
    with urllib.request.urlopen(entry['url']) as r:
        data = r.read()
    if (found := checksum(data)) != entry['sha256']:
        raise SystemExit(f'{entry["url"]} is another file: {found}')
    (folder / DEFAULT_MODEL).write_bytes(data)


def list_files(folder):
    """files.json: size and SHA-256 of every other file, for programs that bring some of them along"""
    files = {
        p.relative_to(folder).as_posix(): {'size': p.stat().st_size, 'sha256': checksum(p.read_bytes())}
        for p in sorted(folder.rglob('*'))
        if p.is_file()
    }
    text = json.dumps({'version': version(), 'files': files}, indent=2)
    (folder / 'files.json').write_text(text + '\n', encoding='utf-8', newline='\n')


def archive(folder, name, out):
    """An archive with the folder in it; those for Linux and macOS keep which files are programs"""
    name += ending(name)
    if name.endswith('.zip'):
        with zipfile.ZipFile(out / name, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
            for p in sorted(folder.rglob('*')):
                z.write(p, p.relative_to(folder.parent))
    else:
        with tarfile.open(out / name, 'w:gz') as t:
            # Not of the user who packed it, whom the reader's computer does not know
            t.add(folder, folder.name, filter=lambda f: f.replace(uid=0, gid=0, uname='root', gname='root', deep=False))
    print(f'| {name} | {(out / name).stat().st_size / 1e6:.1f} |')


def add_paper(path, to):
    """A text of the repository: its links lead to the same version there"""
    base = f'{REPOSITORY}/blob/{tag()}/'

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


def finish(folder, assets=None):
    if assets:
        (folder / 'models').mkdir()
        shutil.copy(assets / DEFAULT_MODEL, folder / 'models' / PACKED_MODEL)
    for paper in ('README.md', 'README.zh.md'):
        add_paper(ROOT / paper, folder / paper)
    for paper in ('LICENSE', 'NOTICE'):
        shutil.copy(ROOT / paper, folder)


def packages(native, system, assets, work):
    program, plugin, library = (work / f'rife.cpp-{kind}-{system}' for kind in ('program', 'mpv', 'library'))
    shutil.copytree(native / 'library', library, symlinks=True)
    if system == 'ios':  # for the build of an app, which brings the model itself
        for paper in ('LICENSE', 'NOTICE'):
            shutil.copy(ROOT / paper, library)
        return
    shutil.copytree(ROOT / 'example', library / 'example')
    finish(library)
    shutil.copytree(native / 'program', program)
    if system == 'macos-arm64':
        (library / 'lib/librife-vulkan.dylib').unlink()
    if system in ('windows-x64', 'linux-x64'):
        binary = Path('bin/rife-cuda.dll' if system == 'windows-x64' else 'lib/librife-cuda.so')
        cuda = work / f'rife.cpp-cuda-{system}'
        cuda.mkdir()
        (program / binary.name).rename(cuda / binary.name)
        (library / binary).unlink()
        for paper in ('LICENSE', 'NOTICE'):
            shutil.copy(ROOT / paper, cuda)
    add_paper(ROOT / 'docs/cli.md', program / 'cli.md')
    finish(program, assets)
    if system in ('macos-arm64', 'windows-arm64'):  # VapourSynth does not exist for Windows on ARM
        return
    shutil.copytree(native / 'plugin', plugin)
    add_paper(ROOT / 'vapoursynth/README.md', plugin / 'vapoursynth.md')
    if system == 'windows-x64':  # mpv-lazy is an mpv for Windows
        shutil.copytree(ROOT / 'players/mpv-lazy', plugin / 'mpv-lazy')
    finish(plugin, assets)
    shutil.copy(ROOT / 'LICENSE-GPL', plugin)
    for paper, note in (
        (
            'README.md',
            'You may use the VapourSynth plugin, its built-in engine, the mpv-lazy scripts and their source code under either Apache-2.0 or GPL-2.0-or-later, with a Windows runtime exception in NOTICE. All other licenses stay unchanged.',
        ),
        (
            'README.zh.md',
            'VapourSynth 插件、内置引擎、mpv-lazy 脚本及其源码可任选 Apache-2.0 或 GPL-2.0-or-later，Windows 运行库例外见 NOTICE。其他部分的许可证保持不变。',
        ),
    ):
        with (plugin / paper).open('a', encoding='utf-8', newline='\n') as f:
            f.write(f'\n{note}\n')


def update(native, system, work):
    """Keep CUDA with its matching engine in the signed update, even when the previous installation had a different one.

    What changes of RIFE Kit with a newer engine, and no more: `rife`, the library that our mpv opens, and what goes into the players of others
    """
    folder = work / f'rife.cpp-update-{system}'
    shutil.copytree(native / 'program', folder)
    if system == 'windows-x64':
        shutil.copy(ROOT / 'LICENSE-GPL', folder)
        shutil.copy(native / 'library/bin/rife.dll', folder)
        (folder / 'players').mkdir()
        for file in (
            native / 'plugin/rifecpp.dll',
            *(ROOT / 'players/mpv-lazy' / n for n in ('MEMC_RIFE_VK.vpy', 'rife.lua')),
        ):
            shutil.copy(file, folder / 'players')
    for paper in ('LICENSE', 'NOTICE'):
        shutil.copy(ROOT / paper, folder)


def build(parts, assets, work):
    for system in SYSTEMS:
        shutil.unpack_archive(parts / f'native-{system}/native.tar', work, filter='data')
        if system == 'linux-arm64':
            for file in sorted(p for p in (work / 'native').rglob('*') if p.is_file()):
                signs(file.name, file.read_bytes())
        packages(work / 'native', system, assets, work)
        if system in UPDATED:
            update(work / 'native', system, work)
        shutil.rmtree(work / 'native')
    shutil.copy(assets / DEFAULT_MODEL, work)
    node = work / 'rife.cpp-comfyui'
    shutil.copytree(ROOT / 'comfyui', node / 'rife-cpp', ignore=shutil.ignore_patterns('__pycache__'))
    add_paper(ROOT / 'comfyui/README.md', node / 'rife-cpp/README.md')
    for paper in ('LICENSE', 'NOTICE'):
        shutil.copy(ROOT / paper, node / 'rife-cpp')


def ours(work):
    """Every place of the files for Windows that are built from our own source, by <system>/<name>. SignPath signs no others"""
    found = {f'{s}/{name}': sorted(work.glob(f'*-{s}/**/{name}')) for s, names in OURS.items() for name in names}
    if missing := [name for name, places in found.items() if not places]:
        raise SystemExit(f'not found: {missing}')
    return found


def take(work, unsigned):
    for name, places in ours(work).items():
        if len({checksum(p.read_bytes()) for p in places}) != 1:
            raise SystemExit(f'the copies of {name} differ: {places}')
        (unsigned / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(places[0], unsigned / name)


def put(signed, work):
    for name, places in ours(work).items():
        for place in places:
            shutil.copy(signed / name, place)


def pack(parts, work, out):
    out.mkdir(parents=True, exist_ok=True)
    print('| package | MB |\n|---|---:|')
    shutil.copy(work / DEFAULT_MODEL, out)
    print(f'| {DEFAULT_MODEL} | {(out / DEFAULT_MODEL).stat().st_size / 1e6:.1f} |')
    for folder in sorted(p for p in work.iterdir() if p.is_dir()):
        list_files(folder)
        # The version is only in the name of the archive, not in those of what it holds
        archive(folder, folder.name.replace('rife.cpp-', f'rife.cpp-{version()}-'), out)
    for file in sorted(parts.rglob('*.whl')):
        if file.name.endswith('linux_2_28_aarch64.whl'):
            with zipfile.ZipFile(file) as z:
                for entry in z.namelist():
                    signs(f'{file.name}: {entry}', z.read(entry))
        shutil.copy(file, out / file.name)
        print(f'| {file.name} | {file.stat().st_size / 1e6:.1f} |')


def dart(sums):
    of = dict(reversed(line.split()) for line in sums.read_text(encoding='utf-8').splitlines())
    new = version()
    major, minor, _ = new.split('.')
    release, about, changes = (ROOT / 'dart' / f for f in ('lib/src/release.dart', 'pubspec.yaml', 'CHANGELOG.md'))
    text = re.sub(r"(?<=version = ')[^']+", new, release.read_text(encoding='utf-8'))
    abi, entries = major if major != '0' else f'0.{minor}', ''
    android = re.compile(rf'rife\.cpp-{re.escape(new)}-program-android-(.+)\.tar\.gz')
    targets = {t: (f'-library-{s}' + ending(f'-{s}'), file) for t, (s, file) in DART.items()}
    for found in filter(None, map(android.fullmatch, of)):
        targets[f'android_{ANDROID[found[1]]}'] = f'-program-android-{found[1]}.tar.gz', 'lib/librife.so'
    for target, (name, file) in sorted(targets.items()):
        lines = f'rife.cpp-$version{name}', of[f'rife.cpp-{new}{name}'], file.format(abi=abi)
        entries += f"  '{target}': (\n" + ''.join(f"    '{line}',\n" for line in lines) + '  ),\n'
    text = re.sub(r'(?s)(?<=archives = \{\n).*(?=\};)', lambda _: entries, text)
    release.write_text(text, encoding='utf-8', newline='\n')
    text = re.sub(r'(?m)^version: .*', f'version: {new}', about.read_text(encoding='utf-8'))
    about.write_text(text, encoding='utf-8', newline='\n')
    text = changes.read_text(encoding='utf-8')
    if f'## {new}\n' not in text:
        changes.write_text(f'## {new}\n\n- The libraries of rife.cpp {new}.\n\n{text}', encoding='utf-8', newline='\n')


def check():
    """Everything else takes its version from include/rife.h when it is built. Dart follows after a release, as it names the checksums of that"""
    places = {
        'lib/src/release.dart': r"version = '([^']+)'",
        'pubspec.yaml': r'(?m)^version: (.+)$',
        'CHANGELOG.md': r'## (.+)',
    }
    found = {name: re.search(at, (ROOT / 'dart' / name).read_text(encoding='utf-8'))[1] for name, at in places.items()}
    number = lambda text: [int(n) for n in text.split('.')]
    if len(set(found.values())) != 1 or number(found['pubspec.yaml']) > number(version()):
        raise SystemExit(f'the versions in dart/ do not agree, include/rife.h has {version()}: {found}')


ARM64 = 183  # e_machine of ELF


def arm64(data):
    return data[:5] == b'\x7fELF\2' and struct.unpack_from('<H', data, 18)[0] == ARM64


def segments(data):
    """The program headers of an ELF file, of 32 or 64 bits: type, ..., alignment"""
    wide = data[4] == 2
    (first,) = struct.unpack_from('<Q' if wide else '<I', data, 32 if wide else 28)
    size, count = struct.unpack_from('<HH', data, 54 if wide else 42)
    return [struct.unpack_from('<IIQQQQQQ' if wide else '<8I', data, first + i * size) for i in range(count)]


def protected(name, data):
    """A file for Android on ARM64 has to be marked for BTI and PAC, which the linker does only if every object in it is"""
    if not arm64(data):
        return
    features = 0
    for kind, _, at, _, _, size, *_ in segments(data):
        if kind != 0x6474E553:  # PT_GNU_PROPERTY: one note with the properties, each padded to 8 bytes
            continue
        here = at + 16
        while here < at + size:
            tag, length = struct.unpack_from('<II', data, here)
            if tag == 0xC0000000:  # GNU_PROPERTY_AARCH64_FEATURE_1_AND
                (features,) = struct.unpack_from('<I', data, here + 8)
            here += 8 + (length + 7 & ~7)
    if features & 3 != 3:
        raise SystemExit(f'{name}: not marked for BTI and PAC')


def signs(name, data):
    """The files for Linux on ARM64 sign return addresses (PAC). No mark says so beside zig's runtime of C++, so the instruction is looked for"""
    if arm64(data) and not any(
        word in (0xD503233F, 0xD503237F) for (word,) in struct.iter_unpack('<I', data[: len(data) & ~3])
    ):
        raise SystemExit(f'{name}: no return address is signed (PAC)')


def protect(*files):
    for file in files:
        protected(file.name, file.read_bytes())


def pages(*files):
    """What Android asks for: every part of a library that is loaded, and its place in an app that does not compress it, begin at a multiple of 16 KB"""
    page = 1 << 14
    for file in files:
        with zipfile.ZipFile(file) as z, file.open('rb') as raw:
            for entry in (e for e in z.infolist() if e.filename.endswith('.so')):
                data = z.read(entry)
                protected(f'{file.name}: {entry.filename}', data)
                least = min(p[7] for p in segments(data) if p[0] == 1)  # PT_LOAD: its alignment
                raw.seek(entry.header_offset + 26)
                at = entry.header_offset + 30 + sum(struct.unpack('<HH', raw.read(4)))
                if least % page or (file.suffix == '.apk' and entry.compress_type == zipfile.ZIP_STORED and at % page):
                    raise SystemExit(
                        f'{file}: {entry.filename} does not fit pages of 16 KB: parts at {least}, in the file at {at}'
                    )
                print(
                    f'{file.name}: {entry.filename}, {len(data)} bytes, {entry.compress_size} in the file, fits pages of 16 KB'
                )


if __name__ == '__main__':
    step, *folders = sys.argv[1:]
    if step == 'tag':
        print(tag())
    else:
        {
            'model': model,
            'build': build,
            'take': take,
            'put': put,
            'pack': pack,
            'dart': dart,
            'pages': pages,
            'protected': protect,
            'check': check,
        }[step](*map(Path, folders))
