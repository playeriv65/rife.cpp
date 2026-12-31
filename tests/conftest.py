"""Paths come from the environment or .env (see .env.example); the libraries from ./build (cmake -DRIFE_TESTS=ON) or RIFE_BUILD."""

import os
import re
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path
from typing import NamedTuple

import numpy as np
import pytest
import torch

ROOT = Path(__file__).resolve().parents[1]
sys.path += [str(ROOT / 'tools'), str(ROOT / 'tests'), str(ROOT / 'python')]

from rife.library import BACKEND as OWN  # noqa: E402
from rife.library import Library  # noqa: E402

# Without RIFE_GPU no test opens a graphics card, and neither does an mpv or ffmpeg that a test starts: NVIDIA's Vulkan driver opens every card of the computer,
# also those that somebody else works on, whatever CUDA_VISIBLE_DEVICES says
GPU = os.environ.get('RIFE_GPU')
# With RIFE_GPU: what test_engine.py computes with, vulkan or cuda, on a Mac metal or vulkan
BACKEND = os.environ.get('RIFE_BACKEND', OWN)
LAVAPIPE = None  # Mesa's Vulkan for the CPU
if not GPU:
    given = os.environ.get('VK_ICD_FILENAMES', '')  # 'none': as on a computer without it
    found = [] if given == 'none' else [Path(given), *Path('/usr/share/vulkan/icd.d').glob('lvp_icd*.json')]
    LAVAPIPE = next((str(p) for p in found if p.name.startswith('lvp_icd') and p.is_file()), None)
    os.environ['VK_ICD_FILENAMES'] = os.environ['VK_DRIVER_FILES'] = LAVAPIPE or 'none'
    os.environ['CUDA_VISIBLE_DEVICES'] = ''
    # CUDA opens every card to find out that it may use none: Practical-RIFE asks torch at its import, and ffmpeg tries NVENC
    torch.cuda.is_available = lambda: False
    no_cuda = tempfile.TemporaryDirectory()
    (Path(no_cuda.name) / 'libcuda.so.1').touch()  # programs that a test starts find this file, which is no library
    os.environ['LD_LIBRARY_PATH'] = os.pathsep.join(filter(None, (no_cuda.name, os.environ.get('LD_LIBRARY_PATH'))))

# tools/ci.sh sanitize preloads the sanitizer's runtime into Python, which loads our libraries. Programs that Python starts and that are not Python must not get
# it: curl hangs with it, and our programs are linked with it
if 'libclang_rt.asan' in os.environ.get('LD_PRELOAD', '') and os.environ.get('PYTEST_XDIST_WORKER'):
    preload, start = os.environ.pop('LD_PRELOAD'), subprocess.Popen.__init__

    def started(self, args, *rest, env=None, **options):
        if isinstance(args, list) and args[0] == sys.executable:
            env = {**(os.environ if env is None else env), 'LD_PRELOAD': preload}
        start(self, args, *rest, env=env, **options)

    subprocess.Popen.__init__ = started

if (ROOT / '.env').exists():
    for name, value in re.findall(r'^(\w+)=(.+)$', (ROOT / '.env').read_text(), re.M):
        if not (GPU and name.startswith('VK_')):  # that is for the tests without a GPU
            os.environ.setdefault(name, value)
if mpv := os.environ.get(
    'RIFE_MPV'
):  # VapourSynth in it takes the first Python on the PATH for its own, not that of the tests
    os.environ['PATH'] = os.pathsep.join((str(Path(mpv).parent), os.environ['PATH']))


BUILD = Path(os.environ.get('RIFE_BUILD', ROOT / 'build')).resolve()


def built(name, program=False):
    """A program, or a library or plugin"""
    pattern = rf'{name}(\.exe)?' if program else rf'(lib)?{name}\.(so|dll|dylib)'
    found = [p for p in BUILD.rglob('*') if re.fullmatch(pattern, p.name) and p.is_file()]
    if not found:
        pytest.fail(f'{name} is not built in {BUILD}')
    return found[0]


@pytest.fixture(scope='session')
def library():
    """The C interface with the stand-in for the network."""
    return Library(built('rife_stub_shared'))


@pytest.fixture(scope='session')
def release():
    """Folder of the released Practical-RIFE 4.25.lite: flownet.pkl and IFNet_HDv3.py."""
    path = os.environ.get('RIFE_RELEASE')
    if not path:
        pytest.skip('RIFE_RELEASE is not set')
    return Path(path)


ABOUT = {'description': 'untrained', 'license': 'none', 'date': '2026-12-22'}


