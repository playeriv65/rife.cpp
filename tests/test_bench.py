"""A transient fault between two good outputs must survive the rest of the batch."""

import json
import subprocess

import numpy as np
import pytest
from conftest import BUILD, LAVAPIPE, built


@pytest.mark.skipif(not LAVAPIPE, reason='needs Mesa Vulkan')
def test_one_bad_picture_in_a_thousand(tmp_path):
    if 'RIFE_BENCH:BOOL=ON' not in (BUILD / 'CMakeCache.txt').read_text():
        pytest.skip('needs RIFE_BENCH')
    output = subprocess.check_output([built('rife_test_samples', program=True)], cwd=tmp_path, text=True)
    single, persistent = map(json.loads, output.splitlines())
    assert single['checked'] == 1000 and single['wrong'] == 1 and single['first_wrong'] == 417
    assert single['wrong_runs'] == [dict(first=417, last=417, largest=9, next_right=True)]
    assert persistent['checked'] == 1000 and persistent['wrong'] == 584 and persistent['tolerance'] == 1
    assert persistent['wrong_runs'] == [dict(first=417, last=1000, largest=9, next_right=None)]


@pytest.mark.skipif(not LAVAPIPE, reason='needs Mesa Vulkan')
def test_wrong_reference_keeps_playback_time(tmp_path, small_model, monkeypatch):
    """One wrong reference must not cancel playback, or let a repeatable error pass."""
    if 'RIFE_BENCH:BOOL=ON' not in (BUILD / 'CMakeCache.txt').read_text():
        pytest.skip('needs RIFE_BENCH')
    clip = tmp_path / 'clip.bin'
    plane = 32 * 32 * 3 // 2
    clip.write_bytes(b'clip 32 32 8 1 1 0 32 0.4 0\n' + bytes([128]) * (2 * plane) + bytes(plane))
    dump = tmp_path / 'bad.map'
    monkeypatch.setenv('RIFE_WRONG_MAP', str(dump))
    # A zero luma reference would mean no check. Ones disagree with the mid-grey image.
    values = np.ones(48 * (1 + 4 + 5 + 2), dtype='<f4')
    (tmp_path / 'stages.bin').write_bytes(f'32 0 0 {values.size}\n'.encode() + values.tobytes())
    result = subprocess.run(
        [built('bench', program=True), small_model, clip, '--play', '24', '--seconds', '0.05'],
        cwd=tmp_path,
        capture_output=True,
        text=True,
    )
    assert result.returncode == 1, result.stderr
    rows = [json.loads(line) for line in result.stdout.splitlines() if line.startswith('{')]
    assert any('play' in row and row['mean_ms'] > 0 and row['picture_wrong'] for row in rows), result.stderr
    assert rows[-1]['first_wrong'] == 2
    assert rows[-1]['wrong'] == 4  # before playback, first pair, timed pair and after playback
    assert dump.read_bytes().startswith(b'picture ')


@pytest.mark.skipif(not LAVAPIPE, reason='needs Mesa Vulkan')
def test_wall_times_gpu_work_separately(tmp_path, small_model):
    """A GPU-only baseline must report GPU timestamps and the overlapping CPU fence wait."""
    if 'RIFE_BENCH:BOOL=ON' not in (BUILD / 'CMakeCache.txt').read_text():
        pytest.skip('needs RIFE_BENCH')
    clip = tmp_path / 'clip.bin'
    clip.write_bytes(b'clip 32 32 8 1 1 0 32 0.4 0\n' + bytes([128]) * (3 * 32 * 32 * 3 // 2))
    result = subprocess.run(
        [built('bench', program=True), small_model, clip, '--gpu-only', '--wall', '--seconds', '0.05'],
        cwd=tmp_path,
        capture_output=True,
        text=True,
    )
    rows = [json.loads(line) for line in result.stdout.splitlines() if line.startswith('{')]
    timed = next(row for row in rows if 'mean_ms' in row)
    assert 0 < timed['gpu_ms'] <= timed['mean_ms']
    assert 0 < timed['fence_ms'] <= timed['mean_ms']
    assert timed['mhz_samples'] == 0 and timed['mhz'] is None
