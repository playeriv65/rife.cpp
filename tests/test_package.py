"""tools/package.py: what the release holds, and that the texts about it name files that exist."""

import hashlib
import json
import re
import shutil
import struct
import tarfile
import tomllib
import zipfile
from pathlib import Path

import package
import pytest
from conftest import ROOT

ENGINE = '.'.join(re.findall(r'^#define RIFE_VERSION_[A-Z]+ (\d+)$', (ROOT / 'include/rife.h').read_text(), re.M))
SYSTEMS = {
    'windows-x64': 'zip',
    'windows-arm64': 'zip',
    'linux-x64': 'tar.gz',
    'linux-arm64': 'tar.gz',
    'macos-arm64': 'tar.gz',
}
LIBRARIES = SYSTEMS | {'ios': 'tar.gz'}
WHEELS = {s: f'manylinux_2_28_{m}' for s, m in (('linux-x64', 'x86_64'), ('linux-arm64', 'aarch64'))}
WHEELS |= {'windows-x64': 'win_amd64', 'windows-arm64': 'win_arm64', 'macos-arm64': 'macosx_13_0_arm64'}
PLACES = {
    'windows-x64': 'program/rife.exe program/rife-cuda.dll plugin/rifecpp.dll library/bin/rife.dll library/bin/rife-cuda.dll',
    'windows-arm64': 'program/rife.exe library/bin/rife.dll',
    'linux-x64': 'program/rife program/librife-cuda.so plugin/rifecpp.so library/lib/librife.so library/lib/librife-cuda.so',
    'linux-arm64': 'program/rife plugin/rifecpp.so library/lib/librife.so',
    'macos-arm64': 'program/rife program/librife-vulkan.dylib library/lib/librife.dylib library/lib/librife-vulkan.dylib',
    'ios': 'library/iphoneos/librife.dylib',
}


@pytest.fixture
def made(tmp_path):
    """Everything that the jobs before hand over, with files that are only their names"""

    def write(path, text=None):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text or path.name)

    parts, assets = tmp_path / 'parts', tmp_path / 'assets'
    for system, places in PLACES.items():
        for place in places.split():
            write(tmp_path / system / 'native' / place, f'{Path(place).name} for {system}')
        (parts / f'native-{system}').mkdir(parents=True)
        with tarfile.open(parts / f'native-{system}/native.tar', 'w') as t:
            t.add(tmp_path / system / 'native', 'native')
        if system in WHEELS:
            wheel = parts / f'wheel-{system}/rife_cpp-{ENGINE}-py3-none-{WHEELS[system]}.whl'
            wheel.parent.mkdir(parents=True)
            with zipfile.ZipFile(wheel, 'w') as z:
                z.writestr('rife/librife.so', wheel.name)
    write(assets / package.DEFAULT_MODEL)

    work, out = tmp_path / 'work', tmp_path / 'out'
    package.build(parts, assets, work)
    package.take(work, tmp_path / 'unsigned')
    package.pack(parts, work, out)
    unsigned = tmp_path / 'unsigned'
    return {p.name: p for p in out.iterdir()}, {p.relative_to(unsigned).as_posix() for p in unsigned.rglob('*.*')}


def inside(archive):
    if archive.suffix == '.zip':
        names = [n for n in zipfile.ZipFile(archive).namelist() if not n.endswith('/')]
    else:
        with tarfile.open(archive) as t:
            names = [m.name for m in t if not m.isdir()]
    folder = re.sub(r'\.(zip|tar\.gz)$', '', archive.name)
    assert {n.split('/')[0] for n in names} == {folder.replace(f'rife.cpp-{ENGINE}-', 'rife.cpp-')}
    return {n.split('/', 1)[1] for n in names}