def random_state(widths, resconvs, seed=0, feature_stride=1, image_stem=False, output_stride=1, colours=1):
    """Weights of a small untrained network, with the names of flownet.pkl. resconvs: of every block, or a list. The last three: features at 1 / 2; of the last
    block a first convolution that reads only the two pictures at full resolution, and flow and mask on the grid of its ResConvs (4). colours: 3 of a network that sees RGB"""
    g = torch.Generator().manual_seed(seed)
    out = {}

    def layer(name, *shape, gain=1.0):
        fan = shape[1] * shape[2] ** 2 if shape[2] < 4 else shape[0] * 4
        out[f'module.{name}.weight'] = torch.randn(shape, generator=g) * gain / fan**0.5
        out[f'module.{name}.bias'] = torch.randn(shape[0] if shape[2] < 4 else shape[1], generator=g) * 0.02

    layer('encode.cnn0', 16, colours, 3, 3)
    layer('encode.cnn1', 16, 16, 3, 3)
    layer('encode.cnn2', 16, 16, 3, 3)
    layer('encode.cnn3', *((16, 4, 4, 4) if feature_stride == 1 else (4, 16, 3, 3)))
    for k, width in enumerate(widths):
        last = k + 1 == len(widths)
        if last and image_stem:
            layer(f'block{k}.conv0.0.images', width // 2, 2, 3, 3)
            layer(f'block{k}.conv0.0.maps', width // 2, 22, 1, 1)
            del out[f'module.block{k}.conv0.0.maps.bias']
        else:
            layer(f'block{k}.conv0.0.0', width // 2, (22 if k else 9) + 2 * colours, 3, 3)
        layer(f'block{k}.conv0.1.0', width, width // 2, 3, 3)
        for j in range(resconvs if isinstance(resconvs, int) else resconvs[k]):
            layer(f'block{k}.convblock.{j}.conv', width, width, 3, 3, gain=0.5)
            out[f'module.block{k}.convblock.{j}.beta'] = 1 + 0.1 * torch.randn((1, width, 1, 1), generator=g)
        layer(
            f'block{k}.lastconv.0', *((13, width, 3, 3) if last and output_stride == 4 else (width, 52, 4, 4)), gain=0.5
        )
    return out


@pytest.fixture(scope='session')
def small_model(tmp_path_factory):
    """A model file with two levels, for the tests around the network."""
    from convert import layers, write

    path = tmp_path_factory.mktemp('model') / 'small ü.gguf'  # not ASCII: paths are UTF-8 on every system
    write(path, layers(random_state((32, 16), 2)), 'small', [4, 2], levels=[(0, 0), (0, 1)], **ABOUT)
    return path


class Film(NamedTuple):
    """A line of times.tsv"""

    name: str
    fps: int
    to: int
    times: list  # ms
    between: str  # m, s or c after every picture but the last
    out: list  # (microseconds after the first picture, number of the picture, whether a new one after it)

    def beside(self):
        """Of every new one the number of its picture, and how many lie beside it with itself: 2 for more"""
        made = [k for _, k, new in self.out if new]
        return [(k, min(2, made.count(k))) for k in made]

    def scenes(self):
        """What the pictures show, for `scene`"""
        shown = [(0, 0)]
        for mark in self.between:
            seed, moved = shown[-1]
            shown.append({'m': (seed, moved + 1), 's': (seed, moved), 'c': (seed + 1, moved)}[mark])
        return shown


FILMS = [
    Film(name, int(fps), int(to), [float(t) for t in times.split()], between, [(int(o.split('=')[0]), int(o.split('=')[1].rstrip('+')), o.endswith('+')) for o in out.split()])
    for name, fps, to, times, between, out in (line.split('\t') for line in (ROOT / 'tests/times.tsv').read_text().splitlines() if line[0] != '#')
]  # fmt: skip


def scene(seed, moved, height=90, width=160):
    """Blocks of random brightness [height, width], 40 to 215, that move by 2 pixels a picture"""
    blocks = np.random.default_rng(seed).integers(40, 216, (height // 30 + 1, width // 30 + 3), np.uint8)
    return blocks.repeat(30, 0).repeat(30, 1)[:height, 60 - 2 * moved % 60 :][:, :width]


def run(*command, **options):
    r = subprocess.run([str(c) for c in command], capture_output=True, check=False, **options)
    assert r.returncode == 0, r.stderr.decode(errors='replace')
    return r.stdout


@pytest.hookimpl(wrapper=True)
def pytest_runtest_makereport(item):
    """In CI a test is skipped only if skips.toml says so"""
    report = yield
    if report.skipped and (part := os.environ.get('RIFE_SKIPS')):
        may = tomllib.loads((ROOT / 'tests/skips.toml').read_text())[part]
        name = f'{item.path.name}::{item.nodeid.partition("::")[2]}'
        if not {name, name.partition('[')[0]} & may.keys():
            report.outcome, report.longrepr = (
                'failed',
                f'skipped, which tests/skips.toml does not allow: {report.longrepr[2]}',
            )
    return report
