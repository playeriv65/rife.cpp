"""Who computes where nobody has chosen: a GPU that runs the engine, else the processor, and that is said. With a stand-in for both; the pictures of the real
engine for the processor are in test_engine.py."""
# ruff: noqa: F811

import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

import pytest
from conftest import BUILD, ROOT, built
from test_letters import folder, write  # noqa: F401
from test_program import program, pytestmark, rife  # noqa: F401

PROCESSOR = {'id': 'cpu', 'name': 'stub processor', 'uuid': 'cpu', 'driver': 'none 1', 'kernels': 'avx2'}


@pytest.fixture
def computer(monkeypatch, tmp_path):
    """gpus: "none", "no Vulkan", "old" for one without what the engine needs, "software" for a driver that computes on the processor; lacks: what the processor does"""

    def be(gpus='', lacks=''):
        monkeypatch.setenv('RIFE_STUB_LOG', str(tmp_path / 'log'))
        monkeypatch.setenv('RIFE_STUB_GPUS', gpus)
        monkeypatch.setenv('RIFE_STUB_CPU', lacks)
        monkeypatch.setenv('XDG_CACHE_HOME', str(tmp_path / f'cache {gpus} {lacks}'))

    return be


def opened(tmp_path):
    """Whether each engine that was opened is that of the processor"""
    log = tmp_path / 'log'
    lines = log.read_text().splitlines() if log.exists() else []
    log.unlink(missing_ok=True)
    return ['cpu' in lines[i - 1 : i] for i, line in enumerate(lines) if line.startswith('open')]


def between(program, folder, *options):
    command = [
        program,
        'images.between',
        'first=in/f_001.png',
        'second=in/f_002.png',
        'output=out.png',
        '--yes',
        *options,
    ]
    return subprocess.run(command, cwd=folder, capture_output=True, text=True, check=False)


@pytest.mark.parametrize(
    'gpus, ids, chosen, says',
    [
        ('', ['0', '1', 'cpu'], False, None),
        ('old', ['cpu', '0'], True, 'old: the driver has no scalarBlockLayout'),
        ('none', ['cpu'], True, 'there is none'),
        ('no Vulkan', ['cpu'], True, 'Vulkan does not start'),
        ('software', ['cpu', '0'], True, 'is software'),
    ],
)
def test_the_processor_only_replaces_what_does_not_work(
    rife, program, folder, computer, tmp_path, gpus, ids, chosen, says
):
    computer(gpus)
    assert [d['id'] for d in rife('device.list')['items']] == ids
    done = between(program, folder)
    assert done.returncode == 0 and set(opened(tmp_path)) == {chosen}
    if says:
        assert len(re.findall('the processor computes: stub processor', done.stderr)) == 1 and says in done.stderr
    else:
        assert not done.stderr
    assert between(program, folder, 'device=cpu').stderr == '' and set(opened(tmp_path)) == {True}


def test_a_gpu_that_was_asked_for_is_not_replaced(rife, program, folder, computer, tmp_path):
    for gpus in ('old', 'none'):
        computer(gpus)
        refused = between(program, folder, 'device=0')
        assert refused.returncode and 'no_device' in refused.stdout and opened(tmp_path) == []


def test_a_processor_that_cannot(rife, program, folder, computer, tmp_path):
    computer('', 'lacks AVX2')
    assert [d['id'] for d in rife('device.list')['items']] == ['0', '1']
    assert 'lacks AVX2' in between(program, folder, 'device=cpu').stdout
    computer('none', 'lacks AVX2')
    assert between(program, folder).returncode and opened(tmp_path) == []
    computer('no Vulkan', 'lacks AVX2')
    assert 'Vulkan does not start' in between(program, folder).stdout
    assert rife('device.list', status=2)['code'] == 'no_device'


def test_it_is_described_and_timed(rife, computer):
    computer('none')
    assert rife('device.list')['items'] == [PROCESSOR]
    assert {k: v for k, v in rife('device.describe').items() if k in ('id', 'kind', 'runs')} == {
        'id': 'cpu',
        'kind': 'cpu',
        'runs': True,
    }
    found = rife('device.presets', extent='brief')
    assert (found['device'], found['processor']) == ('stub processor', True) and found['sizes'] and 'rates' not in found
    assert 'only GPUs' in rife('device.rates', status=1)['message']


def test_letters_of_the_other_program(program, folder, computer, tmp_path):
    computer()
    monkey = ['-i', 'in', '-o', 'out', '-g', '-1']
    subprocess.run([program, *monkey], cwd=folder, capture_output=True, check=True)
    assert set(opened(tmp_path)) == {True}
    listed = subprocess.run([program, '-l'], capture_output=True, text=True, check=True).stdout
    assert listed.splitlines() == ['0: stub', '1: old', '-1: stub processor']


@pytest.mark.skipif(os.name == 'nt' or not shutil.which('nm'), reason='needs nm')
def test_nothing_of_the_file_for_one_kind_of_processor_can_be_taken_by_others():
    """A function of the C++ library in it could become that of the whole program, which then would not start on older processors"""
    (compiled,) = (p for kind in ('avx2', 'neon') for p in BUILD.glob(f'CMakeFiles/rife_cpu.dir/**/{kind}.cpp.o'))
    symbols = subprocess.run(['nm', '-C', compiled], capture_output=True, text=True, check=True).stdout.splitlines()
    shared = [line for line in symbols if line.split()[-2 if line.startswith(' ') else 1] not in 'tbrdnN']
    assert [line.split(maxsplit=2)[2] for line in shared if 'U' not in line.split()[:2]] == [
        f'cpu::{compiled.name.partition(".")[0]}()'
    ], shared


@pytest.mark.skipif(not hasattr(os, 'sched_setaffinity'), reason='needs the affinity of Linux')
def test_one_core_is_left_to_others(small_model):
    """Of four or more; the caller computes too, so the engine has one thread less than it uses"""
    of_a_core = {}
    for i in os.sched_getaffinity(0):
        siblings = Path(f'/sys/devices/system/cpu/cpu{i}/topology/thread_siblings_list').read_text()
        of_a_core.setdefault(siblings, i)
    if len(of_a_core) < 5:
        pytest.skip('needs five cores')
    code = f"""
import os, sys
sys.path.insert(0, {str(ROOT / 'python')!r})
os.sched_setaffinity(0, map(int, sys.argv[1:]))
from rife.library import Library, Video
library = Library({str(built('rife'))!r})
library.gpu_count()
before = len(os.listdir('/proc/self/task'))
network = library.open({str(small_model)!r}, Video(64, 64, 8, 1, 1, 0), gpu=-1)
print(len(os.listdir('/proc/self/task')) - before)
"""
    for cores, threads in ((1, 1), (3, 3), (4, 3), (5, 4)):
        some = [str(i) for i in list(of_a_core.values())[:cores]]
        said = subprocess.run([sys.executable, '-c', code, *some], capture_output=True, text=True, check=True).stdout
        assert int(said) == threads - 1, cores
