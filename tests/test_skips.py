"""tests/skips.toml has every test that a computer of GitHub skips: a skip that is missing there shows here, before the push, and not only on Windows."""

import inspect
import re
import tomllib

from conftest import ROOT


def test_every_skip_is_listed(request):
    """Looks at the source of the tests of this run: a skip that names a system needs a line for it, and one in the
    middle of a test, which depends on the programs of the computer, a line for a system that gets so far"""
    listed = tomllib.loads((ROOT / 'tests/skips.toml').read_text())
    listed = {part: {name.partition('[')[0] for name in names} for part, names in listed.items()}
    missing = set()
    for item in request.session.items:
        own = inspect.getsource(item.function)
        whole = re.search(r'^pytestmark = .*?(?=^\S)', inspect.getsource(item.module), re.M | re.S)  # of the file
        conditions = ' '.join(re.findall(r'skipif\((.*?)reason=', own + (whole[0] if whole else ''), re.S))
        name = f'{item.path.name}::{item.originalname}'
        skipped = [('windows', r"== '(win32|nt)'|!= 'linux'|\bWINDOWS\b"), ('linux', r"!= '(win32|nt)'")]
        skipped = {part for part, condition in skipped if re.search(condition, conditions)}
        missing |= {f'[{part}] {name}' for part in skipped if name not in listed[part]}
        others = {'linux', 'windows'} - skipped
        if re.search(r'pytest\.skip\(', own) and not any(name in listed[part] for part in others):
            missing.add(f'[{"] or [".join(sorted(others))}] {name}')
    assert not missing, f'not in tests/skips.toml: {sorted(missing)}'
