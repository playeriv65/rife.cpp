"""What the built files need from a computer: nothing that somebody would have to install."""

import os
import re
import sys

import pytest
from conftest import BUILD, built

files = [('rife', True), ('rife', False), ('rifecpp', False)]
cache = BUILD / 'CMakeCache.txt'
if cache.exists() and 'RIFE_CUDA:BOOL=ON' in cache.read_text(encoding='utf-8').splitlines():
    files.append(('rife-cuda', False))
FILES = pytest.mark.parametrize('name, program', files)


@pytest.mark.skipif(sys.platform != 'win32', reason='for Windows')
@FILES
def test_no_runtime_of_visual_c(name, program):
    if name == 'rifecpp':
        pytest.importorskip('vapoursynth')  # it does not exist for Windows on ARM, and no plugin is built there
    libraries = {m.lower() for m in re.findall(rb'[\w-]+\.dll', built(name, program).read_bytes(), re.I)}
    assert not [m for m in libraries if re.match(rb'(vcruntime|msvcp|concrt|libstdc|libc\+\+|libgcc|libwinpthread)', m)]


@pytest.mark.skipif(sys.platform == 'win32', reason='for Linux')
@FILES
def test_only_the_c_library(name, program):
    """RIFE_GLIBC: its newest version that the files may need, as those of a release do."""
    data = built(name, program).read_bytes()
    found = {m.decode() for m in re.findall(rb'\0(lib[\w+-]+\.so[.\d]*)(?=\0)', data)}
    # Its own name, what it opens when it is asked for, and what it only looks at if the program has opened it
    needed = found - {'librife.so.0.2', 'librife-cuda.so', 'libcuda.so.1'}
    assert needed <= {'libc.so.6', 'libm.so.6', 'libpthread.so.0', 'libdl.so.2', 'libvulkan.so', 'libvulkan.so.1'}
    newest = max(tuple(map(int, m.split(b'.'))) for m in re.findall(rb'\0GLIBC_([\d.]+)(?=\0)', data))
    if limit := os.environ.get('RIFE_GLIBC'):
        assert newest <= tuple(map(int, limit.split('.')))
