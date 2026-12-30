"""The model has one name, "RIFE 4.25 lite enhanced", wherever people meet it: programs, pages, packages for other languages and the texts of the repository."""

import re
from pathlib import Path

from conftest import ROOT

TEXTS = {
    *('.md', '.txt', '.json', '.yml', '.toml', '.arb', '.html', '.astro', '.iss', '.sh', '.xml', '.gradle', '.kts'),
    *('.h', '.c', '.cpp', '.in', '.py', '.ts', '.js', '.mjs', '.dart', '.kt', '.java', '.swift', '.lua', '.vpy'),
}
MADE = re.compile(r'build.*|dist|node_modules|package|out|\..*')  # folders; those of a computer, not of the repository
EARLIER = re.compile(r'lite[-_ ]exits|\bnightly\b', re.IGNORECASE)
# The renaming of files itself, the notes that tell of it, and the tests that run at night
KNOWN = {'cli/models.cpp', 'docs/release_notes.md', 'tests/test_models.py', 'tests/test_names.py', 'tools/nightly.py'}


def texts(folder: Path):
    for path in sorted(folder.iterdir()):
        if path.is_dir():
            if not MADE.fullmatch(path.name) or path.name == '.github':
                yield from texts(path)
        elif path.suffix in TEXTS or path.name == 'NOTICE':
            yield path


def test_the_earlier_names_are_nowhere():
    found = [
        f'{name}:{number}: {line.strip()[:120]}'
        for path in texts(ROOT)
        if (name := path.relative_to(ROOT).as_posix()) not in KNOWN
        for number, line in enumerate(path.read_text(encoding='utf-8', errors='replace').splitlines(), 1)
        if EARLIER.search(line.replace('tools/nightly.py', ''))
    ]
    assert not found, '\n'.join(found)
