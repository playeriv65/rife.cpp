"""What we tell others about size, speed and power is in docs/numbers.md: an old figure anywhere else fails here."""

import re
import sys

from conftest import ROOT

sys.path.insert(0, str(ROOT / 'tools'))
import speed_pictures

FOR_OTHERS = (
    'README*.md', 'players/*/README.md', 'vapoursynth/README.md', 'python/README.md', 'dart/README.md', 'comfyui/README.md',
    'swift/README.md', 'android/README.md', 'android/media3/README.md', 'web/npm/README.md', 'docs/release_notes.md',
    'site/src/pages/**/mpv-lazy.md', 'site/src/texts.ts',
)  # fmt: skip
UNITS = {'FPS': 'FPS', 'ms': 'ms', '毫秒': 'ms', 'MB': 'MB', 'W': 'W', 's': 's', '秒': 's'}
FIGURE = re.compile(r'(?<![\w.])(\d+(?:\.\d+)?)[ \u00a0]?(FPS|ms|毫秒|MB|W|s|秒)(?![A-Za-z])')


def known():
    """The values of every unit: the numbers in the tables under a heading that names it"""
    found = {unit: set() for unit in UNITS.values()}
    for part in (ROOT / 'docs/numbers.md').read_text(encoding='utf-8').split('\n## ')[1:]:
        unit = re.search(r'\((\w+)\)$', part.splitlines()[0])[1]
        if unit == 'FPS':
            for row in speed_pictures.rows('Full speed'):
                found['FPS'].add(float(row['FPS']))
                found['ms'].update([float(row['mean ms']), float(row['P99 ms'])])
            continue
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
            figures = [(f, UNITS[u]) for f, u in FIGURE.findall(line)]
            wrong += [
                f'{path.relative_to(ROOT)}:{number}: {f.strip()} {u}'
                for f, u in figures
                if not is_known(f.strip(), values[u])
            ]
    assert not wrong, '\n'.join(wrong)


def test_the_pictures_show_the_numbers():
    for name, drawn in speed_pictures.pictures().items():
        assert (ROOT / name).read_text(encoding='utf-8') == drawn, f'{name}: python tools/speed_pictures.py'


def test_measured_rates():
    rows = speed_pictures.rows('Full speed')
    for row in rows:
        fps, frames, seconds = int(row['FPS']), int(row['frames']), float(row['seconds'])
        assert frames >= 240 and seconds >= 5
        # The printed FPS and seconds are rounded independently.
        assert abs(fps * seconds - frames) <= 0.5 * seconds + 0.005 * (fps + 0.5), row
        assert abs(fps * float(row['mean ms']) - 1000) <= 20, row
    for name in ('README.md', 'README.zh.md'):
        lines = (ROOT / name).read_text(encoding='utf-8').splitlines()
        table = [
            line.strip('|').split('|')
            for line in lines
            if line.startswith('| `level`') or re.match(r'^\| `\d+-\d+`', line)
        ]
        assert len(table) == 7
        for level, *cells in table[1:]:
            for device, cell in zip(table[0][1:], cells, strict=True):
                matches = [
                    r['FPS']
                    for r in rows
                    if r['device'] == device.strip() and r['level'] == level.split('`')[1] and r['video'] == '1080p'
                ]
                assert matches == [cell.strip()], (name, device, level)


def test_table_precision():
    for name in ('docs/numbers.md', 'README.md', 'README.zh.md'):
        unit = None
        header = None
        for line in (ROOT / name).read_text(encoding='utf-8').splitlines():
            if line.startswith('## '):
                unit = line.split('(')[-1].rstrip(')')
            if line.startswith('| `level`') and name.startswith('README'):
                unit = 'FPS'
            if not line.startswith('|'):
                header = None
                continue
            if unit not in ('FPS', 'ms', 's', 'W'):
                continue
            cells = [c.strip() for c in line.strip('|').split('|')]
            if header is None:
                header = cells
                continue
            if name.startswith('README'):
                if not re.match(r'^`\d+-\d+`', cells[0]):
                    continue
                values = [(v, 0) for v in cells[1:]]
            elif unit == 'FPS':
                values = zip(cells[4:], (0, 0, 2, 2, 2), strict=True)
            else:
                values = [
                    (v, 1 if unit == 'W' else 2)
                    for h, c in zip(header[1:], cells[1:], strict=True)
                    if h not in ('cores', 'version', 'commit', 'date')
                    for v in c.split(' / ')
                ]
            for value, digits in values:
                if re.fullmatch(r'\d+(?:\.\d+)?', value):
                    assert len(value.partition('.')[2]) == digits, (name, line, value)
