"""The network in a browser (web/) against PyTorch. RIFE_CHROME names a Chrome or Chromium; its WebGPU runs on the processor, which has no 16-bit arithmetic, or on the
GPU that the flags in RIFE_CHROME_FLAGS open. web/dist has to be built (web/README.md)."""

import ctypes
import json
import os
import subprocess

import numpy as np
import pytest
import torch
from conftest import ROOT, built
from reference import ALL_PARTS, Reference
from rife.library import Frame, Library, Output, Video, frame
from test_engine import AVERAGED, LUMA_ONLY, pictures, psnr, untrained
from test_opponents import Area, H, W, beside, scene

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


@pytest.fixture(scope='session', autouse=True)
def gpu(tmp_path_factory):
    """Chrome on the processor has only the kernels for fp32: where a GPU is meant, its results would say nothing of those that GPUs run"""
    if 'RIFE_GPU' in os.environ or 'RIFE_CHROME_FLAGS' in os.environ:
        found = browser('gpu', tmp_path_factory.mktemp('gpu'))
        assert not found['software'] and found['architecture'] != 'swiftshader', (
            f'a GPU is meant (RIFE_GPU, RIFE_CHROME_FLAGS: both are needed), and Chrome has {found}'
        )


def test_every_kernel_compiles(tmp_path):
    failed = browser('compile', tmp_path)['failed']
    assert not failed, failed


def video(n, h, w):
    """Pictures as limited-range planes with colour of half the size"""
    for r, g, b in pictures(n, h, w):
        yield [16 + (r * (219 / 255)).astype(np.uint8), *(np.ascontiguousarray(x[::2, ::2]) for x in (g, b))]


def test_fast_motion_in_a_file_has_a_run_for_every_output(tmp_path):
    """As test_engine.py has it for the program: the interval itself decides, whatever came before"""
    path = untrained(tmp_path / 'model.gguf', push=0.5)
    frames, reference = list(video(5, 128, 256)), Reference(path)
    for i, planes in enumerate(frames):
        (tmp_path / f'{i}.bin').write_bytes(b''.join(p.tobytes() for p in planes))
    calls = [{'a': i, 'b': i + 1, 't': t, 'level': 0} for i, t in ((0, 0.4), (0, 0.8), (1, 0.2))]
    options = {'video': {'width': 256, 'height': 128, 'rgb': False}, 'realtime': False}
    (tmp_path / 'case.json').write_text(json.dumps({'options': options, 'frames': 5, 'calls': calls}))
    browser('frames', tmp_path)
    for i, call in enumerate(calls):
        made = np.split(np.fromfile(tmp_path / f'out/{i}', np.uint8), np.cumsum([p.size for p in frames[0]])[:-1])
        made = [m.reshape(p.shape) for m, p in zip(made, frames[0], strict=True)]
        pair = [[torch.from_numpy(p) / 255 for p in frames[call[k]]] for k in ('a', 'b')]
        ways = [reference.planes(*pair, call['t'], 0, chroma_location=1, shared=shared) for shared in (True, False)]
        assert [psnr(made, way, 255) > 50 for way in ways] == [False, True], call


@pytest.mark.parametrize(('alone', 'busy', 'says'), [(5, 99, 'plays'), (30, 8, 'plays'), (30, 25, 'too_slow')])
def test_a_gpu_is_refused_only_once_its_clock_has_risen(tmp_path, alone, busy, says):
    untrained(tmp_path / 'model.gguf')
    assert browser('verdict', tmp_path, {'alone': alone, 'busy': busy}) == says


def test_a_run_begun_early_changes_no_picture(tmp_path):
    """The blocks for the next interval run while outputs of this one are still made"""
    untrained(tmp_path / 'model.gguf')
    for i, planes in enumerate(video(5, 514, 300)):
        (tmp_path / f'{i}.bin').write_bytes(b''.join(p.tobytes() for p in planes))
    made = []
    for ahead in (False, True):
        calls = [{'a': i, 'b': i + 1, 't': t, 'level': 0} for i in range(4) for t in (0.2, 0.6)]
        calls[3]['ahead'] = calls[5]['ahead'] = ahead  # the last output of an interval
        options = {'video': {'width': 300, 'height': 514, 'rgb': False}, 'realtime': True}
        (tmp_path / 'case.json').write_text(json.dumps({'options': options, 'frames': 5, 'calls': calls}))
        assert browser('frames', tmp_path) == len(calls)
        made.append([(tmp_path / f'out/{i}').read_bytes() for i in range(len(calls))])
    assert [a == b for a, b in zip(*made, strict=True)] == [True] * 8
    assert len(set(made[0])) == 8


