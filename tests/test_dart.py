"""The Dart package: its own tests (dart/test) around the stand-in for the network, which the build hook takes as the library that a user names."""

import os
import platform
import shutil
import subprocess
from subprocess import PIPE, STDOUT

import pytest
from conftest import ROOT, built

DART = shutil.which('dart')
if DART and os.name == 'nt':  # which() takes the ending from PATHEXT, in capitals, and Dart then adds a second one
    DART = DART[:-4] + '.exe'
pytestmark = pytest.mark.skipif(not DART, reason='needs Dart, which comes with Flutter')


@pytest.fixture(scope='module')
def package(tmp_path_factory):
    """A copy, as the path of the library goes into its pubspec.yaml"""
    folder = tmp_path_factory.mktemp('dart')
    for name in ('dart', 'include', 'models'):
        shutil.copytree(ROOT / name, folder / name, ignore=shutil.ignore_patterns('.dart_tool', '*.gguf'))
    (folder / 'tests').mkdir()
    shutil.copy(ROOT / 'tests/times.tsv', folder / 'tests')
    processor = {'x86_64': 'x64', 'amd64': 'x64'}.get(platform.machine().lower(), 'arm64')
    target = f'{platform.system().lower().replace("darwin", "macos")}_{processor}'
    with (folder / 'dart/pubspec.yaml').open('a') as f:
        f.write(f"\nhooks:\n  user_defines:\n    rife_cpp:\n      {target}: '{built('rife_stub_shared').as_posix()}'\n")
    dart(folder / 'dart', 'pub', 'get')
    return folder / 'dart'


def dart(package, *arguments, **settings):
    """Dart writes to stdout what fails"""
    r = subprocess.run(
        [DART, *arguments], cwd=package, env=os.environ | settings, stdout=PIPE, stderr=STDOUT, check=False
    )
    assert r.returncode == 0, r.stdout.decode(errors='replace')


def test_format_and_analysis(package):
    dart(package, 'format', '--output=none', '--set-exit-if-changed', '.')
    dart(package, 'analyze', '--fatal-infos')


def test_around_the_stand_in(package, small_model, tmp_path):
    log = tmp_path / 'log'
    log.touch()
    dart(package, 'test', '-r', 'expanded', RIFE_MODEL=str(small_model), RIFE_STUB_LOG=str(log), RIFE_STUB_MS='50')
    lines = log.read_text().splitlines()
    assert sum(line.startswith('open') for line in lines) == sum(line.startswith('close') for line in lines) > 0
