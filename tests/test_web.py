"""The network in a browser (web/) against PyTorch. RIFE_CHROME names a Chrome or Chromium; its WebGPU runs on the processor, which has no 16-bit arithmetic, or on the
GPU that the flags in RIFE_CHROME_FLAGS open. web/dist has to be built (web/README.md)."""

import json
import os
import subprocess

import numpy as np
import pytest
import torch
from conftest import ROOT
from reference import ALL_PARTS, Reference
from test_engine import LUMA_ONLY, pictures, psnr, untrained

WEB = ROOT / 'web'
pytestmark = [
    pytest.mark.engine,
    pytest.mark.skipif(
        not (os.environ.get('RIFE_CHROME') and (WEB / 'dist/rife.js').exists()), reason='needs RIFE_CHROME and web/dist'
    ),
]


def browser(function, folder, *arguments):
    command = ['node', WEB / 'tools/run.mjs', function, folder, *map(json.dumps, arguments)]
    done = subprocess.run(command, capture_output=True, text=True, check=False, timeout=600)
    assert done.returncode == 0, done.stderr
    errors = [line for line in done.stderr.splitlines() if line.startswith(('WebGPU', 'device lost'))]
    assert not errors, errors[:3]
    return json.loads(done.stdout)


def test_every_kernel_compiles(tmp_path):
    failed = browser('compile', tmp_path)['failed']
    assert not failed, failed


def video(n, h, w):
    """Pictures as limited-range planes with colour of half the size"""
    for r, g, b in pictures(n, h, w):
        yield [16 + (r * (219 / 255)).astype(np.uint8), *(np.ascontiguousarray(x[::2, ::2]) for x in (g, b))]


@pytest.mark.parametrize('structure', [{}, LUMA_ONLY], ids=['full', 'luma only'])
@pytest.mark.parametrize('h, w, lines', [(102, 204, 0), (514, 300, 120)])
@pytest.mark.parametrize('off', [ALL_PARTS, 0])
def test_every_level_computes_the_network(tmp_path, structure, h, w, lines, off):
    model = untrained(tmp_path / 'model.gguf', structure=structure)
    frames = list(video(2, h, w))
    for i, planes in enumerate(frames):
        (tmp_path / f'{i}.bin').write_bytes(b''.join(p.tobytes() for p in planes))
    calls = [{'a': 0, 'b': 1, 't': t, 'level': level} for level in (0, 1) for t in (0.5, 0.2)]
    options = {'video': {'width': w, 'height': h, 'rgb': False}, 'networkHeight': lines, 'off': off, 'realtime': False}
    (tmp_path / 'case.json').write_text(json.dumps({'options': options, 'frames': 2, 'calls': calls}))
    assert browser('frames', tmp_path) == len(calls)
    reference = Reference(model)
    for i, call in enumerate(calls):
        expected = reference.planes(
            *([torch.from_numpy(p) / 255 for p in f] for f in frames),
            call['t'],
            call['level'],
            lines,
            chroma_location=1,
            off=off,
        )
        made = np.split(np.fromfile(tmp_path / f'out/{i}', np.uint8), np.cumsum([p.size for p in frames[0]])[:-1])
        made = [m.reshape(p.shape) for m, p in zip(made, frames[0], strict=True)]
        assert psnr(made, expected, 255) > 52, call
