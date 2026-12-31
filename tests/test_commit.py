"""The commit that the measuring programs name (cmake/commit.cmake)"""

import os
import re
import subprocess

from conftest import ROOT


def written(source, out, **environment):
    script = ROOT / 'cmake/commit.cmake'
    env = {k: v for k, v in os.environ.items() if k != 'RIFE_COMMIT'} | environment
    subprocess.run(['cmake', f'-DSOURCE={source}', f'-DOUT={out}', '-P', script], check=True, env=env)
    return re.search(r'= "(.*)";', out.read_text())[1]


def test_the_commit_follows_the_repository(tmp_path):
    source, out = tmp_path / 'source', tmp_path / 'commit.cpp'
    source.mkdir()

    def git(*args):
        return subprocess.run(
            ['git', '-C', source, '-c', 'user.name=a', '-c', 'user.email=a@b', *args],
            check=True,
            capture_output=True,
            text=True,
        ).stdout.strip()

    git('init')
    (source / 'a').write_text('1')
    git('add', 'a')
    git('commit', '-m', 'a')
    commit = git('rev-parse', '--short=7', 'HEAD')
    assert written(source, out) == commit
    (source / 'a').write_text('2')
    assert written(source, out) == commit + '-dirty'
    assert written(source, out, RIFE_COMMIT='1234567') == '1234567'
