"""The network in a browser (web/) against PyTorch. RIFE_CHROME names a Chrome or Chromium; its WebGPU runs on the processor, which has no 16-bit arithmetic, or on the
GPU that the flags in RIFE_CHROME_FLAGS open. web/dist has to be built (web/README.md)."""

import ctypes
import json
import os
import shutil
import subprocess
from pathlib import Path

import cases
import numpy as np
import pytest
import torch
from cases import CALLS, CASES, PARTS_OFF, as_video, compare, frames, model_of, pictures, psnr, untrained
from conftest import ROOT, built
from reference import ALL_PARTS, Reference
from rife.library import Frame, Library, Output, Video, frame
from test_opponents import Area, H, W, beside, scene

WEB = ROOT / 'web'
ON_GPU = 'RIFE_GPU' in os.environ or 'RIFE_CHROME_FLAGS' in os.environ
pytestmark = [
    pytest.mark.engine,
    pytest.mark.skipif(
        not (os.environ.get('RIFE_CHROME') and (WEB / 'dist/rife.js').exists()), reason='needs RIFE_CHROME and web/dist'
    ),
]


def browser(function, folder, *arguments):
    command = ['node', WEB / 'tools/run.mjs', function, folder, *map(json.dumps, arguments)]
    environment = {**os.environ}
    if not ON_GPU:  # conftest.py hides every Vulkan but Mesa's, and Chrome has one of its own for the processor
        own = str(Path(shutil.which(os.environ['RIFE_CHROME'])).resolve().parent / 'vk_swiftshader_icd.json')
        environment |= {'VK_ICD_FILENAMES': own, 'VK_DRIVER_FILES': own}
    done = subprocess.run(command, capture_output=True, text=True, check=False, timeout=600, env=environment)
    assert done.returncode == 0, done.stderr
    errors = [line for line in done.stderr.splitlines() if line.startswith(('WebGPU', 'device lost'))]
    assert not errors, errors[:3]
    return json.loads(done.stdout)


@pytest.fixture(scope='session', autouse=True)
def gpu(tmp_path_factory):
    """Chrome on the processor has only the kernels for fp32: where a GPU is meant, its results would say nothing of those that GPUs run"""
    if ON_GPU:
        found = browser('gpu', tmp_path_factory.mktemp('gpu'))
        assert not found['software'] and found['architecture'] != 'swiftshader', (
            f'a GPU is meant (RIFE_GPU, RIFE_CHROME_FLAGS: both are needed), and Chrome has {found}'
        )


def test_every_kernel_compiles(tmp_path):
    failed = browser('compile', tmp_path)['failed']
    assert not failed, failed


def planes_of(path, like):
    """The planes of a new frame, as large as those of `like`"""
    parts = np.split(np.fromfile(path, like[0].dtype), np.cumsum([p.size for p in like])[:-1])
    return [m.reshape(p.shape) for m, p in zip(parts, like, strict=True)]


def test_fast_motion_in_a_file_has_a_run_for_every_output(tmp_path):
    """As test_engine.py has it for the program: the interval itself decides, whatever came before"""
    path = untrained(tmp_path / 'model.gguf', push=0.5)
    frames, reference = [as_video(p) for p in pictures(5, 128, 256)], Reference(path)
    for i, planes in enumerate(frames):
        (tmp_path / f'{i}.bin').write_bytes(b''.join(p.tobytes() for p in planes))
    calls = [{'a': i, 'b': i + 1, 't': t, 'level': 0} for i, t in ((0, 0.4), (0, 0.8), (1, 0.2))]
    options = {'video': {'width': 256, 'height': 128, 'rgb': False}, 'realtime': False}
    (tmp_path / 'case.json').write_text(json.dumps({'options': options, 'frames': 5, 'calls': calls}))
    browser('frames', tmp_path)
    for i, call in enumerate(calls):
        made = planes_of(tmp_path / f'out/{i}', frames[0])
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
    for i, planes in enumerate(map(as_video, pictures(5, 514, 300))):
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


