"""Paths come from the environment or .env (see .env.example); the libraries from ./build (cmake -DRIFE_TESTS=ON) or RIFE_BUILD."""

import os
import re
import subprocess
import sys
from pathlib import Path

import pytest
import torch

ROOT = Path(__file__).resolve().parents[1]
sys.path += [str(ROOT / 'tools'), str(ROOT / 'tests')]

from librife import Library  # noqa: E402

os.environ.setdefault(
    'CUDA_VISIBLE_DEVICES', ''
)  # ffmpeg would encode on a graphics card that belongs to somebody else
if (ROOT / '.env').exists():
    for name, value in re.findall(r'^(\w+)=(.+)$', (ROOT / '.env').read_text(), re.M):
        os.environ.setdefault(name, value)


def built(name):
    build = Path(os.environ.get('RIFE_BUILD', ROOT / 'build'))
    found = [p for p in build.rglob('*') if re.fullmatch(rf'(lib)?{name}(\.so|\.dll|\.exe|)', p.name) and p.is_file()]
    if not found:
        pytest.fail(f'{name} is not built in {build}')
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


def random_state(widths, resconvs, channels=3, seed=0):
    """Weights of a small untrained network, with the names of flownet.pkl."""
    g = torch.Generator().manual_seed(seed)
    out = {}

    def layer(name, *shape, gain=1.0):
        fan = shape[1] * 9 if shape[2] == 3 else shape[0] * 4
        out[f'module.{name}.weight'] = torch.randn(shape, generator=g) * gain / fan**0.5
        out[f'module.{name}.bias'] = torch.randn(shape[0] if shape[2] == 3 else shape[1], generator=g) * 0.02

    layer('encode.cnn0', 16, channels, 3, 3)
    layer('encode.cnn1', 16, 16, 3, 3)
    layer('encode.cnn2', 16, 16, 3, 3)
    layer('encode.cnn3', 16, 4, 4, 4)
    for k, width in enumerate(widths):
        layer(f'block{k}.conv0.0.0', width // 2, 2 * channels + (22 if k else 9), 3, 3)
        layer(f'block{k}.conv0.1.0', width, width // 2, 3, 3)
        for j in range(resconvs):
            layer(f'block{k}.convblock.{j}.conv', width, width, 3, 3, gain=0.5)
            out[f'module.block{k}.convblock.{j}.beta'] = 1 + 0.1 * torch.randn((1, width, 1, 1), generator=g)
        layer(f'block{k}.lastconv.0', width, 52, 4, 4, gain=0.5)
    return out


@pytest.fixture(scope='session')
def small_model(tmp_path_factory):
    """A model file with two exits, for the tests around the network."""
    from convert import layers, write

    path = tmp_path_factory.mktemp('model') / 'small ü.gguf'  # not ASCII: paths are UTF-8 on every system
    write(path, layers(random_state((32, 16), 2)), 'small', [4, 2], exits=[0, 1], **ABOUT)
    return path


def run(*command, **options):
    r = subprocess.run([str(c) for c in command], capture_output=True, check=False, **options)
    assert r.returncode == 0, r.stderr.decode(errors='replace')
    return r.stdout
