"""tools/package.py: what the release of the engine and that of RIFE Kit hold, and that the texts about them name files that exist."""

import hashlib
import io
import json
import re
import tarfile
import zipfile

import package
import pytest
from conftest import ROOT

ENGINE = '.'.join(re.findall(r'^#define RIFE_VERSION_[A-Z]+ (\d+)$', (ROOT / 'include/rife.h').read_text(), re.M))
KIT = re.search(r'^version: *([\d.]+)', (ROOT / 'app/pubspec.yaml').read_text(), re.M)[1]
SYSTEMS = {'windows-x64': 'zip', 'linux-x64': 'tar.gz', 'linux-arm64': 'tar.gz'}
WHEELS = {s: f'manylinux_2_28_{m}' for s, m in (('linux-x64', 'x86_64'), ('linux-arm64', 'aarch64'))}
WHEELS['windows-x64'] = 'win_amd64'
PLACES = {
    'windows-x64': 'program/rife.exe program/rife-cuda.dll plugin/rifecpp.dll library/bin/rife.dll library/bin/rife-cuda.dll',
    'linux-x64': 'program/rife program/librife-cuda.so plugin/rifecpp.so library/lib/librife.so library/lib/librife-cuda.so',
    'linux-arm64': 'program/rife plugin/rifecpp.so library/lib/librife.so',
}


@pytest.fixture
def made(tmp_path, monkeypatch):
    """Everything that the jobs before hand over, with files that are only their names"""

    def write(path, text=None):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text or path.name)

    parts, assets = tmp_path / 'parts', tmp_path / 'assets'
    for system, places in PLACES.items():
        for place in places.split():
            write(tmp_path / system / 'native' / place)
        (parts / f'native-{system}').mkdir(parents=True)
        with tarfile.open(parts / f'native-{system}/native.tar', 'w') as t:
            t.add(tmp_path / system / 'native', 'native')
        write(parts / f'wheel-{system}/rife_cpp-{ENGINE}-py3-none-{WHEELS[system]}.whl')
        if 'arm64' in system:  # RIFE Kit is not made for it
            continue
        panel = parts / f'RIFE-Kit-{KIT}-{system}.{SYSTEMS[system]}'  # a folder: the jobs' archives arrive unpacked
        write(panel / ('RIFE-Kit.exe' if 'windows' in system else 'RIFE-Kit'))
        write(panel / 'player/settings/rife.vpy')
    for name in ('mpv.exe', 'mpv-sources.tar.xz', 'licenses/mpv.txt'):
        write(parts / 'mpv-windows-x64' / name)
    for name in ('manifest.json', 'files/models.json', 'files/model.gguf'):
        write(parts / 'extension' / name)
    write(assets / package.DEFAULT_MODEL)
    write(assets / package.DEMO[0])
    monkeypatch.setattr(package, 'DEMO', (package.DEMO[0], package.checksum((assets / package.DEMO[0]).read_bytes())))

    wheel = io.BytesIO()
    with zipfile.ZipFile(wheel, 'w') as z:
        for name in package.WHEEL[1]:
            z.writestr(name, name)
    small = {}
    for address, (_, places) in package.RUNTIME.items():
        file = assets / address.rsplit('/', 1)[1]
        with zipfile.ZipFile(file, 'w') as z:
            for name in places:
                z.writestr(name, name)
            if 'vapoursynth' in address:
                z.writestr(package.WHEEL[0], wheel.getvalue())
        small[address] = package.checksum(file.read_bytes()), places
    monkeypatch.setattr(package, 'RUNTIME', small)

    def make(what):
        work, out = tmp_path / f'{what}-work', tmp_path / f'{what}-out'
        package.build(what, parts, assets, work)
        package.take(what, work, tmp_path / f'{what}-unsigned')
        package.pack(what, parts, work, out)
        return {p.name: p for p in out.iterdir()}, {p.name for p in (tmp_path / f'{what}-unsigned').iterdir()}

    return make


def inside(archive):
    if archive.suffix == '.zip':
        names = [n for n in zipfile.ZipFile(archive).namelist() if not n.endswith('/')]
    else:
        with tarfile.open(archive) as t:
            names = [m.name for m in t if not m.isdir()]
    folder = re.sub(r'\.(zip|tar\.gz)$', '', archive.name)
    assert {n.split('/')[0] for n in names} == {folder.replace(f'rife.cpp-{ENGINE}-', 'rife.cpp-')}
    return {n.split('/', 1)[1] for n in names}


