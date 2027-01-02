"""The library as another program gets it: installed into a folder that then moves, found by CMake and by pkg-config, used by the example in C."""

import os
import re
import shutil
import subprocess
import sys

import numpy as np
import pytest
from conftest import BUILD, LAVAPIPE, ROOT, built, run
from rife.library import Library, Video, frame

WINDOWS = sys.platform == 'win32'


@pytest.fixture(scope='module')
def installed(tmp_path_factory):
    folder = tmp_path_factory.mktemp('library')
    run('cmake', '--install', BUILD, '--config', 'Release', '--component', 'library', '--prefix', folder / 'first')
    return (folder / 'first').rename(folder / 'moved')


def with_cmake(installed, folder):
    run('cmake', '-S', ROOT / 'example', '-B', folder, f'-DCMAKE_PREFIX_PATH={installed}', '-DCMAKE_BUILD_TYPE=Release')
    run('cmake', '--build', folder, '--config', 'Release')
    return next(p for p in folder.rglob('between*') if p.name in ('between', 'between.exe') and p.is_file())


def with_pkg_config(installed, folder):
    env = {**os.environ, 'PKG_CONFIG_PATH': str(installed / 'lib/pkgconfig')}
    flags = run('pkg-config', '--cflags', '--libs', 'rifecpp', env=env).decode().split()
    folder.mkdir()
    run('cc', '-Wall', '-Wextra', '-Werror', ROOT / 'example/between.c', '-o', folder / 'between', *flags)
    assert run('pkg-config', '--modversion', 'rifecpp', env=env).decode().strip() == Library(built('rife')).version()
    return folder / 'between'


def write_ppm(path, planes):
    h, w = planes[0].shape
    path.write_bytes(b'P6\n%d %d\n255\n' % (w, h) + np.stack(planes, -1).tobytes())


@pytest.mark.parametrize(
    'compiled, computes',
    [
        pytest.param(with_cmake, False, id='with_cmake'),
        pytest.param(with_pkg_config, False, id='with_pkg_config', marks=pytest.mark.skipif(WINDOWS or not shutil.which('pkg-config'), reason='needs pkg-config')),
        pytest.param(with_cmake, True, id='picture', marks=[pytest.mark.engine, pytest.mark.skipif(not LAVAPIPE, reason="needs Mesa's Vulkan for the CPU")]),
    ],
)  # fmt: skip
def test_the_example(installed, compiled, computes, small_model, tmp_path):
    program = compiled(installed, tmp_path / 'program')
    generator = np.random.default_rng(0)
    planes = [[generator.integers(0, 256, (90, 160), np.uint8) for _ in range(3)] for _ in range(2)]
    for name, picture in zip(('a.ppm', 'b.ppm'), planes, strict=True):
        write_ppm(tmp_path / name, picture)
    path = os.pathsep.join((str(installed / 'bin'), os.environ['PATH']))
    env = {**os.environ, 'PATH': path, 'LD_LIBRARY_PATH': str(installed / 'lib')}
    model = shutil.copy(small_model, tmp_path / 'small.gguf')  # main() of C gets no UTF-8 on Windows
    command = [program, model, *(tmp_path / f'{n}.ppm' for n in ('a', 'b', 'out'))]
    if not computes:  # it runs, and says what is missing
        env |= dict.fromkeys(('VK_ICD_FILENAMES', 'VK_DRIVER_FILES'), 'none')
        r = subprocess.run(command, capture_output=True, text=True, env=env)
        assert r.returncode == 1 and r.stderr.startswith('rife_open: ')
        return
    run(*command, env=env)
    with Library(built('rife')).open(small_model, Video(160, 90, 8, 0, 0, 1)) as network:
        expected = network.interpolate(*(frame(p, i + 1, full_range=1) for i, p in enumerate(planes)))
    write_ppm(tmp_path / 'expected.ppm', expected)
    assert (tmp_path / 'out.ppm').read_bytes() == (tmp_path / 'expected.ppm').read_bytes()


@pytest.mark.skipif(WINDOWS or not shutil.which('pkg-config'), reason='needs pkg-config')
def test_beside_another_library_with_a_rife_h(installed, tmp_path):
    """Such as rife-ncnn-vulkan"""
    env = {**os.environ, 'PKG_CONFIG_PATH': str(installed / 'lib/pkgconfig')}
    flags = run('pkg-config', '--cflags', 'rifecpp', env=env).decode().split()
    (tmp_path / 'rife.h').write_text('typedef int another;\n')
    (tmp_path / 'both.c').write_text('#include <rife.h>\n#include <rife/rife.h>\nanother n = RIFE_OK;\n')
    run('cc', '-c', f'-I{tmp_path}', *flags, tmp_path / 'both.c', '-o', tmp_path / 'both.o')


def test_the_package_leaves_the_name_rife_to_others(installed):
    """rife-ncnn-vulkan installs a CMake package `rife`"""
    assert [p.name for p in (installed / 'lib/cmake').iterdir()] == ['rifecpp']
    assert [p.name for p in (installed / 'lib/pkgconfig').iterdir()] == ['rifecpp.pc']


@pytest.mark.skipif(WINDOWS, reason='reads a table of ELF')
def test_only_names_of_the_interface(installed):
    names = run('nm', '-D', '--defined-only', installed / 'lib/librife.so').decode().split()[2::3]
    assert names and all(n.startswith('rife_') for n in names)


@pytest.mark.skipif(sys.platform != 'linux', reason='belongs to Linux')
def test_nothing_is_downloaded_when_every_tool_is_given(tmp_path):
    """As F-Droid and Linux distributions build (docs/building.md): the variables of the environment name what the computer has"""

    def of_the_build(pattern):
        return str(next((BUILD / '_downloads').glob(pattern)))

    (tmp_path / 'libwebp.pc').write_text('Name: libwebp\nDescription: stand-in\nVersion: 1.6.0\nLibs: -lwebp\n')
    given = {
        'RIFE_SLANGC': of_the_build('slang-*/bin/slangc'),
        'RIFE_VULKAN_HEADERS': of_the_build('vulkan-headers-*/*/include'),
        'RIFE_STB_INCLUDE': of_the_build('stb-*/stb-*'),
        'RIFE_SYSTEM_WEBP': 'ON',
        'RIFE_HEXAGON_LLVM': str(tmp_path),
        'RIFE_FASTRPC_INCLUDE': str(tmp_path),
        'PKG_CONFIG_PATH': str(tmp_path),
    }
    run('cmake', '-S', ROOT, '-B', tmp_path / 'build', '-DRIFE_CLI=ON', '-DRIFE_HEXAGON=ON', env=os.environ | given)
    assert not (tmp_path / 'build/_downloads').exists()


def test_the_library_for_phones_can_ask_how_adreno_lays_out_a_matrix_step():
    """Without the kernel that asks, the GPU of every Snapdragon got the plain kernels. The tests emulate the step and never ask."""
    left_out = re.search(r'WITHOUT "(.*)"\)', (ROOT / 'cmake/android.cmake').read_text())[1]
    lines = (ROOT / 'src/engine/shaders/kernels.txt').read_text().splitlines()
    kept = [
        line.split()[0]
        for line in lines
        if line.strip() and not line.startswith('#') and not re.search(left_out, line.split()[0])
    ]
    assert {'conv_lrelu_64x64', 'places_64x64'} <= set(kept)
    assert [name for name in kept if name.startswith('places_')] == ['places_64x64']
