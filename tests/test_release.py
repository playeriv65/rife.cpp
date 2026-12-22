"""What the built files need from a computer: nothing that somebody would have to install."""

import os
import re
import sys

import pytest
from conftest import built

FILES = ['rife', 'rifecpp']


@pytest.mark.skipif(sys.platform != 'win32', reason='for Windows')
@pytest.mark.parametrize('name', FILES)
def test_no_runtime_of_visual_c(name):
    libraries = {m.lower() for m in re.findall(rb'[\w-]+\.dll', built(name).read_bytes(), re.I)}
    assert not [m for m in libraries if re.match(rb'(vcruntime|msvcp|concrt|libstdc|libc\+\+|libgcc|libwinpthread)', m)]


@pytest.mark.skipif(sys.platform == 'win32', reason='for Linux')
@pytest.mark.parametrize('name', FILES)
def test_only_the_c_library(name):
    """RIFE_GLIBC: its newest version that the files may need, as those of a release do."""
    data = built(name).read_bytes()
    needed = {m.decode() for m in re.findall(rb'\0(lib[\w+-]+\.so[.\d]*)(?=\0)', data)}
    assert needed <= {'libc.so.6', 'libm.so.6', 'libpthread.so.0', 'libdl.so.2', 'libvulkan.so', 'libvulkan.so.1'}
    newest = max(tuple(map(int, m.split(b'.'))) for m in re.findall(rb'\0GLIBC_([\d.]+)(?=\0)', data))
    if limit := os.environ.get('RIFE_GLIBC'):
        assert newest <= tuple(map(int, limit.split('.')))
