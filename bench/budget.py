"""How busy a frame keeps the memory, the cache, the arithmetic units and the sampler, kernel by kernel: what the design has to move and to compute, divided by the
measured time and by what `probe` reached on the same GPU at the same clock.

  python bench/budget.py LOG... --probe PROBE --cache MB     (outputs of bench --kernels and of probe; MB: the last cache before the memory)

Memory: what a kernel reads and writes once, less what is still in a least recently used cache of that size. Cache: what the matrix steps load, 512 bytes of
filter each, and 512 of the map for every group of steps that share it; with conv_shared.slang the window of every group once, and a filter for several rows. Steps are counted in those of 16 x 16 x 16; NVIDIA's kernels use halves of them. Sums: matrix steps, and the plain arithmetic of the encoder and of the input of block 4.
Padding, and borders that are computed twice, count. The limit of a kernel is the longest of its four times on units that are always busy: they can overlap inside
a kernel, but kernels wait for each other, so that of a frame is the sum. Counted for frames of YUV 4:2:0 with 8 bits, the B-spline output and the network of
4.25.lite."""

import argparse
import json
import math
from collections import OrderedDict
from typing import NamedTuple

SCALES, WIDTHS, MIDS = (32, 16, 8, 4, 1), (192, 128, 96, 64, 24), (96, 64, 48, 32, 16)
# share of a picture that the 2 x 2 taps of a block touch, in rows of 64 bytes
TOUCHED = {32: 0.05, 16: 0.16, 8: 0.55, 4: 1}
PIECE = 1 << 14  # bytes, of the cache


class Structure(NamedTuple):
    """What networks of this family differ in (docs/model_file.md); the middle two are those of the full-resolution block"""

    feature_stride: int = 1
    image_stem: bool = False
    output_stride: int = 1
    resconvs: tuple = (8, 8, 8, 8, 8)
    area_inputs: bool = False
    reduction_width: float = 1


