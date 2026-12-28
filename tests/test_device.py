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
    assert list(features) == [
        'fp16',
        'fp16_storage',
        'matrix',
        'matrix_int8',
        'cubic',
        'on_chip',
        'subgroups',
        'timestamps',
    ]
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


OPTIONAL = (
    'VK_KHR_driver_properties VK_KHR_shader_float_controls VK_EXT_subgroup_size_control VK_KHR_buffer_device_address '
    'VK_KHR_8bit_storage VK_KHR_vulkan_memory_model VK_KHR_maintenance4'
)


@pytest.mark.skipif(bool(GPU), reason='a GPU has what it has')
@pytest.mark.parametrize(
    'version, lacks, missing',
    [
        ('1.1', '', None),
        ('1.2', '', None),
        ('1.1', OPTIONAL, None),
        ('1.1', 'VK_KHR_shader_float16_int8', None),
        ('1.2', 'VK_EXT_scalar_block_layout VK_KHR_16bit_storage', None),  # a part of that version
        ('1.1', 'VK_EXT_scalar_block_layout', 'scalarBlockLayout'),
        (
            '1.4',
            'shaderFloat16 storageBuffer16BitAccess scalarBlockLayout',
            'storageBuffer16BitAccess, scalarBlockLayout',
        ),
        ('1.0', '', 'Vulkan 1.1'),
        ('1.3', 'HOST_CACHED', None),  # Mali-G720, driver r44p1: no memory is both coherent and cached
    ],
)
def test_runs_where_the_features_are(small_model, version, lacks, missing):
    """Whatever the version of Vulkan. The same words in the description and when it refuses to compute"""
    asks = f"""
import sys
import numpy as np
sys.path.insert(0, {str(ROOT / 'python')!r})
from rife.library import Library, Video, frame
library = Library({str(built('rife_emulated'))!r})
print((library.describe_gpu(0).contents.missing or b'').decode())
y, x = np.mgrid[:64, :64]
films = [[np.uint8(128 + 90 * np.sin((x + 3 * n) / 9) * np.cos(y / 7))] * 3 for n in (0, 1)]
try:
    with library.open({str(small_model)!r}, Video(64, 64, 8, 0, 0, 1)) as network:
        made = network.interpolate(*(frame(f, n + 1, full_range=1) for n, f in enumerate(films)), 0.5)
        print(round(float(np.abs(made[0] - (films[0][0] / 2 + films[1][0] / 2)).mean()), 1), network.kernels())
except RuntimeError as e:
    print(e)
"""

    def said(**environment):
        done = subprocess.run([sys.executable, '-c', asks], capture_output=True, text=True, env={**os.environ, 'RIFE_STEP': 'plain', **environment}, check=True)  # fmt: skip
        return done.stdout.splitlines()

    why, last = said(RIFE_VULKAN=version, RIFE_LACKS=lacks)
    if missing:
        assert why == f'the driver has no {missing}; update the graphics driver'
        assert last.endswith('cannot run the network: ' + why)
    else:
        assert ['', last] == said() and last.endswith(' plain') and why == ''


@pytest.mark.skipif(bool(GPU), reason='a GPU has what it has')
def test_a_driver_that_crashes_at_its_own_cache_does_so_once(small_model, tmp_path):
    """PowerVR DXT-48-1536, driver 25.1@6794074: every start crashed, until somebody deleted the file"""
    opens = f"""
import sys
sys.path.insert(0, {str(ROOT / 'python')!r})
from rife.library import Library, Video
library = Library({str(built('rife_emulated'))!r})
open(f'{tmp_path}/pipelines-{{library.describe_gpu(0).contents.id.decode()}}.bin', 'ab').write(bytes(int(sys.argv[1])))
library.open({str(small_model)!r}, Video(64, 64, 8, 0, 0, 1), cache={str(tmp_path)!r}).close()
"""

    def crashes(size, **environment):
        done = subprocess.run([sys.executable, '-c', opens, str(size)], capture_output=True, text=True, env={**os.environ, 'RIFE_STEP': 'plain', **environment}, check=False)  # fmt: skip
        return done.returncode != 0

    fault = {'RIFE_LACKS': 'pipeline cache'}
    assert not crashes(100)
    assert [crashes(size, **fault) for size in (100, 0)] == [True, False]
    assert not crashes(100) and not list(tmp_path.glob('*.reading'))
