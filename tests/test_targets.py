"""The kernels as WGSL for WebGPU and as Metal source, by the compiler that makes the SPIR-V. web/ runs those
that go on WebGPU (test_web.py), src/engine/metal those in its kernels.txt, on a Mac (.github/workflows/metal.yml)."""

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
    'metal': 'Metal has steps of 8 x 8 x 8 only, src/engine/metal has kernels of its own for them',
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


def test_the_wide_plain_kernel_leaves_no_loop_to_unroll():
    """A driver of AMD left one that it was asked to unroll, and chose every value of the filter by comparing its index: 7 times as slow"""
    build = Path(os.environ.get('RIFE_BUILD', ROOT / 'build'))
    words = [int(w, 16) for w in re.findall(r'0x[0-9a-f]+', (build / 'rife_kernels/plain_lrelu_wide.h').read_text())]
    loop_merge, unroll = 246, 1
    controls, at = [], 5  # behind the header
    while at < len(words):
        length, instruction = words[at] >> 16, words[at] & 0xFFFF
        if instruction == loop_merge:
            controls.append(words[at + 3])
        at += length
    assert controls and not any(c & unroll for c in controls)


def test_kernels_without_16_bit_arithmetic():
    """A module that declares Float16 is an error on a GPU without it, whatever the module does. All kernels that such a GPU gets: those with a set of their own,
    and those without, which then must not need one"""
    build = Path(os.environ.get('RIFE_BUILD', ROOT / 'build'))
    float16, int16, uniform16 = 9, 22, 4434
    declared = {}
    for file in (*build.glob('rife_kernels/*.h'), *build.glob('rife_opponent_kernels/*.h')):
        words = [int(w, 16) for w in re.findall(r'0x[0-9a-f]+', file.read_text())]
        found, at = set(), 5  # behind the header
        while words[at] & 0xFFFF == 17:  # OpCapability
            found.add(words[at + 1])
            at += 2
        declared[file.stem] = found
    fp32 = {n.removesuffix('_fp32_only') for n in declared if n.endswith('_fp32_only')}
    assert {'reduce_y', 'pyramid_y', 'coefficients_1', 'correct', 'input_n3', 'plain_res', 'b4_head_conv_fp32'} <= fp32
    assert not [n for n in fp32 if declared[f'{n}_fp32_only'] & {float16, int16, uniform16}]
    # What only matrix units, Adreno's constant registers or filters in fp16 ask for
    elsewhere = re.compile(
        rf'{MATRIX}|sum_.*|input8_.*|reduce8_.*|.*_pairs|b4_head8_.*|plain_lrelu_wide.*|enc0|enc3.*|enc_conv_8|b4_[a-z0-9_]*'
    )
    assert not [n for n, found in declared.items() if float16 in found and n not in fp32 and not elsewhere.fullmatch(n)]
