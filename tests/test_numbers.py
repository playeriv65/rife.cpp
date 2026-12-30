"""What we tell others about size, speed and power is in docs/numbers.md: an old figure anywhere else fails here."""

import re
import sys

from conftest import ROOT

sys.path.insert(0, str(ROOT / 'tools'))
import speed_pictures

FOR_OTHERS = (
    'README*.md', 'app/README*.md', 'players/*/README.md', 'vapoursynth/README.md', 'python/README.md', 'dart/README.md', 'comfyui/README.md',
    'swift/README.md', 'android/README.md', 'android/media3/README.md', 'web/npm/README.md', 'docs/release_notes.md', 'docs/kit_release_notes.md',
    'site/src/pages/**/mpv-lazy.md', 'site/src/texts.ts',
)  # fmt: skip
UNITS = {'ms': 'ms', '毫秒': 'ms', 'MB': 'MB', 'W': 'W', 's': 's', '秒': 's'}
FIGURE = re.compile(r'(?<![\w.])(\d+(?:\.\d+)?)[ \u00a0]?(ms|毫秒|MB|W|s|秒)(?![A-Za-z])')
CELL = re.compile(r'\d+\.\d+(?: / \d+\.\d+)*')


def known():
    """The values of every unit: the numbers in the tables under a heading that names it"""
    found = {unit: set() for unit in UNITS.values()}
    for part in (ROOT / 'docs/numbers.md').read_text(encoding='utf-8').split('\n## ')[1:]:
        unit = re.search(r'\((\w+)\)$', part.splitlines()[0])[1]
        for cell in re.findall(r'(?<=\| )[\d./ ]+(?= \|)', part):
            found[unit] |= {float(v) for v in cell.split(' / ') if re.fullmatch(r'\d+(\.\d+)?', v)}
    return found


def is_known(figure, values):
    """As it stands in docs/numbers.md, or rounded from there"""
    digits = len(figure.partition('.')[2])
    return any(abs(float(figure) - v) <= 0.5 * 10**-digits + 1e-9 for v in values)


def test_every_figure_for_others_is_in_the_numbers():
    values, wrong = known(), []
    for path in sorted({p for pattern in FOR_OTHERS for p in ROOT.glob(pattern)}):
        for number, line in enumerate(path.read_text(encoding='utf-8').splitlines(), 1):
            figures = [
                (f, UNITS[u]) for f, u in FIGURE.findall(line) if (f, u) != ('20.8', 'ms')
            ]  # 1000 / 48, not measured
            if line.startswith('|'):  # tables have their unit in the text: times
                figures += [(f, 'ms') for c in line.split('|') if CELL.fullmatch(c.strip()) for f in c.split(' / ')]
            if 'images/speed-' in line:  # what the picture says, for those who do not see it
                figures += [(f, 'ms') for f in re.findall(r'\d+\.\d+', line)]
            wrong += [
                f'{path.relative_to(ROOT)}:{number}: {f.strip()} {u}'
                for f, u in figures
                if not is_known(f.strip(), values[u])
            ]
    assert not wrong, '\n'.join(wrong)


def test_the_pictures_show_the_numbers():
    for name, drawn in speed_pictures.pictures().items():
        assert (ROOT / name).read_text(encoding='utf-8') == drawn, f'{name}: python tools/speed_pictures.py'
