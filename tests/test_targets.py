"""The kernels as WGSL for WebGPU and as Metal source, by the compiler that makes the SPIR-V. web/ runs those
that go on WebGPU (test_web.py); there is no engine for Metal yet, this keeps the way open."""

import os
import re
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pytest
from conftest import ROOT

SHADERS = ROOT / 'src/engine/shaders'
DEFINE = {'wgsl': 'WEB', 'metal': 'METAL'}
MATRIX = r'conv_.*\d+x\d+|places_.*|conv8_.*|encoder8?_.*'  # what computes with matrix steps
LEFT_OUT = {'wgsl': re.compile(MATRIX + '|reduce8_.*'), 'metal': re.compile(MATRIX)}
WHY = {
    'wgsl': 'WGSL has neither matrix steps nor buffers of 8-bit values',
    'metal': 'Metal has steps of 8 x 8 x 8 only, and no way to reach the sums that a lane holds',
}


def compiler():
    build = Path(os.environ.get('RIFE_BUILD', ROOT / 'build'))
    given = re.search(r'^RIFE_SLANGC:\w+=(.+)$', (build / 'CMakeCache.txt').read_text(), re.M)
    return given[1] if given else next((build / '_downloads').glob('slang-*/bin/slangc*'))


@pytest.mark.skipif(os.name == 'nt', reason='the compiler does the same on Linux')
@pytest.mark.parametrize('target', DEFINE)
def test_kernels_for_other_apis(target, tmp_path):
    lines = [line.split('#')[0].split() for line in (SHADERS / 'kernels.txt').read_text().splitlines()]
    kernels = {
        name: (file, defines)
        for name, file, *defines in filter(None, lines)
        if not file.startswith('system_')  # for buffers of Android, which only Vulkan sees
    }
    slangc = compiler()

    def compiled(name):
        file, defines = kernels[name]
        command = [
            slangc,
            SHADERS / f'{file}.slang',
            '-target',
            target,
            '-entry',
            'main',
            '-stage',
            'compute',
            '-I',
            SHADERS,
        ]
        flags = [f'-D{d}' for d in (*defines, DEFINE[target])]
        r = subprocess.run([*command, *flags, '-o', tmp_path / name], capture_output=True, text=True, check=False)
        return None if r.returncode == 0 else next(line for line in r.stderr.splitlines() if 'error' in line)

    with ThreadPoolExecutor(os.cpu_count()) as pool:
        failed = {n: e for n, e in zip(kernels, pool.map(compiled, kernels), strict=True) if e}
    print(f'{target}: {len(kernels) - len(failed)} of {len(kernels)} kernels. {WHY[target]}:', *failed)
    assert failed.keys() == {n for n in kernels if LEFT_OUT[target].fullmatch(n)}, failed