def test_the_engine_comes_without_the_kit(made):
    files, signed = made('engine')
    kinds = ('program', 'library', 'mpv')
    assert set(files) == {
        *(f'rife.cpp-{ENGINE}-{kind}-{system}.{end}' for kind in kinds for system, end in SYSTEMS.items()),
        f'rife.cpp-{ENGINE}-comfyui.zip',
        *(f'rife_cpp-{ENGINE}-py3-none-{tag}.whl' for tag in WHEELS.values()),
    }
    assert signed == {'rife.exe', 'rifecpp.dll', 'rife.dll', 'rife-cuda.dll'}
    papers = {'README.md', 'README.zh.md', 'LICENSE', 'NOTICE', 'files.json', 'models/rife-4.25-lite-enhanced.gguf'}
    for system, own in {
        'windows-x64.zip': {'rife.exe', 'rife-cuda.dll'},
        'linux-x64.tar.gz': {'rife', 'librife-cuda.so'},
        'linux-arm64.tar.gz': {'rife'},
    }.items():
        assert inside(files[f'rife.cpp-{ENGINE}-program-{system}']) == papers | own | {'cli.md'}
    for system in ('linux-x64', 'linux-arm64'):
        assert inside(files[f'rife.cpp-{ENGINE}-mpv-{system}.tar.gz']) == papers | {'rifecpp.so', 'vapoursynth.md'}
    windows = files[f'rife.cpp-{ENGINE}-mpv-windows-x64.zip']
    assert 'mpv-lazy/rife.lua' in inside(windows)
    with zipfile.ZipFile(windows) as z:
        listed = json.loads(z.read('rife.cpp-mpv-windows-x64/files.json'))
        assert listed['version'] == ENGINE and set(listed['files']) == inside(windows) - {'files.json'}
        for name, of in listed['files'].items():
            data = z.read(f'rife.cpp-mpv-windows-x64/{name}')
            assert of == {'size': len(data), 'sha256': hashlib.sha256(data).hexdigest()}


def test_the_kit_comes_without_the_packages_of_the_engine(made):
    files, signed = made('kit')
    assert set(files) == {
        f'RIFE-Kit-{KIT}-windows-x64-portable.zip',
        f'RIFE-Kit-{KIT}-linux-x64.tar.gz',
        f'RIFE-Kit-{KIT}-mpv-sources.tar.xz',
    }
    assert signed == {'RIFE-Kit.exe', 'rife.exe', 'rife.dll', 'rife-cuda.dll', 'rifecpp.dll'}
    portable = inside(files[f'RIFE-Kit-{KIT}-windows-x64-portable.zip'])
    assert {'RIFE-Kit.exe', 'tools/rife.exe', 'player/rife.dll', 'player/mpv.exe'} <= portable
    extension = {n.removeprefix('extension/') for n in portable if n.startswith('extension/')}
    assert extension == {'manifest.json', 'files/models.json'}
    ours = {n.removeprefix('tools/players/') for n in portable if n.startswith('tools/players/')}
    assert {n for n in ours if '/' not in n} == {'rifecpp.dll', 'MEMC_RIFE_VK.vpy', 'rife.lua'}
    places = [*package.WHEEL[1].values(), *(place for _, all in package.RUNTIME.values() for place in all.values())]
    assert {n for n in ours if '/' in n} == {f'potplayer/{place}' for place in places}


def test_links_of_a_packed_text_lead_to_its_version(made):
    files, _ = made('engine')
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


@pytest.mark.parametrize(
    'what, tag, notes', [('engine', f'v{ENGINE}', 'release_notes.md'), ('kit', f'kit-v{KIT}', 'kit_release_notes.md')]
)
def test_the_notes_name_every_file(made, what, tag, notes):
    text = (ROOT / 'docs' / notes).read_text(encoding='utf-8')
    links = re.findall(r'releases/download/([^/]+)/([^)\s]+)', text)
    files = set(made(what)[0]) | ({f'RIFE-Kit-{KIT}-windows-x64-setup.exe'} if what == 'kit' else set())
    assert {t for t, _ in links} == {tag}
    assert {f for _, f in links} == {f for f in files if 'mpv-sources' not in f}
    if what == 'engine':
        assert 'RIFE-Kit-' not in text
