"""Which way to compute a layer is taken from its times (src/core/tuning.h), and for which maps it counts (cuts.h)"""

import ctypes as c
import json
import os
import subprocess

import pytest
from conftest import built


@pytest.fixture(scope='module')
def core():
    return c.CDLL(str(built('rife_core')))


def doubles(values):
    return (c.c_double * len(values))(*values)


ROUNDS = 12
JITTER = [0, 0.004, -0.004, 0.002, -0.002, 0.003]  # shares


def rounds(*ways, late=0):
    """Times of the ways, the first of which is the present one; `late`: how many percent slower the others are in the second half"""
    return [
        [w * (1 + JITTER[(i + n) % 6]) * (1 + late / 100 * (n > 0 and i >= ROUNDS // 2)) for n, w in enumerate(ways)]
        for i in range(ROUNDS)
    ]


@pytest.mark.parametrize(
    'times, way',
    [
        (rounds(10, 9, 11), 1),
        (rounds(10, 9, 8), 2),
        (rounds(10, 10, 11), 0),
        (rounds(10, 9.95), 0),  # within the noise
        (rounds(10, 9.5, late=8), 0),  # only fast at first
        ([[10, 5 + 6 * (i % 2)] for i in range(ROUNDS)], 0),  # now fast, now slow
        ([[1, 0.5]], 0),  # one round confirms nothing
    ],
)
def test_the_fastest_way(core, times, way):
    flat = [t for r in times for t in r]
    assert core.fastest_way_of(doubles(flat), len(times), len(times[0])) == way


@pytest.mark.parametrize(
    'ms, steady',
    [
        ([1, 1.01, 0.99] * 5, 1),
        ([1] * 9 + [2], 1),  # one hiccup
        ([1, 1.4] * 5, 0),  # another program computes now and then
        ([2 - i / 10 for i in range(10)], 0),  # the clock still rises
        ([], 0),
    ],
)
def test_a_quiet_gpu(core, ms, steady):
    assert core.is_steady(doubles(ms), len(ms)) == steady


@pytest.mark.parametrize(
    'layer, places, cut',
    [
        ('res 24 24', 1000, (2, 4, 2)),
        ('res 24 24', 1200, (2, 4, 2)),
        ('res 24 24', 3000, (0, 0, 0)),  # nearer to the one that stays as the rules say
        ('res 24 24', 400, (0, 0, 0)),  # too far from all
        ('res 24 24', 9000, (0, 0, 0)),
        ('last 24 24', 1000, (0, 0, 0)),
    ],
)
def test_maps_of_nearly_the_size(core, layer, places, cut):
    found = (c.c_int * 3)()
    core.cut_of(layer.encode(), places, found)
    assert tuple(found) == cut


@pytest.fixture
def rife(small_model, tmp_path):
    """The program with a stand-in for the network, whose tuning gains 0.1 ms on every level"""
    program, log = built('rife_program_stub', program=True), tmp_path / 'log'

    def rife(action, *values, stdin=None, **environment):
        log.write_text('')
        env = {**os.environ, 'XDG_CACHE_HOME': str(tmp_path), 'LOCALAPPDATA': str(tmp_path), 'RIFE_STUB_LOG': str(log)}
        model = [f'model={small_model}'] if action in ('device.tune', 'device.benchmark') else []
        command = [program, action, *model, *values]
        done = subprocess.run(command, stdin=stdin, capture_output=True, text=True, env=env | environment, check=False)
        return json.loads(done.stdout), done.stderr, log.read_text()

    return rife


FILM = 'width=64', 'height=64', 'seconds=0.1'


def test_tuning_counts_for_every_program_until_it_is_forgotten(rife):
    assert 'tuned' not in rife('device.describe')[0]
    assert 'tuned' not in rife('device.benchmark', *FILM)[2]
    made, said, _ = rife('device.tune', '--progress')
    steps = [json.loads(line)['progress'] for line in said.splitlines()]
    assert steps[0] == 0 and steps[-1] == 1 and len(steps) > 2 and steps == sorted(set(steps))
    first = made['items'][0]
    assert (first['width'], first['height'], first['before_ms'], first['after_ms']) == (1920, 1080, 2, 1.9)
    assert {item['width'] for item in made['items']} == {1920, 3840} and made['items'][-1]['level'] == 'all/1'
    assert rife('device.describe')[0]['tuned'] == {'current': True, 'items': made['items']}
    assert 'tuned' in rife('device.benchmark', *FILM)[2]
    assert rife('device.untune')[0]['ok'] and rife('device.untune')[0]['ok']
    assert 'tuned' not in rife('device.describe')[0]
    assert 'tuned' not in rife('device.benchmark', *FILM)[2]


@pytest.mark.parametrize('other', [{'RIFE_STUB_DRIVER': 'none 2'}, {'RIFE_STUB_KERNELS': 'matrix 16x16x16'}])
def test_tuning_of_another_driver_or_other_kernels_is_not_used(rife, other):
    rife('device.tune')
    assert 'tuned' not in rife('device.benchmark', *FILM, **other)[2]
    if 'RIFE_STUB_DRIVER' in other:
        assert rife('device.describe', **other)[0]['tuned'] == {'current': False, 'items': []}


def test_a_busy_gpu_keeps_what_it_has(rife):
    before = rife('device.tune')[0]['items']
    assert rife('device.tune', RIFE_STUB_BUSY='1')[0]['error']['code'] == 'device_busy'
    assert rife('device.describe')[0]['tuned']['items'] == before


def test_a_cancelled_tuning_leaves_nothing(rife):
    said = rife('device.tune', '--watch-stdin', stdin=subprocess.DEVNULL, RIFE_STUB_MS='200')[0]
    assert said['error']['code'] == 'cancelled'
    assert 'tuned' not in rife('device.describe')[0]