@pytest.fixture(scope='module')
def computed(request, tmp_path_factory):
    """The cases of this run, all in one browser: compiling the kernels takes most of the time, and many have the same ones. Folders by case, and what failed"""
    # What the lanes of a group share, and the large maps (web/src/sharing.ts)
    ways = {'sharedInBuffer': True}, {'sharedInBuffer': False}, {'mapsInImages': True}
    if not ON_GPU:
        ways = ways[:1]
    root = tmp_path_factory.mktemp('cases')
    names = [i.callspec.params['case'] for i in request.session.items if i.function is test_every_case]
    for n, name in enumerate(names):
        folder, case = root / str(n), CASES[name]
        folder.mkdir()
        shutil.copy(model_of(name), folder / 'model.gguf')
        for i, planes in enumerate(frames(case)):
            (folder / f'{i}.bin').write_bytes(b''.join(p.tobytes() for p in planes))
        video = {'width': case.w, 'height': case.h, 'rgb': not case.yuv}
        always = {'video': video, 'fullRange': not case.yuv, 'networkHeight': case.lines, 'realtime': False}
        options = [{**always, 'off': off, **way} for way in ways for off in PARTS_OFF]
        calls = [{'a': 0, 'b': 1, 't': t, 'level': level} for level, t in CALLS]
        (folder / 'case.json').write_text(json.dumps({'options': options, 'frames': 2, 'calls': calls}))
    failed = browser('many', root, len(names))
    return {name: (root / str(n) / 'out', len(ways), failed.get(str(n))) for n, name in enumerate(names)}


@pytest.mark.parametrize('case', CASES)
def test_every_case(request, computed, case):
    """As in test_engine.py: cases.py"""

    def make(model, _, films, parts_off):
        folder, ways, failed = computed[case]
        assert not failed, failed
        made = [planes_of(folder / str(i), films[0]) for i in range(ways * len(parts_off) * len(CALLS))]
        return [made[i : i + len(CALLS)] for i in range(0, len(made), len(CALLS))]

    compare(request, 'webgpu', case, make)


@pytest.mark.parametrize(('bits', 'rgb'), [(8, True), (10, False)])  # each takes minutes where the processor draws
def test_every_case_of_width(tmp_path, bits, rgb):
    """WebGPU accepts RGB and 4:2:0. Its 10-bit input textures hold codes in fp16."""
    net = Reference(cases.width_model(tmp_path / 'model.gguf'))
    films = {w: cases.width_frames(w, bits, not rgb) for w in cases.WIDTHS}
    for w, pair in films.items():
        for i, planes in enumerate(pair):
            (tmp_path / f'{w}-{i}').write_bytes(
                b''.join(p.astype(np.float16 if bits > 8 else np.uint8).tobytes() for p in planes)
            )
    browser('widths', tmp_path, cases.WIDTHS, bits, rgb, ALL_PARTS)
    for w, pair in films.items():
        made = planes_of(tmp_path / 'out' / str(w), pair[0])
        cases.check_width(net, pair, made, bits, rgb)


# dB between browser and program. NVIDIA cuts off values that become fp16, and WGSL cannot ask for rounding as the program does (docs/vulkan.md). DIS goes on from a map to the
# next one by comparisons, so a last bit moves whole patches: the program without rounding is 45.0 dB from itself, with noise of one step of fp16 (1 / 8 code) in the film 43.1 to
# 47.8. All of them are 33 dB from the true picture, which is where another flow would be from this one too
LIMITS = {'dis': 42, 'memc': 45}


@pytest.mark.skipif('RIFE_GPU' not in os.environ, reason='needs RIFE_GPU, for the program too')
@pytest.mark.parametrize('method', LIMITS)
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
            made = planes_of(tmp_path / f'out/{i}', films[0])
            errors = [m.astype(float) - p for m, p in zip(made, expected, strict=True)]
            right = np.concatenate([e[:, e.shape[1] // 2 :].ravel() for e in errors])
            assert 10 * np.log10(255**2 / max((right**2).mean(), 1e-9)) > LIMITS[method], call