def test_what_the_packages_hold(made):
    files, signed = made
    kinds = ('program', 'library', 'mpv', 'update')
    assert set(files) == {
        *(
            f'rife.cpp-{ENGINE}-{kind}-{system}.{end}'
            for kind in kinds
            for system, end in (LIBRARIES if kind == 'library' else SYSTEMS).items()
            if (kind != 'update' or system in package.UPDATED)
            and (kind, system) not in (('mpv', 'windows-arm64'), ('mpv', 'macos-arm64'))
        ),
        package.DEFAULT_MODEL,
        f'rife.cpp-{ENGINE}-cuda-windows-x64.zip',
        f'rife.cpp-{ENGINE}-cuda-linux-x64.tar.gz',
        f'rife.cpp-{ENGINE}-comfyui.zip',
        *(f'rife_cpp-{ENGINE}-py3-none-{tag}.whl' for tag in WHEELS.values()),
    }
    assert signed == {
        *(f'windows-x64/{name}' for name in ('rife.exe', 'rifecpp.dll', 'rife.dll', 'rife-cuda.dll')),
        *(f'windows-arm64/{name}' for name in ('rife.exe', 'rife.dll')),
    }
    papers = {'README.md', 'README.zh.md', 'LICENSE', 'NOTICE', 'files.json', 'models/rife-4.25-lite-enhanced.gguf'}
    for system, own in {
        'windows-x64.zip': {'rife.exe'},
        'windows-arm64.zip': {'rife.exe'},
        'linux-x64.tar.gz': {'rife'},
        'linux-arm64.tar.gz': {'rife'},
        'macos-arm64.tar.gz': {'rife', 'librife-vulkan.dylib'},
    }.items():
        assert inside(files[f'rife.cpp-{ENGINE}-program-{system}']) == papers | own | {'cli.md'}
    parts = {'LICENSE', 'NOTICE', 'files.json'}
    assert files[package.DEFAULT_MODEL].read_text() == package.DEFAULT_MODEL
    for system, end in SYSTEMS.items():
        contents = inside(files[f'rife.cpp-{ENGINE}-library-{system}.{end}'])
        assert not any('cuda' in name or 'vulkan.dylib' in name or name.endswith('.gguf') for name in contents)
    for system, binary in [('windows-x64', 'rife-cuda.dll'), ('linux-x64', 'librife-cuda.so')]:
        assert inside(files[f'rife.cpp-{ENGINE}-cuda-{system}.{SYSTEMS[system]}']) == parts | {binary}
    assert inside(files[f'rife.cpp-{ENGINE}-update-linux-x64.tar.gz']) == parts | {'rife', 'librife-cuda.so'}
    assert inside(files[f'rife.cpp-{ENGINE}-library-ios.tar.gz']) == parts | {'iphoneos/librife.dylib'}
    players = {'players/rifecpp.dll', 'players/MEMC_RIFE_VK.vpy', 'players/rife.lua'}
    windows = {'rife.exe', 'rife-cuda.dll', 'rife.dll'}
    assert inside(files[f'rife.cpp-{ENGINE}-update-windows-x64.zip']) == parts | windows | players | {'LICENSE-GPL'}
    for system in ('linux-x64', 'linux-arm64'):
        assert inside(files[f'rife.cpp-{ENGINE}-mpv-{system}.tar.gz']) == papers | {
            'LICENSE-GPL',
            'rifecpp.so',
            'vapoursynth.md',
        }
    windows = files[f'rife.cpp-{ENGINE}-mpv-windows-x64.zip']
    assert papers | {'LICENSE-GPL', 'rifecpp.dll', 'mpv-lazy/rife.lua'} <= inside(windows)
    with zipfile.ZipFile(windows) as z:
        listed = json.loads(z.read('rife.cpp-mpv-windows-x64/files.json'))
        assert listed['version'] == ENGINE and set(listed['files']) == inside(windows) - {'files.json'}
        for name, of in listed['files'].items():
            data = z.read(f'rife.cpp-mpv-windows-x64/{name}')
            assert of == {'size': len(data), 'sha256': hashlib.sha256(data).hexdigest()}


def test_links_of_a_packed_text_lead_to_its_version(made):
    files, _ = made
    name = 'rife.cpp-program-windows-x64'
    with zipfile.ZipFile(files[f'rife.cpp-{ENGINE}-program-windows-x64.zip']) as z:
        for paper in ('README.md', 'README.zh.md', 'cli.md'):
            text = z.read(f'{name}/{paper}').decode()
            links = re.findall(r'\]\(([^)]+)\)|(?:src|srcset|href)="([^"]+)"', text)
            assert links and all(re.match('https://|#', a or b) for a, b in links), paper
    assert f'https://github.com/playeriv65/rife.cpp/blob/v{ENGINE}/include/rife.h' in text or paper == 'cli.md'
    with zipfile.ZipFile(files[f'rife.cpp-{ENGINE}-comfyui.zip']) as z:
        text = z.read('rife.cpp-comfyui/rife-cpp/README.md').decode()
    assert f'https://github.com/playeriv65/rife.cpp/blob/v{ENGINE}/docs/cuda.md' in text and '](../' not in text


def test_the_notes_name_every_file(made):
    text = (ROOT / 'docs/release_notes.md').read_text(encoding='utf-8').replace('{version}', ENGINE)
    links = re.findall(r'releases/download/([^/]+)/([^)\s]+)', text)
    assert {t for t, _ in links} == {f'v{ENGINE}'} and {f for _, f in links} == {
        f for f in made[0] if '-update-' not in f
    }  # RIFE Kit fetches those by itself