def tiles(n, size):
    return -(-n // size)


class Frame:
    """The launches of one new frame and one output frame, in order"""

    def __init__(self, h, w, lines, last, time, step, narrow, structure, plain=False, split_encoder=False):
        self.plain, self.split_encoder = plain, split_encoder
        self.launches, self.structure, self.narrow = [], structure, narrow
        self.H, self.W = (tiles(round(n * lines / min(h, w)), 128) * 128 for n in (h, w))
        px, net, M = h * w, self.H * self.W, step
        self.px, self.net, self.M = px, net, M
        self.features = 8 * net / structure.feature_stride**2  # bytes of a frame's
        grids = (*SCALES[:4], structure.output_stride)  # of what the blocks return
        self.new_frame(max(h / self.H, w / self.W, 1))
        for k in range(min(last, 3) + 1):
            self.coarse(k, k == last)
        if last == 4:
            self.full_resolution()
        run = 0.5 if min(self.H, self.W) <= 512 else time
        corrected = run == 0.5 or net < px
        maps = self.flows(min(last, 3)) | ({'flow4': 8 * net / grids[4] ** 2} if last == 4 else {})
        fine = {'flow4': maps['flow4']} if last == 4 and grids[4] == 1 else {}  # not in the stored sum
        if corrected:
            for level in (2, 1, 0) if h * 5 >= self.H * 9 else (1, 0):
                self.correct(level, maps, fine, level < (2 if h * 5 >= self.H * 9 else 1))
        flow = {'stored flow': 2 * px, 'correction 1/1': px / 4, **fine} if corrected else maps
        looks, fields = 2 if run != time else 1, sum('correction' not in f for f in flow)
        reads, writes = {**flow, f'mask{last}': 2 * net / grids[last] ** 2}, {}
        samples = wide = 0
        for n, c, out in ((px, 'coefficients', px), (px / 4, 'coefficients uv', px / 2)):  # in turns, strip by strip
            reads |= {c + ' 0': 2 * out, c + ' 1': 2 * out}
            writes['output ' + c] = out
            samples += n * (9 + looks * (len(flow) - fields))
            wide += n * looks * fields
        self.add('output frame', reads, writes, samples=samples, wide=wide)

    def add(self, role, reads, writes, steps=0, samples=0, wide=0, mads=0):
        """wide: samples of four fp16 values; mads: multiply-adds without the matrix units"""
        self.launches.append((role, reads, writes, steps, samples, wide, mads))

    def new_frame(self, step):
        px, net = self.px, self.net
        reach = self.structure.reduction_width * step if step > 1 else 1
        self.add('smaller luma', {'y 1': px}, {'luma/2 1': px / 2, 'luma/4 1': px / 8}, samples=px / 4)
        self.add('coefficients', {'y 1': px}, {'coefficients 1': 2 * px}, samples=px * 640 / 1792)
        self.add('coefficients', {'uv 1': px / 2}, {'coefficients uv 1': px}, samples=px / 2 * 640 / 1792)
        self.add('luma picture', {'y 1': px}, {'picture 1': 2 * net}, samples=net * math.ceil(reach) ** 2)
        if self.split_encoder:
            n = net / 4
            for i, (cin, cout) in enumerate(((1, 16), (16, 16), (16, 16), (16, 4))):
                src, dst = ('picture 1', 'encA', 'encB', 'encA', 'features 1')[i : i + 2]
                self.add(
                    ('encoder.0', 'encoder.1+2', 'encoder.1+2', 'encoder.3')[i],
                    {src: 2 * n * cin * (1 if i else 4), f'e{i}': 18 * cin * cout},
                    {dst: 2 * n * cout},
                    mads=n * cin * cout * 9,
                )
        else:
            groups = net / 4 / (12 * 22)  # of encoder.slang
            self.add(
                'encoder',
                {'picture 1': 2 * net},
                {'features 1': self.features},
                groups * 9 * (28 + 23 + 18),
                groups * 18 * 28 * 9,
                mads=groups * 18 * 28 * 144,
            )
        if self.structure.area_inputs:  # for both kinds of maps, and for the older frame, which was new before
            for name, size, channels, places in (
                ('picture', 2 * net, 1, net / 4),
                ('features', self.features, 4, self.features / 32),
            ):
                means = {f'{name} 1 / {s}': 2 * channels * net / s**2 for s in SCALES[:4]}
                self.add('averages', {f'{name} 1': size}, means, **{'wide' if channels == 4 else 'samples': places})

    def layer(self, role, name, reads, writes, pixels, cin, cout, taps=9):
        if self.plain or (self.M == 64 and role.startswith('block 4 ')):
            # Logical operations without matrix tile padding.
            if role == 'block 4 last' and self.structure.output_stride == 4:
                cout = 8
            self.add(role, {**reads, name: 2 * taps * cout * cin}, writes, mads=pixels * cin * cout * taps)
            return
        if self.narrow:  # 16 x 8 x 16, and 16 x 8 x 8 for the last 8 input channels
            steps = tiles(pixels, 16) * tiles(cout, 8) * taps * tiles(cin, 8) / 4
        else:
            steps = tiles(pixels, self.M) * tiles(cout, self.M) * taps * tiles(cin, 16)
            steps *= (self.M / 16) ** 2  # equivalent 16 x 16 x 16 steps
        self.add(role, {**reads, name: 2 * taps * cout * cin}, writes, steps)

    def coarse(self, k, last):
        s, c, mid, n = SCALES[k], WIDTHS[k], MIDS[k], self.net // SCALES[k] ** 2
        cin, at, area = 24 if k else 16, f'block {k} ', self.structure.area_inputs
        near = TOUCHED[
            max(s // self.structure.feature_stride, 4)
        ]  # the same places are closer to each other in smaller maps
        reads = {f'picture {i} for {k}': TOUCHED[s] * 2 * self.net for i in (0, 1)}
        reads |= {f'features {i} for {k}': near * self.features for i in (0, 1)}
        if area:
            reads = {f'picture {i} / {s}': 2 * n for i in (0, 1)} | {f'features {i} / {s}': 8 * n for i in (0, 1)}
        reads |= self.flows(k - 1)
        if k:
            reads |= {
                f'mask{k - 1}': 2 * self.net / SCALES[k - 1] ** 2,
                f'g{k - 1}': 16 * self.net / SCALES[k - 1] ** 2,
            }
        self.add(
            at + 'input',
            reads,
            {at + 'cat': 2 * cin * n} | ({f'before{k}': 8 * n} if area and k else {}),
            samples=n * (2 if area else 8) + n * (k > 0),
            wide=n * ((2 if area else 8) + (1 if area else 4) * len(self.flows(k - 1)) + 2 * (k > 0)),
        )
        self.layer(at + 'entry.0', at + 'f0', {at + 'cat': 2 * cin * n}, {at + 'mid': n / 2 * mid}, n // 4, cin, mid)
        self.layer(at + 'entry.1', at + 'f1', {at + 'mid': n / 2 * mid}, {at + 'x0': n / 8 * c}, n // 16, mid, c)
        self.res(k, n // 16, c)
        out = {f'flow{k}': 8 * n, f'mask{k}': 2 * n} | ({} if last else {f'g{k}': 16 * n})
        self.layer(at + 'last', at + 'f', {at + 'x0': n / 8 * c}, out, n // 16, c, 128 if last else 256, 4)

    def flows(self, k):
        """The maps whose sum is the flow behind block k above full resolution"""
        size = lambda j: 8 * self.net / SCALES[j] ** 2
        if self.structure.area_inputs and k > 0:
            return {f'before{k}': size(k), f'flow{k}': size(k)}
        return {f'flow{j}': size(j) for j in range(k + 1)}

    def res(self, k, pixels, c):
        at = f'block {k} '
        for j in range(self.structure.resconvs[k]):
            self.layer(
                at + 'resconv',
                f'{at}res{j}',
                {f'{at}x{j & 1}': 2 * c * pixels},
                {f'{at}x{~j & 1}': 2 * c * pixels},
                pixels,
                c,
                c,
            )

    def full_resolution(self):
        net = self.net
        stem, cells = self.structure.image_stem, self.structure.output_stride == 4
        reads = {f'{x} {i}': n for i in (0, 1) for x, n in (('picture', 2 * net), ('features', self.features))}
        reads |= self.flows(3) | {'mask3': net / 8, 'g3': net}
        head = net / 4 * 256 / 225
        self.add(
            'block 4 input + entry.0',
            reads,
            {'block 4 mid': 8 * net},
            samples=head * (9 if stem else 12),
            wide=head * (4 * len(self.flows(3)) + (4 if stem else 16)),
            mads=net / 4 * (9 * 2 + 24) * 12 if stem else head * 9 * 24 * 12,
        )
        self.layer(
            'block 4 entry.1', 'block 4 f1', {'block 4 mid': 8 * net}, {'block 4 x0': 3 * net}, net // 16, 16, 24
        )
        self.res(4, net // 16, 24)
        self.layer(
            'block 4 last',
            'block 4 f',
            {'block 4 x0': 3 * net},
            {'flow4': 8 * net / (16 if cells else 1), 'mask4': 2 * net / (16 if cells else 1)},
            net // 16,
            24,
            16 if cells else 128,
            9 if cells else 4,
        )

    def correct(self, level, maps, fine, corrected):
        n = self.px / 4**level
        luma = 'y' if level == 0 else f'luma/{1 << level}'
        reads = {f'{luma} {i}': n * (1 if level == 0 else 2) for i in (0, 1)}
        if level:
            reads |= maps
            flow = len(maps)
        else:
            reads |= {'stored flow': 2 * self.px, **fine}
            flow = (len(reads) - 2) / 4
        if corrected:
            reads[f'correction 1/{2 << level}'] = n / 16
        writes = {f'correction 1/{1 << level}': n / 4} | ({'stored flow': 2 * self.px} if level == 1 else {})
        around = 66 * 34 / (60 * 28)
        self.add(
            f'correction 1/{1 << level}',
            reads,
            writes,
            samples=n * around * (2 + corrected / (1 if level else 4)),
            wide=n * around * flow,
        )


def traffic(launches, cache):
    """Bytes from and to the memory per launch, once the frames before have filled the cache"""
    held, room, moved = OrderedDict(), int(cache * 1e6 / PIECE), []

    def touch(piece, write, count):
        dirty = held.pop(piece, None)
        if dirty is None and not write:
            count[0] += PIECE
        held[piece] = write or bool(dirty)
        if len(held) > room and held.popitem(last=False)[1]:
            count[1] += PIECE

    for _ in range(2):
        moved = []
        for _, reads, writes, *_ in launches:
            count = [0, 0]
            maps = [
                (name, size, write) for part, write in ((reads, False), (writes, True)) for name, size in part.items()
            ]
            most = max(math.ceil(size / PIECE) for _, size, _ in maps)
            for i in range(most):  # all maps from their beginning to their end at the same time
                for name, size, write in maps:
                    pieces = math.ceil(size / PIECE)
                    for p in range(
                        i * pieces // most, max((i + 1) * pieces // most, i * pieces // most + (i * pieces % most == 0))
                    ):
                        touch((name, p), write, count)
            moved.append(count)
    return moved


def rates(path, mhz):
    """Per second, what `probe` reached: bytes read from and written to the memory, bytes read from the cache, matrix steps,
    multiply-adds without them, samples, samples of four fp16 values; all but the memory at a clock of `mhz`, where both are known"""
    r = {}
    with open(path) as f:
        for line in f:
            d = json.loads(line) if line.startswith('{"probe"') else {}
            clock = mhz / d['mhz'] if mhz and d.get('mhz') else 1
            if d.get('probe') == 'buffer' and d['kb'] == 65536:
                r['read'], r['write'] = d['read_gb_s'] * 1e9, d['write_gb_s'] * 1e9
            elif d.get('probe') == 'buffer' and d['kb'] == 1024:
                r['cache'] = d['read_gb_s'] * 1e9 * clock
            elif d.get('probe') == 'multiply-add':
                r['fp16'] = d['fp16_tflops'] * 1e12 / 2 * clock
                r['mads'] = d['fp32_tflops'] * 1e12 / 2 * clock
                r['steps'] = (
                    (d['fp16_tflops'] or d['fp32_tflops']) * 1e12 / 2 / 4096 * clock
                )  # without matrix units; with them their own rate follows
            elif 'matrix steps' in d.get('probe', ''):
                r['steps'] = d['on_registers_tflops'] * 1e12 / 2 / 4096 * clock
            elif d.get('format') == 'rgba16f' and 'bilinear' in d:
                r['wide'] = d['bilinear'] * 1e9 * clock
            elif d.get('format') == 'rgba8' and 'bilinear' in d:
                r['samples'] = d['bilinear'] * 1e9 * clock
    return r


def measured(path):
    """(head of the log, {block: {role: line}}, {block: (ms of a frame, MHz)})"""
    head, roles, ms = None, {}, {}
    with open(path) as f:
        for line in f:
            d = json.loads(line) if line.startswith('{') else {}
            if 'device' in d:
                head = d
            elif 'role' in d:
                role, of_block = d['role'].split(',')[0], roles.setdefault(d['blocks'] - 1, {})
                if role in of_block:  # another kernel of it
                    d['us'] += of_block[role]['us']
                of_block[role] = d
            elif d.get('frame') == 'new frame + output':
                ms[d['blocks'] - 1] = d['gpu_ms'], d['mhz']
    return head, roles, ms


def layer_cut(role):
    """[lanes of a group, tiles of output channels per wave, ...] of a kernel with matrix steps (Network::conv)"""
    return role.get('constants') if ', conv_' in role['role'] else None


SHARES = ('memory', 'cache', 'sums', 'sampler')


def costs(frame, roles, rate, cache):
    """Per launch: role, read/write bytes, cache loads, MACs, samples and seconds by resource."""

    def seconds(amount, unit):
        if not amount:
            return 0
        return amount / rate[unit] if rate.get(unit) else math.nan

    narrow = frame.narrow
    for (role, _, _, steps, samples, wide, mads), (read, write) in zip(
        frame.launches, traffic(frame.launches, cache), strict=True
    ):
        cut = layer_cut(roles[role]) if role in roles else None
        if cut and len(cut) < 2:
            cut = None
        if (
            cut and 'conv_shared' in roles[role]['role']
        ):  # [lanes, tiles of outputs per wave, rows per wave, rows per group, 8 input channels]
            _, _, rows_of_wave, high, eights = cut[:5]
            if 'shared_flow' in roles[role]['role']:
                steps *= 96 / 128  # without unused outputs
            loads = 512 * steps / rows_of_wave + roles[role]['groups'] * (high + 2) * 18 * eights * 16
        else:  # a wave reads its pixels once for its tiles of output channels
            # A 64 x 64 step has four times the input bytes for sixteen times the MACs.
            loads = 512 * steps * 16 / frame.M * (1 + (2 if narrow else 1) / cut[1]) if cut else 0
        busy = (
            seconds(read, 'read') + seconds(write, 'write'),
            seconds(loads, 'cache'),
            seconds(steps, 'steps') + seconds(mads, 'mads'),
            seconds(samples, 'samples') + seconds(wide, 'wide'),
        )
        yield role, read, write, loads, steps * 4096 + mads, samples + wide, busy


def report(head, block, roles, ms, rate, cache, time):
    w, h = map(int, head['frame'].split('x'))
    lines = next(n for n in (360, 480, 540, 720, 864, 1080, min(h, w)) if tiles(n, 128) * 128 >= head['network_lines'])
    s = head['structure']
    structure = Structure(
        s['feature_stride'],
        s['image_stem'][-1],
        s['output_stride'][-1],
        s['resconvs'],
        s.get('area_inputs', False),
        s.get('reduction_width', 1),
    )
    narrow = 'CUDA' in head['driver'] or head['matrix_step'].startswith('16 x 8')
    frame = Frame(h, w, lines, block, time, int(head['matrix_step'].split()[0]), narrow, structure)
    print(
        f'\n{head["device"]}, {head["frame"]}, network {frame.H} x {frame.W}, {block + 1} blocks: {ms:.3f} ms per frame'
    )
    print(
        f'{"":24s} launches  waves      us      MB    GMAC  Msamples'
        + ''.join(f'{s:>8s}' for s in SHARES)
        + '  limit us'
    )
    rows = OrderedDict()
    for role, read, write, _, macs, count, busy in costs(frame, roles, rate, cache):
        r = rows.setdefault(role, [0] * 8)
        for i, v in enumerate((1, read + write, macs, count, *busy)):
            r[i] += v
    total, limit = [0] * 8, 0
    before = [0] * 8
    for role, r in rows.items():
        r = [x + y for x, y in zip(before, r, strict=True)]
        us, cut = roles[role]['us'], layer_cut(roles[role])
        before = [0] * 8 if us else r  # a launch that the next one does not wait for has no time of its own
        if not us:
            continue
        waves = roles[role]['groups'] * cut[0] // head['lanes'] if cut else ''
        line(role, r, waves, us, max(r[4:]))
        total, limit = [x + y for x, y in zip(total, r, strict=True)], limit + max(r[4:])
    line('frame', total, '', ms * 1e3, limit)
    whole, apart = max(total[4:]) * 1e3, sum(total[4:]) * 1e3
    print(f'if whole kernels could overlap {whole:.3f} ms, if nothing did {apart:.3f} ms')


def line(role, r, waves, us, limit):
    n, moved, macs, samples, *busy = r
    share = ''.join(f'{b * 1e8 / us:7.0f}%' for b in busy)
    print(
        f'{role:24s} {n:8d} {waves:>6} {us:7.1f} {moved / 1e6:7.1f} {macs / 1e9:7.2f} {samples / 1e6:9.1f}{share} {limit * 1e6:9.1f}'
    )


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    ap.add_argument('logs', nargs='+')
    ap.add_argument('--probe', required=True)
    ap.add_argument('--cache', type=float, required=True, help='MB')
    ap.add_argument('--time', type=float, default=0.5, help='of the output frame in the clip')
    a = ap.parse_args()
    for path in a.logs:
        head, roles, ms = measured(path)
        for block in sorted(roles):
            if block >= 3:
                report(head, block, roles[block], ms[block][0], rates(a.probe, ms[block][1]), a.cache, a.time)


if __name__ == '__main__':
    main()
