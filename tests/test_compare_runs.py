"""Results of a real device beside those of the last time."""

import json
import subprocess
import sys

from conftest import ROOT


def compare(folder, commit, *lines, name='card', status=0):
    text = '\n'.join(json.dumps(line) for line in lines)
    r = subprocess.run([sys.executable, ROOT / 'tools/compare_runs.py', folder, name, commit], input=text, text=True, capture_output=True)  # fmt: skip
    assert r.returncode == status, r.stdout + r.stderr
    return r.stdout


def row(value, what='4K, best', better='lower', **more):
    return {'what': what, 'value': value, 'unit': 'ms', 'better': better, **more}


def test_only_what_got_worse_counts(tmp_path):
    assert 'nothing to compare with' in compare(
        tmp_path, 'a', row(10), row(40, 'jumps', 'higher'), row(31, 'battery', 'none')
    )
    assert 'worse' not in compare(tmp_path, 'b', row(10.2), row(39.5, 'jumps', 'higher'), row(90, 'battery', 'none'))
    out = compare(tmp_path, 'c', row(10.8), row(60, 'jumps', 'higher'), row(1, 'battery', 'none'), status=1)
    assert '| 4K, best | 10.8 ms | 10 ms | +8.0% worse |' in out and out.count('worse') == 1
    assert '| 4K, best |' in out.splitlines()[4]  # bad ones first
    # Beside another device nothing is compared, and a row may allow more
    assert 'nothing to compare with' in compare(tmp_path, 'c', row(99), name='phone')
    assert 'worse' not in compare(tmp_path, 'd', row(108, limit=10), name='phone')


def test_small_steps_add_up(tmp_path):
    """Each within the limit of the one before: the best run so far is what counts"""
    for commit, value, status in (('a', 10, 0), ('b', 10.2, 0), ('c', 10.4, 1)):
        compare(tmp_path, commit, row(value), status=status)


def test_a_wrong_picture_and_a_missing_row(tmp_path):
    picture = lambda value: {'what': 'picture', 'value': value, 'unit': 'dB', 'better': 'higher', 'least': 45}
    assert 'worse' not in compare(tmp_path, 'a', picture(60), row(3))
    assert 'missing' in compare(tmp_path, 'b', picture(60), status=1)
    assert 'below 45' in compare(tmp_path, 'c', picture(44), row(3), status=1)


def test_fewer_completed_frames_with_the_same_gpu_times(tmp_path):
    item = {'level': '720-5', 'gpu_mean_ms': 2, 'gpu_p95_ms': 3, 'cpu_mean_ms': 1}
    for commit, fps, status in (('a', 200, 0), ('b', 180, 1)):
        compare(tmp_path, commit, {'size': '1080p', 'items': [dict(item, fps=fps)]}, status=status)