def test_dart_takes_the_libraries_of_a_release(tmp_path, monkeypatch):
    for name in ('include/rife.h', 'dart/lib/src/release.dart', 'dart/pubspec.yaml', 'dart/CHANGELOG.md'):
        (tmp_path / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(ROOT / name, tmp_path / name)
    header = tmp_path / 'include/rife.h'
    header.write_text(re.sub(r'(RIFE_VERSION_MINOR) \d+', r'\1 99', header.read_text()))
    monkeypatch.setattr(package, 'ROOT', tmp_path)
    new = package.version()
    sums = {f'rife.cpp-{new}-library-{system}.{end}': str(n) * 64 for n, (system, end) in enumerate(LIBRARIES.items())}
    android = f'rife.cpp-{new}-program-android-x86_64.tar.gz'  # as a release with another processor has it
    sums[android] = '9' * 64
    (tmp_path / 'sha256sum.txt').write_text(''.join(f'{of}  {name}\n' for name, of in sums.items()))
    package.dart(tmp_path / 'sha256sum.txt')
    package.check()
    text = (tmp_path / 'dart/lib/src/release.dart').read_text()
    assert (
        f"version = '{new}'" in text and all(of in text for of in sums.values()) and text.count('librife.so.0.99') == 2
    )
    assert "'lib/librife.0.99.dylib'" in text and "'iphonesimulator/librife.dylib'" in text
    assert (
        "'android_x64': (\n    'rife.cpp-$version-program-android-x86_64.tar.gz'" in text
        and 'android_arm64' not in text
    )
    (tmp_path / 'dart/pubspec.yaml').write_text('version: 0.1.0\n')
    with pytest.raises(SystemExit, match='pubspec'):
        package.check()


def test_the_python_package_carries_its_licences():
    """The wheel holds the engine and the weights: its metadata names both licences and takes their texts, which lie beside its pyproject.toml"""
    project = tomllib.loads((ROOT / 'python/pyproject.toml').read_text(encoding='utf-8'))['project']
    assert project['license'] == 'Apache-2.0 AND MIT' and project['license-files'] == ['LICENSE', 'NOTICE']
    for paper in project['license-files']:
        assert (ROOT / 'python' / paper).read_bytes() == (ROOT / paper).read_bytes(), paper


@pytest.mark.parametrize('bits', [32, 64])
@pytest.mark.parametrize('align, at, right', [(0x4000, 0x4000, True), (0x1000, 0x4000, False), (0x4000, 0x1000, False)])
def test_android_libraries_fit_pages_of_16_kb(tmp_path, bits, align, at, right):
    """Else a phone with such pages does not load them, and the shop refuses the app."""
    wide = bits == 64
    head = struct.pack('<4sBB10xHHI', b'\x7fELF', bits // 32, 1, 3, 0, 1)
    size = 64 if wide else 52
    head += struct.pack('<QQQIHHH' if wide else '<IIIIHHH', 0, size, 0, 0, size, 56 if wide else 32, 1)
    load = (1, 5, 0, 0, 0, 9, 9, align) if wide else (1, 0, 0, 0, 9, 9, 5, align)
    library = head.ljust(size, b'\0') + struct.pack('<IIQQQQQQ' if wide else '<8I', *load)
    name = 'lib/some/librife_jni.so'
    with zipfile.ZipFile(tmp_path / 'app.apk', 'w') as z:
        info = zipfile.ZipInfo(name)
        info.extra = struct.pack('<HH', 0xD935, at - 30 - len(name) - 4).ljust(at - 30 - len(name), b'\0')
        z.writestr(info, library)
    if right:
        package.pages(tmp_path / 'app.apk')
    else:
        with pytest.raises(SystemExit, match='16 KB'):
            package.pages(tmp_path / 'app.apk')


@pytest.mark.parametrize('features', [0, 1, 2, 3])
def test_arm64_needs_both_branch_protections(features):
    note = struct.pack('<III4sIIII', 4, 16, 5, b'GNU\0', 0xC0000000, 4, features, 0)
    header = struct.pack('<16sHHIQQQIHHHHHH', b'\x7fELF\2\1', 3, 183, 1, 0, 64, 0, 0, 64, 56, 1, 0, 0, 0)
    data = header + struct.pack('<II6Q', 0x6474E553, 4, 120, 0, 0, len(note), len(note), 8) + note
    if features == 3:
        package.protected('librife.so', data)
    else:
        with pytest.raises(SystemExit, match='BTI'):
            package.protected('librife.so', data)


@pytest.mark.parametrize('word, signed', [(0xD503233F, True), (0xD503201F, False)])
def test_arm64_of_linux_signs_returns(word, signed):
    data = struct.pack('<16sHHI', b'\x7fELF\2\1', 3, 183, 1) + struct.pack('<I', word)
    if signed:
        package.signs('librife.so', data)
    else:
        with pytest.raises(SystemExit, match='PAC'):
            package.signs('librife.so', data)
