"""site/publish.sh: what a server has is whole at every moment, whatever happens to the copy. A folder takes the place of the server, for rsync the same."""

import os
import shutil
import subprocess
import sys

import pytest
from conftest import ROOT

pytestmark = pytest.mark.skipif(sys.platform == 'win32' or not shutil.which('rsync'), reason='needs rsync')


@pytest.fixture
def site(tmp_path):
    out = tmp_path / 'out'
    for name in (
        'files/v1/setup.exe',
        'files/models-1/a.gguf',
        'files/models.json',
        'files/engines.json',
        'kit/0123/app.js',
        'index.html',
    ):
        (out / name).parent.mkdir(parents=True, exist_ok=True)
        (out / name).write_text(f'{name} 1')
    (tmp_path / 'server').mkdir()
    return out


def publish(site, place=None, **env):
    place = place or site.parent / 'server'
    return subprocess.run(
        [ROOT / 'site/publish.sh', site, place], capture_output=True, text=True, check=False, env=os.environ | env
    )


def shown(site, name='index.html'):
    return (site.parent / 'server/current' / name).read_text()


def test_a_second_version_takes_the_place_of_the_first(site):
    assert publish(site).returncode == 0
    server = site.parent / 'server'
    first = (server / 'current').readlink()
    assert (server / 'files/v1/setup.exe').read_text() == 'files/v1/setup.exe 1'
    assert shown(site) == 'index.html 1' and shown(site, 'kit/0123/app.js') and not (server / 'current/files').exists()
    (site / 'index.html').write_text('new page')
    (site / 'files/models.json').write_text('new catalog')
    (site / 'files/engines.json').write_text('new list')
    (site / 'files/models-1/a.gguf').unlink()  # the server keeps what the folder no longer has
    second = publish(site, PATH=f'{clock(site, 1)}:{os.environ["PATH"]}')
    assert second.returncode == 0, second.stderr
    assert shown(site) == 'new page' and (server / 'files/models.json').read_text() == 'new catalog'
    assert (server / 'files/engines.json').read_text() == 'new list'
    assert (server / 'files/models-1/a.gguf').exists() and (server / first / 'index.html').read_text() == 'index.html 1'


def clock(site, number):
    """`date` of another second"""
    folder = site.parent / f'bin{number}'
    folder.mkdir()
    (folder / 'date').write_text(f'#!/bin/sh\necho 20990101-00000{number}\n')
    (folder / 'date').chmod(0o755)
    return folder


def test_only_the_last_five_versions_stay(site):
    for i in range(7):
        assert publish(site, PATH=f'{clock(site, i)}:{os.environ["PATH"]}').returncode == 0
    versions = sorted(p.name for p in (site.parent / 'server/versions').iterdir())
    assert versions == [f'20990101-00000{i}' for i in range(2, 7)] and shown(site) == 'index.html 1'


def test_a_file_that_is_there_never_changes(site):
    publish(site)
    before = (site.parent / 'server/current').readlink()
    (site / 'files/v1/setup.exe').write_text('another')
    (site / 'files/v1/more.zip').write_text('more')
    r = publish(site, PATH=f'{clock(site, 1)}:{os.environ["PATH"]}')
    assert r.returncode and 'v1/setup.exe' in r.stderr
    files = site.parent / 'server/files'
    assert (files / 'v1/setup.exe').read_text() == 'files/v1/setup.exe 1' and not (files / 'v1/more.zip').exists()
    assert (site.parent / 'server/current').readlink() == before


def test_a_copy_that_breaks_off_announces_nothing(site):
    """rsync that fails at its n-th call"""
    publish(site)
    server = site.parent / 'server'
    before = (server / 'current').readlink()
    (site / 'files/models.json').write_text('new catalog')
    (site / 'files/v2').mkdir()
    (site / 'files/v2/setup.exe').write_text('2')
    for n in (1, 2, 3):
        folder = clock(site, n)
        real = shutil.which('rsync')
        (folder / 'rsync').write_text(
            f'#!/bin/sh\necho >> {folder}/calls\n[ $(wc -l < {folder}/calls) = {n} ] && exit 12\nexec {real} "$@"\n'
        )
        (folder / 'rsync').chmod(0o755)
        assert publish(site, PATH=f'{folder}:{os.environ["PATH"]}').returncode, n
        assert (server / 'current').readlink() == before, n
        assert (server / 'files/models.json').read_text() == 'files/models.json 1', n