def test_where_a_group_shares_its_sums_is_measured_once(tmp_path):
    untrained(tmp_path / 'model.gguf')
    starts = browser('starts', tmp_path)
    assert [measured for measured, _ in starts] == [True, False, True, False], starts
    assert all(place in ('memory', 'buffer') for _, place in starts)


@pytest.mark.parametrize(
    'structure',
    [{}, LUMA_ONLY, AVERAGED, {**AVERAGED, 'reduction_width': 1.2}],
    ids=['full', 'luma only', 'averages', 'wider filter'],
)
@pytest.mark.parametrize('h, w, lines', [(102, 204, 0), (514, 300, 120)])
@pytest.mark.parametrize('off', [ALL_PARTS, 0])
@pytest.mark.parametrize(
    'way',
    [{'sharedInBuffer': False}, {'sharedInBuffer': True}, {'mapsInImages': True}],
    ids=['group memory', 'buffer', 'images'],
)
def test_every_level_computes_the_network(tmp_path, structure, h, w, lines, off, way):
    model = untrained(tmp_path / 'model.gguf', structure=structure)
    frames = list(video(2, h, w))
    for i, planes in enumerate(frames):
        (tmp_path / f'{i}.bin').write_bytes(b''.join(p.tobytes() for p in planes))
    calls = [{'a': 0, 'b': 1, 't': t, 'level': level} for level in (0, 1) for t in (0.5, 0.2)]
    options = {'video': {'width': w, 'height': h, 'rgb': False}, 'networkHeight': lines, 'off': off, 'realtime': False}
    options.update(way)  # what the lanes of a group share, and the large maps (web/src/sharing.ts)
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


@pytest.mark.skipif('RIFE_GPU' not in os.environ, reason='needs RIFE_GPU, for the program too')
@pytest.mark.parametrize('method', ['dis', 'memc'])
def test_another_method_makes_a_half_as_in_the_program(tmp_path, method):
    """After one frame more MEMC begins with the motion before"""
    library = Library(built('rife_faulty'))
    library.lib.rife_interpolate_beside.argtypes = [ctypes.c_void_p, *[ctypes.POINTER(Frame)] * 2, ctypes.c_float, ctypes.c_int, ctypes.c_int, Area, ctypes.POINTER(Output)]  # fmt: skip
    model = untrained(tmp_path / 'model.gguf')
    films, half = [scene(at) for at in (0, 2, 4)], (W // 2, 0, W // 2, H)
    for i, planes in enumerate(films):
        (tmp_path / f'{i}.bin').write_bytes(b''.join(p.tobytes() for p in planes))
    named = {'method': method, 'area': dict(zip(('x', 'y', 'width', 'height'), half, strict=True))}
    calls = [{'a': i, 'b': i + 1, 't': t, 'level': 0} for i, t in ((0, 0.5), (0, 0.25), (1, 0.5))]
    calls[0]['beside'] = named
    options = {'video': {'width': W, 'height': H, 'rgb': False}, 'realtime': False, 'off': ALL_PARTS}
    (tmp_path / 'case.json').write_text(json.dumps({'options': options, 'frames': 3, 'calls': calls}))
    browser('frames', tmp_path)
    with library.open(model, Video(W, H, 8, 1, 1), off=ALL_PARTS) as network:
        for i, call in enumerate(calls):
            a, b = (frame(films[call[k]], call[k] + 1) for k in ('a', 'b'))
            expected = beside(network, method, a, b, call['t'], half)
            made = np.split(np.fromfile(tmp_path / f'out/{i}', np.uint8), np.cumsum([p.size for p in films[0]])[:-1])
            errors = [m.reshape(p.shape).astype(float) - p for m, p in zip(made, expected, strict=True)]
            right = np.concatenate([e[:, e.shape[1] // 2 :].ravel() for e in errors])
            assert 10 * np.log10(255**2 / max((right**2).mean(), 1e-9)) > 45, call
