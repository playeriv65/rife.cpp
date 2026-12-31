"""A transient fault between two good outputs must survive the rest of the batch."""

import json
import subprocess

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
