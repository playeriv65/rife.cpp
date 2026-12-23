"""Reads the output of energy.sh: power of every case above the black screen, from battery current and voltage.

  python bench/energy.py LOG [--skip 8]

The current is the fuel gauge's, a new value every 5 s on the OnePlus 15, and there it is that of one half of the battery: all
currents are scaled so that their sum is what the charge counter lost, which moves in steps of 2 mAh. Power above idle is also the energy per
second of playback in joules. The two passes run in opposite order, so their difference shows the drift."""

import argparse
import json
import re
from collections import defaultdict
from pathlib import Path

import numpy as np


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    ap.add_argument('log')
    ap.add_argument('--skip', type=float, default=8, help='seconds after the start of playback, for the gauge')
    ap.add_argument('--scale', type=float, help='of the current; default: from the charge counter')
    a = ap.parse_args()
    samples, spans, plays, name, start = [], [], [], None, None
    for line in Path(a.log).read_text().splitlines():
        if m := re.match(r'b ([\d.]+) (-?\d+) (\d+) (\d+) (\d+) (\d+)', line):
            samples.append([float(x) for x in m.groups()])
        elif line.startswith('case '):
            _, name, start = line.split()
            plays = []
        elif line.startswith('{"play"'):
            plays.append(json.loads(line))
        elif line.startswith('end '):
            end = float(line.split()[-1])
            if plays:
                start, end = plays[0]['uptime'][0], plays[-1]['uptime'][1]
            spans.append((name, float(start), end, plays))
        elif line.startswith(('error', 'start', 'done', 'unplugged')):
            print(line.strip())
    t, ma, counter, mv, _, level = np.array(samples).T
    hours = np.diff(t, append=t[-1]) / 3600
    lost, summed = (counter[0] - counter[-1]) / 1000, (ma * hours).sum()
    scale = a.scale or lost / summed
    print(
        f'{len(t)} samples in {t[-1] - t[0]:.0f} s; the current sums up to {summed:.1f} mAh, the counter lost {lost:.0f} mAh '
        f'(+- 2): currents x {scale:.2f}'
    )

    def watts(start, end):
        use = (t >= start + a.skip) & (t <= end)
        w = scale * ma[use] * mv[use] / 1e6
        return w.mean() if len(w) else float('nan'), len(np.unique(ma[use]))

    idles = [((s + e) / 2, watts(s, e)[0]) for n, s, e, _ in spans if n == 'idle']
    print('black screen alone:', '  '.join(f'{w:.2f} W' for _, w in idles))
    rows = defaultdict(list)
    for n, s, e, plays in spans:
        if n != 'idle':
            w, distinct = watts(s, e)
            rest = np.interp((s + e) / 2, *zip(*idles, strict=True))
            rows[n].append((w - rest, distinct, plays, level[t <= e][-1]))
    print(
        f'{"case":28s} W above idle, both passes | mean | ms per source frame: mean, P99; late frames | shell C at the end | battery %'
    )
    for n, passes in rows.items():
        last = [p[2][-1] for p in passes if p[2]]
        each = '  '.join(f'{p[0]:5.2f}' for p in passes)
        late = sum(q['late'] for p in passes for q in p[2])
        work = np.mean([q['mean_ms'] for p in passes for q in p[2]])
        tail = max((q['p99_ms'] for p in passes for q in p[2]), default=float('nan'))
        shell = '  '.join(f'{x["shell_front_c"]:.1f}' for x in last)
        print(
            f'{n:28s} {each} | {np.mean([p[0] for p in passes]):5.2f} | {work:5.1f}, {tail:5.1f}; {late} | {shell} | {" ".join(f"{p[3]:.0f}" for p in passes)}'
        )


if __name__ == '__main__':
    main()
