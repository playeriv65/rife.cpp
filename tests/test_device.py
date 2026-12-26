"""What the program says about a GPU: `device.describe` and `device.rates` with the real engine, on Mesa's Vulkan for the CPU unless RIFE_GPU names one."""

import json
import os
import subprocess
import sys

import pytest
from conftest import GPU, LAVAPIPE, ROOT, built

pytestmark = [pytest.mark.engine, pytest.mark.skipif(not (GPU or LAVAPIPE), reason='needs a Vulkan driver')]


def ask(action, status=0, **environment):
    program = built('rife', program=True)
    done = subprocess.run([program, action], capture_output=True, text=True, env={**os.environ, **environment}, check=False)  # fmt: skip
    assert done.returncode == status, done
    return json.loads(done.stdout)


def test_describes_the_device():
    listed, device = ask('device.list')['items'][0], ask('device.describe')
    assert {k: device[k] for k in listed} == listed
    assert device['runs'] is True and 'missing' not in device
    assert tuple(map(int, device['vulkan'].split('.')))[:2] >= (1, 3)
    assert device['memory_gb'] > 0.1
    features = {f['id']: f for f in device['features']}
    assert list(features) == ['fp16', 'fp16_storage', 'matrix', 'matrix_int8', 'cubic', 'on_chip', 'subgroups', 'timestamps']
    assert all(f['name'] and f['technical'] for f in features.values())
    assert features['fp16']['present'] and features['fp16']['use'] == 'used'
    assert features['fp16_storage']['present'] and features['fp16_storage']['use'] == 'needed'
    assert features['timestamps']['use'] == 'needed' and features['timestamps']['value'].endswith(' ns')
    assert (features['matrix']['use'] == 'used') == device['kernels'].startswith('matrix')
    if not GPU:
        assert (device['kind'], device['kernels']) == ('cpu', 'plain')


def test_measures_the_device():
    rates = ask('device.rates')
    for name in 'read_gb_s', 'write_gb_s', 'copy_gb_s', 'fp16_tflops', 'fp32_tflops', 'gsamples_s':
        assert rates[name] > 0, name
    assert ('matrix_tflops' in rates) == ask('device.describe')['kernels'].startswith('matrix')


@pytest.mark.skipif(bool(GPU), reason='a GPU has what it has')
def test_names_what_a_device_lacks(small_model):
    """The same words in the description and when it refuses to compute"""
    asks = f"""
import ctypes as c, sys
sys.path.insert(0, {str(ROOT / 'python')!r})
from rife.library import Library, Video
library = Library({str(built('rife_emulated'))!r})
try:
    library.open({str(small_model)!r}, Video(64, 64, 8, 1, 1, 0))
except RuntimeError as e:
    print(e)
"""
    lacks = {**os.environ, 'RIFE_LACKS': 'shaderFloat16 storageBuffer16BitAccess scalarBlockLayout'}
    said = subprocess.run([sys.executable, '-c', asks], capture_output=True, text=True, env=lacks, check=True).stdout
    assert said.strip().endswith('cannot run the network: the driver has no storageBuffer16BitAccess, scalarBlockLayout')
