"""Paper budget of the kernels on the Adreno 840: one new frame (its encoder) + one output frame.

  python bench/budget.py [--measured NAME.log ...]     (outputs of bench --kernels; adds the measured column)

Per part three quantities: bytes that must come from or go to DRAM once (what a kernel reads again should be in a cache), 64 x 64 x 16 matrix steps, and
fp16 multiply-adds in plain arithmetic. Bound: the largest of the three times, all units perfectly busy. Expected: 80% of the matrix rate, 65% of the
arithmetic rate, plus 8 us per layer to start and drain it. Rates from `probe` at 1200 MHz (docs/vulkan.md)."""

import argparse
import json

READ, WRITE, CHIP_WRITE = 103e9, 69e9, 199e9
STEPS, MADS = 36e6, 3.6e12  # per second
LAYER = 8e-6
SCALES, WIDTHS, MIDS = (32, 16, 8, 4, 1), (192, 128, 96, 64, 24), (96, 64, 48, 32, 12)
# share of a frame that the 2 x 2 taps of a block touch, in rows of 64 bytes
TOUCHED = {32: 0.05, 16: 0.16, 8: 0.55, 4: 1, 1: 1}


def tiles(n, size=64):
    return -(-n // size)


class Plan:
    def __init__(self, h, w):
        self.h, self.w = h, w
        self.H, self.W = tiles(h, 128) * 128, tiles(w, 128) * 128
        self.rows = []

    def add(self, role, read=0, write=0, steps=0, mads=0, layers=1, chip=0):
        busy = steps / STEPS, mads / MADS
        memory = read / READ + write / WRITE + chip / CHIP_WRITE
        expected = max(busy[0] / 0.8, busy[1] / 0.65, memory) + layers * LAYER
        self.rows.append((role, (read + write) / 1e6, steps, mads / 1e6, max(*busy, memory) * 1e6, expected * 1e6))  # fmt: skip

    def encoder(self):
        px, cells = self.H * self.W, self.H * self.W // 4
        self.add(
            'encoder',
            px * 4 + 3 * cells * 32,
            3 * cells * 32 + px * 8,
            0,
            cells * (144 + 2 * 2304 + 1024),
            4,
        )

    def coarse(self, k):
        s, c, mid = SCALES[k], WIDTHS[k], MIDS[k]
        n = self.H * self.W // s**2
        chip = k == 3  # its maps are on chip
        cat = n * (64 if k else 32)
        self.add(
            f'block {k} input',
            2 * TOUCHED[s] * self.H * self.W * 12,
            0 if chip else cat,
            0,
            0,
            1,
            chip * cat,
        )
        steps = tiles(n // 4) * tiles(mid) * 9 * tiles(24 if k else 11, 16) + tiles(n // 16) * tiles(c) * 9 * tiles(
            mid, 16
        )
        self.add(f'block {k} entry', 0, 0, steps, 0, 2)
        self.add(f'block {k} resconv', 0, 0, 8 * tiles(n // 16) * tiles(c) * 9 * tiles(c, 16), 0, 8)
        self.add(f'block {k} last', 0, n * 26, tiles(n // 16) * 16 * tiles(c, 16))

    def full_resolution(self):
        px, cells = self.H * self.W, self.H * self.W // 16
        self.add('block 4 input + entry.0', px * 24, cells * 4 * 32, 0, cells * 4 * 24 * 12 * 9 * 1.14)
        self.add('block 4 entry.1', cells * 4 * 32, cells * 48, 0, cells * 12 * 24 * 9)
        self.add('block 4 resconv', 8 * cells * 48, 8 * cells * 48, 0, 8 * cells * 24 * 24 * 9, 8)
        self.add('block 4 last', cells * 48, 0, 0, cells * 16 * 4 * 24 * 5, 1, px * 10)

    def output(self):
        self.add('output frame', 2 * self.h * self.w * 4, self.h * self.w * 4)


def plan(h, w, last):
    p = Plan(h, w)
    p.encoder()
    for k in range(min(last, 3) + 1):
        p.coarse(k)
    if last == 4:
        p.full_resolution()
    p.output()
    return p.rows


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    ap.add_argument('--measured', nargs='*', default=[], help='JSON lines of bench --kernels')
    ap.add_argument('--parts', action='store_true', help='every part of B4, not only the sums')
    a = ap.parse_args()
    measured, frames = {}, {}
    for path in a.measured:
        with open(path) as f:
            for line in f:
                if not line.startswith('{'):
                    continue
                r = json.loads(line)
                if 'device' in r:
                    height = int(r['frame'].split('x')[1])
                elif 'role' in r:
                    role = r['role'].split(',')[0].replace('entry.1', 'entry').replace('entry.0', 'entry')
                    role = {
                        'block 4 input + entry': 'block 4 input + entry.0',
                        'block 4 entry': 'block 4 entry.1',
                    }.get(role, role)
                    if 'margins' not in role:
                        key = height, r['block'], role
                        measured[key] = measured.get(key, 0) + r['us']
                elif r.get('frame') == 'new frame + output':
                    frames[height, r['block']] = r['gpu_ms']
    for h, w in ((720, 1280), (1080, 1920)):
        for last in (2, 3, 4):
            rows = plan(h, w, last)
            if a.parts and last == 4:
                print(
                    f'\n{h}p B4{"":24s} {"DRAM MB":>8s} {"steps":>8s} {"M mads":>8s} {"bound us":>9s} {"expected":>9s} {"measured":>9s}'
                )
                for role, mb, steps, mads, bound, expected in rows:
                    us = measured.get((h, last, role))
                    print(
                        f'  {role:28s} {mb:8.1f} {steps:8.0f} {mads:8.0f} {bound:9.0f} {expected:9.0f} {"" if us is None else f"{us:.0f}":>9s}'
                    )
            total = lambda i, rows=rows: sum(r[i] for r in rows) / 1e3
            print(
                f'{h}p B{last}: bound {total(4):5.2f} ms, expected {total(5):5.2f} ms, measured {frames.get((h, last), "-")}'
            )


if __name__ == '__main__':
    main()
