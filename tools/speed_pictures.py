"""Draws docs/images/speed-*.svg, the bars of the READMEs, from docs/numbers.md: python tools/speed_pictures.py"""

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NUMBERS = 'docs/numbers.md'
CARD = 'Quadro RTX 6000'
FONT = '-apple-system,Segoe UI,Noto Sans,PingFang SC,Microsoft YaHei,Helvetica,Arial,sans-serif'
# text, second text, line, bars of others, our bars
COLOURS = {
    'light': ('#1f2328', '#59636e', '#d1d9e0', '#a8b0b9', '#2a78d6'),
    'dark': ('#f0f6fc', '#9198a1', '#3d444d', '#6b737c', '#3987e5'),
}
WORDS = {
    '': (f'Milliseconds for one new frame, 1920 × 1080, {CARD}', 'same model'),
    '.zh': (f'补一帧需要的毫秒数，1920 × 1080，{CARD}', '相同模型'),
}
APIS = {'ncnn': 'Vulkan', 'ncnn, no Winograd': 'no Winograd', 'PyTorch': 'CUDA', 'ONNX Runtime': 'CUDA', 'TensorRT': ''}
TOP, STEP, LEFT, WIDTH = 54, 34, 200, 575


def rows(heading):
    """The first table under a heading of docs/numbers.md, a dictionary for each row"""
    text = (ROOT / NUMBERS).read_text(encoding='utf-8').split(f'## {heading}', 1)[1].split('\n## ', 1)[0]
    lines = [
        [c.strip() for c in line.strip('|').split('|')]
        for line in re.search(r'(?:^\|.*\n)+', text, re.M)[0].splitlines()
    ]
    return [dict(zip(lines[0], line, strict=True)) for line in lines[2:]]


def bars(same):
    mean = lambda cell: float(cell.split(' / ')[0])
    others = [
        (r['engine'].split(',')[0], APIS[r['engine']], mean(r['mean / P99']), False)
        for r in rows('Beside other engines')
    ]
    ours = next(r for r in rows('One new 1080p frame') if r['device'] == f'{CARD}, Vulkan')
    own = [('original weights', same), ('`720/4`', '720/4'), ('`720/3`', '720/3')]
    return sorted(others, key=lambda b: -b[2]) + [('rife.cpp', label, mean(ours[c]), True) for c, label in own]


def picture(title, same, colours):
    text, second, line, other, our = colours
    all_bars = bars(same)
    longest, height = max(b[2] for b in all_bars), TOP + STEP * len(all_bars) + 16
    out = [
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 860 {height}" width="860" height="{height}" font-family="{FONT}" role="img" aria-label="{title}">',
        f'<text x="0" y="22" font-size="16" font-weight="600" fill="{text}">{title}</text>',
        f'<line x1="{LEFT}" y1="{TOP}" x2="{LEFT}" y2="{height - 8}" stroke="{line}"/>',
    ]
    for i, (name, about, ms, mine) in enumerate(all_bars):
        y, long = TOP + STEP * i + 22, ms / longest * WIDTH
        out += [
            f'<text x="0" y="{y}" font-size="14" fill="{text}">{name}</text><text x="110" y="{y}" font-size="14" fill="{second}">{about}</text>',
            f'<path d="M{LEFT} {y - 14}h{long - 4:.1f}a4 4 0 0 1 4 4v10a4 4 0 0 1 -4 4h-{long - 4:.1f}z" fill="{our if mine else other}"/>',
            f'<text x="{LEFT + long + 8:.1f}" y="{y}" font-size="14" fill="{text}">{ms:.1f}</text>',
        ]
    return '\n'.join(out) + '</svg>\n'


def pictures():
    return {
        f'docs/images/speed-{theme}{language}.svg': picture(*words, colours)
        for theme, colours in COLOURS.items()
        for language, words in WORDS.items()
    }


if __name__ == '__main__':
    for name, drawn in pictures().items():
        (ROOT / name).write_text(drawn, encoding='utf-8', newline='\n')
