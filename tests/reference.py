"""The network in plain PyTorch, fp32, from a model file: what every kernel is checked against.

Graph and warping follow Practical-RIFE 4.25 (https://github.com/hzwer/Practical-RIFE, MIT License, Copyright (c) 2021 hzwer; see NOTICE)."""

import math

import gguf
import numpy as np
import torch
import torch.nn.functional as F

LUMA = (0.2126, 0.7152, 0.0722)
SHARED_RUN, LOCAL_CORRECTION, CORRECTION, SPARSE_MOTION, ALL_PARTS = 1, 2, 4, 8, 15  # rife_part


def warp(x, flow, kernel=None):
    """Samples x at every pixel's position + flow, border clamped: bilinearly or with a kernel of four taps per axis, which clamps the position first, then the
    taps, and the result to 0 to 1."""
    h, w = x.shape[2:]
    u = torch.arange(w, device=x.device).view(1, 1, -1) + flow[:, 0].double()
    v = torch.arange(h, device=x.device).view(1, -1, 1) + flow[:, 1].double()
    if kernel is None:
        grid = torch.stack((u * 2 / (w - 1) - 1, v * 2 / (h - 1) - 1), -1).to(x.dtype)
        return F.grid_sample(x, grid, 'bilinear', 'border', align_corners=True)
    u, v = u.clamp(0, w - 1), v.clamp(0, h - 1)
    i, j = u.floor(), v.floor()
    out = 0
    for y, wy in enumerate(kernel(v - j), -1):
        for k, wx in enumerate(kernel(u - i), -1):
            index = ((j.long() + y).clamp(0, h - 1) * w + (i.long() + k).clamp(0, w - 1)).flatten(1)[:, None]
            taps = x.flatten(2).gather(2, index.expand(-1, x.shape[1], -1)).view_as(x)
            out = out + taps * (wy * wx)[:, None].to(x.dtype)
    return out.clamp(0, 1)


def catmull_rom(f):
    return (
        ((-0.5 * f + 1) * f - 0.5) * f,
        (1.5 * f - 2.5) * f * f + 1,
        ((-1.5 * f + 2) * f + 0.5) * f,
        (0.5 * f - 0.5) * f * f,
    )


def bspline(f):
    g = 1 - f
    return g**3 / 6, 2 / 3 - f * f + f**3 / 2, 2 / 3 - g * g + g**3 / 2, f**3 / 6


def bspline_coefficients(x):
    """What the cubic B-spline has to be put on to pass through the pixels of x: their filter with the inverse of [1, 4, 1] / 6, cut to 9 taps, along both axes"""
    taps = torch.tensor([(3**0.5 - 2) ** abs(k) for k in range(-4, 5)], dtype=x.dtype, device=x.device)
    taps = (taps / taps.sum()).view(1, 1, 1, 9)
    x = F.conv2d(F.pad(x, (4, 4, 4, 4), mode='replicate'), taps)
    return F.conv2d(x, taps.transpose(2, 3))


class Reference:
    FAST = 64  # from this motion on the network runs for every time (Flow.motion)

    def __init__(self, path, device='cpu'):
        f = gguf.GGUFReader(path)
        self.rgb = 'rife.input' in f.fields and f.fields['rife.input'].contents() == 'rgb'
        self.w = {
            t.name: torch.from_numpy(t.data.astype(np.float32)).view(*t.shape.tolist()[::-1]).to(device)
            for t in f.tensors
        }
        value = lambda key: f.fields[key].contents()
        self.filter = value('rife.output_filter')
        self.scales = value('rife.block.scale')
        blocks = [1] * len(self.scales)
        self.feature_stride = value('rife.feature_stride') if 'rife.feature_stride' in f.fields else 1
        self.area_inputs = 'rife.area_inputs' in f.fields and value('rife.area_inputs') == 1
        self.reduction_width = value('rife.reduction_width') if 'rife.reduction_width' in f.fields else 1
        strides = value('rife.block.output_stride') if 'rife.block.output_stride' in f.fields else blocks
        self.grids = [s * o for s, o in zip(self.scales, strides, strict=True)]  # of what the blocks return
        self.levels = list(zip(value('rife.level.lines'), value('rife.level.block'), strict=True))
        self.frames = value('rife.level.frame')  # sizes that they are for
        dilations = iter(value('rife.dilation'))
        self.dilations = [[next(dilations) for _ in range(n)] for n in value('rife.block.resconvs')]
        self.padding = 4 * max(self.scales)

    def conv(self, name, x, **options):
        return F.conv2d(x, self.w[name + '.weight'], self.w[name + '.bias'], **options)

    def transposed(self, name, x):
        return F.conv_transpose2d(x, self.w[name + '.weight'], self.w[name + '.bias'], stride=2, padding=1)

    def encode(self, x):
        for i in range(3):
            x = F.leaky_relu(self.conv(f'encoder.{i}', x, stride=1 if i else 2, padding=1), 0.2)
        return self.transposed('encoder.3', x) if self.feature_stride == 1 else self.conv('encoder.3', x, padding=1)

    def block(self, k, x, flow):
        """Its step of the flow (in pixels of the block), mask and features, on the block's own grid"""
        s = self.scales[k]
        x = resize(x, 1 / s)
        if flow is not None:
            x = torch.cat((x, resize(flow, 1 / s) / s), 1)
        return self.layers(k, x)

    def layers(self, k, x):
        maps = 0
        if (w := self.w.get(f'block.{k}.maps.weight')) is not None:  # only the pictures at full resolution
            x, maps = x[:, :2], F.conv2d(x[:, 2:, ::2, ::2], w)
        x = F.leaky_relu(self.conv(f'block.{k}.entry.0', x, stride=2, padding=1) + maps, 0.2)
        x = F.leaky_relu(self.conv(f'block.{k}.entry.1', x, stride=2, padding=1), 0.2)
        for j, d in enumerate(self.dilations[k]):
            x = F.leaky_relu(self.conv(f'block.{k}.res.{j}', x, padding=d, dilation=d) + x, 0.2)
        if self.grids[k] == 4 * self.scales[k]:
            return self.conv(f'block.{k}.last', x, padding=1)
        return F.pixel_shuffle(self.transposed(f'block.{k}.last', x), 2)

    def maps(self, x, y, t, last):
        """x, y: the network's pictures [1, 1, H, W], or with 3 channels for `rife.input` rgb. What the blocks 0 to `last` return"""
        fx, fy = self.encode(x), self.encode(y)
        if self.area_inputs:
            return self.maps_from_averages((x, y), (fx, fy), t, last)
        time = torch.full_like(x[:, :1], t)
        n = self.feature_stride
        rows, columns = (torch.arange(size, device=x.device) + 0.5 for size in x.shape[2:])
        # features at the places of the full picture, moved by a flow
        moved = lambda p, d: warp(p, d) if n == 1 else sample(p, (rows[:, None] + d[0, 1]) / n, (columns + d[0, 0]) / n)
        out = [self.block(0, torch.cat((x, y, *(p if n == 1 else resize(p, n) for p in (fx, fy)), time), 1), None)]
        flow = 0
        for k in range(1, last + 1):
            s = self.scales[k - 1]
            large = resize(out[-1], self.grids[k - 1])
            flow, mask, carried = flow + large[:, :4] * s, large[:, 4:5], large[:, 5:]
            f, g = flow[:, :2], flow[:, 2:]
            warped = [warp(x, f), warp(y, g), moved(fx, f), moved(fy, g)]
            out.append(self.block(k, torch.cat((*warped, time, mask, carried), 1), flow))
        return out

    def maps_from_averages(self, pictures, features, t, last):
        """With `rife.area_inputs`: a block reads means of pictures and features over the pixels of its own grid, warped there. What it returns includes the flow that it
        has read, which so is enlarged from grid to grid; not that of a block at full resolution"""
        out = []
        for k in range(last + 1):
            s = self.scales[k]
            size = [n // s for n in pictures[0].shape[2:]]
            time = torch.full((1, 1, *size), t).to(pictures[0])
            if not k:
                read = [F.avg_pool2d(p, s) for p in pictures] + [
                    F.avg_pool2d(p, s // self.feature_stride) for p in features
                ]
                out.append(self.layers(k, torch.cat((*read, time), 1)))
                continue
            state = resize(out[-1], self.scales[k - 1] / s)
            flow, others = state[:, :4] * self.scales[k - 1] / s, state[:, 4:]
            ways = flow[:, :2], flow[:, 2:]
            read = [warp(F.avg_pool2d(p, s), d) for p, d in zip(pictures, ways, strict=True)]
            if s < self.feature_stride:  # the grid is finer than the features
                rows, columns = (torch.arange(n, device=time.device) + 0.5 for n in size)
                at = [((rows[:, None] + d[0, 1]) / 2, (columns + d[0, 0]) / 2) for d in ways]
                read += [sample(p, y, x) for p, (y, x) in zip(features, at, strict=True)]
            else:
                read += [
                    warp(F.avg_pool2d(p, s // self.feature_stride), d) for p, d in zip(features, ways, strict=True)
                ]
            made = self.layers(k, torch.cat((*read, time, others, flow), 1))
            if s > 1:
                made = torch.cat((made[:, :4] + flow, made[:, 4:]), 1)
            out.append(made)
        return out

    @torch.inference_mode()
    def planes(
        self,
        a,
        b,
        t=0.5,
        level=-1,
        lines=0,
        rgb=False,
        full_range=False,
        bits=8,
        chroma_location=0,
        off=0,
        output_filter=None,
        shared=None,
    ):
        """a, b: the planes [H, W] of two frames, 0 to 1 for the smallest and largest code. Returns the planes between them. `lines`: as network_height.
        `off`, `output_filter`: as in rife_options; with ALL_PARTS off this is what the training network computes. `shared`: whether flow and mask are those of
        the middle, moved to t; default: as the engine decides for a file, by the motion."""
        h, w = a[0].shape
        most, last = self.levels[level]
        most = min(n for n in (most, lines, h, w) if n)  # of the shorter side
        nh, nw = (-(-int(n * most / min(h, w) + 0.5) // self.padding) * self.padding for n in (h, w))
        luma = [sum(c * f for c, f in zip(p, LUMA, strict=True)) if rgb else p[0] for p in (a, b)]

        def picture(x):
            if not (rgb or full_range):  # black is 16 and white 235 of 255
                x = (x * (2**bits - 1) / 2 ** (bits - 8) - 16) / 219
            rows, columns = (triangle(n, m, self.reduction_width).to(x) for n, m in ((h, nh), (w, nw)))
            return (rows @ x @ columns.T).clamp(0, 1)[None, None]

        fit = nh, nw  # what the frame covers of the network's picture
        if self.rgb:
            part = min(1, nh / h, nw / w)
            fit = h * part, w * part
            rows, columns = (triangle(n, m, self.reduction_width, 1 / part).to(a[0]) for n, m in ((h, nh), (w, nw)))

        def colours(planes):
            x = torch.stack(tuple(planes)) if rgb else self.colours(planes, full_range, bits, chroma_location)
            return (rows @ x @ columns.T).clamp(0, 1)[None]

        def network(run):
            seen = (colours(a), colours(b)) if self.rgb else (picture(luma[0]), picture(luma[1]))
            maps = self.maps(*seen, run, last)
            enough = -1 if off & LOCAL_CORRECTION else Flow.ENOUGH * (1 if rgb else 219 / 255)
            blocks = range(last + 1)
            if self.area_inputs:  # the last one above full resolution has the sum of those before it
                blocks = [k for k in blocks if k == last or self.scales[k + 1] == 1]
            return maps, Flow(maps, blocks, self.scales, self.grids, fit, (h, w), run, enough)

        if off & SHARED_RUN:
            shared = False

        run = t if shared is False else 0.5
        maps, flow = network(run)
        if shared is None and run != t and flow.motion() > self.FAST:
            run = t
            maps, flow = network(run)
        coarse = 5 * h >= 9 * nh
        if not off & CORRECTION and (run == 0.5 or coarse):
            flow.correct(*luma, quarter=coarse)
        self.run = maps, flow  # for tools/check.py
        out = []
        for p, q in zip(a, b, strict=True):
            ph, pw = p.shape
            sy, sx = 2 if ph < h else 1, 2 if pw < w else 1
            left, up = sx > 1 and chroma_location in (0, 2, 4), sy > 1 and chroma_location in (2, 3)
            down = sy > 1 and chroma_location in (4, 5)
            # where the plane's samples sit in the frame
            x = ((torch.arange(pw).to(p) + 0.5) * sx - 0.5 * left)[None]
            y = ((torch.arange(ph).to(p) + 0.5) * sy + 0.5 * (down - up))[:, None]
            f = flow(y, x)
            odds = 0
            if run != t:
                # Along a straight motion the point seen at (y, x) in the middle is at (y, x) + (1 - t) f0 + t f1 at t: one step to find it for a pixel
                x = (x - (1 - t) * f[0, 0] - t * f[0, 2]).clamp(0.5, w - 0.5)
                y = (y - (1 - t) * f[0, 1] - t * f[0, 3]).clamp(0.5, h - 0.5)
                f = flow(y, x)
                motion = f[:, 2:] - f[:, :2]
                f = torch.cat((-t * motion, (1 - t) * motion), 1)
                odds = 3 * math.log((1 - t) / t)
            f = f / p.new_tensor([sx, sy] * 2).view(1, 4, 1, 1)
            s = self.grids[last]
            mask = (sample(maps[-1][:, 4:5], y * fit[0] / h / s, x * fit[1] / w / s) + odds).sigmoid()
            p, q = p[None, None], q[None, None]
            kernel = {'bilinear': None, 'catmull_rom': catmull_rom, 'bspline9': bspline}[output_filter or self.filter]
            if kernel is bspline:
                p, q = bspline_coefficients(p), bspline_coefficients(q)
            p, q = warp(p, f[:, :2], kernel), warp(q, f[:, 2:], kernel)
            out.append((p * mask + q * (1 - mask))[0, 0])
        return out

    @staticmethod
    def colours(planes, full_range, bits, chroma_location):
        """Y, U and V as R, G and B [3, H, W]: BT.709, the smaller planes enlarged bilinearly"""
        h, w = planes[0].shape
        top, unit = 2**bits - 1, 2 ** (bits - 8)
        y, u, v = planes[0], *(p - 128 * unit / top for p in planes[1:])
        if not full_range:
            y, u, v = (y * top / unit - 16) / 219, u * top / unit / 224, v * top / unit / 224
        sy, sx = 2 if u.shape[0] < h else 1, 2 if u.shape[1] < w else 1
        left, up = sx > 1 and chroma_location in (0, 2, 4), sy > 1 and chroma_location in (2, 3)
        down = sy > 1 and chroma_location in (4, 5)
        rows = ((torch.arange(h).to(y) + 0.5) - 0.5 * (down - up)) / sy
        columns = ((torch.arange(w).to(y) + 0.5) + 0.5 * left) / sx
        u, v = (sample(p[None, None], rows[:, None], columns[None])[0, 0] for p in (u, v))
        red, blue = y + 1.5748 * v, y + 1.8556 * u
        return torch.stack((red, (y - 0.2126 * red - 0.0722 * blue) / 0.7152, blue))

    def __call__(self, a, b, t=0.5, level=-1, lines=0, **options):
        """The same for pictures [1, 3, H, W], RGB"""
        return torch.stack(self.planes(a[0], b[0], t, level, lines, rgb=True, **options))[None]


class Integers(Reference):
    """The arithmetic int8 (docs/model_file.md), exact: layers in whole numbers, carried in fp64. Only what a block reads is sampled in floating point and then
    rounded to codes."""

    LUMA, TIME = 255, 120  # largest codes
    WIDE = 32767

    def __init__(self, path, device='cpu'):
        super().__init__(path, device)
        types = {
            t.name.removeprefix('int8.'): t.data for t in gguf.GGUFReader(path).tensors if t.name.startswith('int8.')
        }
        self.i = {n: self.w[f'int8.{n}'].double() for n in types}
        self.fine = {n for n, v in types.items() if v.dtype == np.int16 and n.endswith('weight')}
        self.wide = self.wide_maps([len(d) for d in self.dilations])

    @staticmethod
    def wide_maps(resconvs):
        """Maps with 16 bits, for blocks with so many ResConvs"""
        maps = {f'block.{k}.res.{n - 1}' for k, n in enumerate(resconvs)} | {'block.2.entry.0', 'block.3.entry.0'}
        return maps | {
            f'block.{k}.{x}'
            for k, n in enumerate(resconvs[:2])
            for x in ('entry.0', 'entry.1', *(f'res.{j}' for j in range(n)))
        }

    def layer(self, name, x, source, top, leaky=True, **options):
        """Codes of the map `source` -> codes of the next one, whose largest are `top`"""
        column = lambda v: v.view(1, -1, 1, 1)
        w = lambda kind: self.i[f'{name}.{kind}']
        if options.pop('transposed', False):
            total = F.conv_transpose2d(x, w('weight'), w('bias'), stride=2, padding=1)
        else:
            total = F.conv2d(x, w('weight'), w('bias'), **options)
        if name + '.residual' in self.i:
            total = total + x * column(w('residual'))
        if name + '.weight' in self.fine or source in self.wide:
            total = ((total + 128) / 256).floor()
        factor = column(w('factor'))
        if leaky:
            factor = torch.where(total < 0, factor / 5, factor)
        code = (total * factor * 2.0 ** -column(w('shift')) + 0.5).floor()
        return torch.maximum(torch.minimum(code, top), -top)

    def top(self, name):
        return torch.tensor(
            float(self.WIDE if name in self.wide else 127), dtype=torch.float64, device=self.i['picture.step'].device
        )

    def encode(self, x):
        source = 'picture'
        for i in range(3):
            x = self.layer(f'encoder.{i}', x, source, self.top(''), stride=1 if i else 2, padding=1)
            source = f'encoder.{i}'
        return self.layer('encoder.3', x, source, self.top(''), leaky=False, transposed=True)

    def block(self, k, x):
        """Codes of what it reads -> codes of the level"""
        at, source = f'block.{k}.', ''
        for i in range(2):
            x = self.layer(at + f'entry.{i}', x, source, self.top(at + f'entry.{i}'), stride=2, padding=1)
            source = at + f'entry.{i}'
        for j, d in enumerate(self.dilations[k]):
            x = self.layer(at + f'res.{j}', x, source, self.top(at + f'res.{j}'), padding=d, dilation=d)
            source = at + f'res.{j}'
        top = torch.tensor([float(self.WIDE)] * 20 + [127.0] * 32, dtype=torch.float64, device=x.device).view(
            1, -1, 1, 1
        )
        return F.pixel_shuffle(self.layer(at + 'last', x, source, top, leaky=False, transposed=True), 2)

    def maps(self, x, y, t, last):
        """Codes are sampled, and rounded once before a block reads them; what the blocks return is in values, as in the other class"""
        x, y = ((v.double() * self.LUMA + 0.5).floor() for v in (x, y))
        read = [v.float() for v in (x, y, self.encode(x), self.encode(y))]
        time = torch.full_like(read[0], t)
        top = [self.LUMA] * 2 + [127] * 8 + [self.TIME] + [127] * 9 + [self.WIDE] * 4
        out, flow, codes = [], None, None
        for k in range(last + 1):
            s, step = self.scales[k], self.i[f'block.{k}.input.step'].float().view(1, -1, 1, 1)
            z = [*read, time * self.TIME]
            if k:
                large = resize(codes, self.scales[k - 1])
                unit = self.i[f'block.{k - 1}.level.step'].float().view(1, -1, 1, 1)
                move = large[:, :4] * unit[:, :4] * self.scales[k - 1]
                flow = move if flow is None else flow + move
                f, g = flow[:, :2], flow[:, 2:]
                warped = [warp(p, d) for p, d in zip(read, (f, g, f, g), strict=True)]
                z = [*warped, z[-1], large[:, 4:5] * (unit[:, 4:5] / step[:, 11:12]), large[:, 5:]]
            z = torch.cat(z, 1)
            z = resize(z, 1 / s)
            if k:
                z = torch.cat((z, resize(flow, 1 / s) / (step[:, 20:] * s)), 1)
            most = torch.tensor(top[: z.shape[1]], dtype=torch.float64, device=z.device).view(1, -1, 1, 1)
            z = (z.double() + 0.5).floor()
            codes = self.block(k, torch.maximum(torch.minimum(z, most), -most)).float()
            out.append(codes * self.i[f'block.{k}.level.step'].float().view(1, -1, 1, 1))
        return out


class Flow:
    """The flow of the output at any place of the frame, in its pixels: the sum of what the blocks return. `correct` adds what makes the two frames fit
    each other better: one step of least squares (Lucas and Kanade) per level of resolution. A step looks for one u per 4 x 4 pixels, in windows of 8 x 8, that
    makes frame a at + 2 t u and frame b at - 2 (1 - t) u equal, up to a constant."""

    # The step at full resolution is left out in places of 60 x 28 pixels where the one before it leaves less difference than this: the root of its variance in
    # a window, in the mean of the place
    ENOUGH = 2 / 255
    HALF = True  # keep the flow in a map of half resolution then, as the engines on GPUs do; the one on the processor has no need to
    DAMPING = 4 / 255**2
    LIMIT = {4: 3.0, 2: 1.5, 1: 1.5}  # pixels of the frame

    def __init__(self, maps, blocks, scales, grids, net, size, t, enough=ENOUGH):
        self.size, self.t, self.enough = size, t, enough
        (h, w), (nh, nw) = size, net

        def sums(blocks):
            def f(y, x):
                f = sum(
                    sample(maps[k][:, :4], y * nh / h / grids[k], x * nw / w / grids[k]) * scales[k] for k in blocks
                )
                return f * f.new_tensor([w / nw, h / nh] * 2).view(1, 4, 1, 1)

            return f

        self.coarse = sums([k for k in blocks if grids[k] > 1])
        fine = [k for k in blocks if grids[k] == 1]
        self.fine = sums(fine) if fine else lambda y, x: 0
        self.u = None  # and frame pixels per value

    def __call__(self, y, x):
        flow = self.coarse(y, x) + self.fine(y, x)
        return flow if self.u is None else flow + self.shared(self.correction(y, x))

    def motion(self):
        """Length of the motion between the frames, in pixels of a picture with 1080 lines, mean of 64 x 36 places"""
        h, w = self.size
        y, x = ((torch.arange(n) + 0.5) / n * size for n, size in ((36, h), (64, w)))
        flow = self(y[:, None], x[None])
        return (flow[:, 2:] - flow[:, :2]).norm(dim=1).mean().item() * 1080 / min(h, w)

    def correction(self, y, x):
        u, cell = self.u
        return sample(u, y / cell, x / cell)

    def shared(self, u):
        return torch.cat((2 * self.t * u, -2 * (1 - self.t) * u), 1)

    def correct(self, a, b, quarter):
        h, w = self.size
        for s in (4, 2, 1) if quarter else (2, 1):
            p, q = (means(v, s) for v in (a, b))
            y, x = ((torch.arange(n).to(p) + 0.5) * s for n in p.shape[2:])
            if s == 1:  # 2 x 2 pixels share the flow of the place where they meet
                y, x = pairs(y), pairs(x)
            y, x = y[:, None], x[None]
            flow = self(y, x)
            u, v = x + flow[:, ::2], y + flow[:, 1::2]
            inside = ((u >= 0.5) & (u <= w - 0.5) & (v >= 0.5) & (v <= h - 0.5)).all(1, keepdim=True)
            p, q = warp(p, flow[:, :2] / s), warp(q, flow[:, 2:] / s)
            # where a frame is sampled outside of its edges they need not show the same: there is no difference to remove
            u, left = self.step(2 * (self.t * p + (1 - self.t) * q), (p - q) * inside, self.LIMIT[s] / s)
            u = u * s
            if (
                s == 2
            ):  # from here on the flow so far comes from a map of half resolution, but for the full-resolution block's
                self.keep(flow - self.fine(y, x))
            if s == 2:
                worth = self.places(left)
            if s == 1:
                rows, columns = (torch.arange(n) for n in u.shape[2:])
                u = u * worth[rows // 7][:, columns // 15]
                y, x = ((torch.arange(n).to(u) + 0.5) * 4 for n in u.shape[2:])
                u = u + self.correction(y[:, None], x[None])
            self.u = u, 4 * s

    def step(self, seen, difference, limit):
        h, w = seen.shape[2:]
        seen, r = (F.pad(v, (3, 3 + -w % 4, 3, 3 + -h % 4), mode='replicate') for v in (seen, difference))
        gx, gy = (seen[..., 1:-1, 2:] - seen[..., 1:-1, :-2]) / 2, (seen[..., 2:, 1:-1] - seen[..., :-2, 1:-1]) / 2
        r = r[..., 1:-1, 1:-1]
        mean = lambda v: F.avg_pool2d(v, 8, 4)
        covariance = lambda v, w: mean(v * w) - mean(v) * mean(w)
        xx, xy, yy = covariance(gx, gx) + self.DAMPING, covariance(gx, gy), covariance(gy, gy) + self.DAMPING
        xr, yr = covariance(gx, r), covariance(gy, r)
        u = torch.cat((xy * yr - yy * xr, xy * xr - xx * yr), 1) / (xx * yy - xy * xy)
        u = u * (limit / u.norm(dim=1, keepdim=True).clamp_min(1e-6)).clamp_max(1)
        v, w = u[:, :1], u[:, 1:]
        xx, yy = xx - self.DAMPING, yy - self.DAMPING
        left = covariance(r, r) + 2 * (v * xr + w * yr) + v * v * xx + 2 * v * w * xy + w * w * yy
        return u, left.clamp_min(0).sqrt()[0, 0]

    def keep(self, seen):
        """`seen`: the flow without the full-resolution block's, at the places of the step at 1 / 2"""
        exact, u = self.coarse, self.u
        if self.HALF:
            self.coarse = lambda y, x: sample(seen, y / 2, x / 2)
        elif u is not None:  # the step at 1 / 4
            self.coarse = lambda y, x: exact(y, x) + self.shared(sample(u[0], y / u[1], x / u[1]))

    def places(self, left):
        """Per place of 15 x 7 windows of the full-resolution step whether it is worth it. 15 x 7 windows of the step at 1 / 2, `left` of each, cover 2 x 2 of them;
        those in the middle count for both sides"""
        h, w = left.shape
        out = left.new_zeros(-(-h // 7) * 2, -(-w // 15) * 2)
        for i in range(out.shape[0]):
            for j in range(out.shape[1]):
                y, x = i // 2 * 7 + i % 2 * 3, j // 2 * 15 + j % 2 * 7
                group = left[y : min(y + 4, i // 2 * 7 + 7), x : min(x + 8, j // 2 * 15 + 15)]
                out[i, j] = group.mean() > self.enough if group.numel() else 0
        return out


def pairs(x):
    """The middle of the pixels 1 and 2, 3 and 4, ... at the place of both"""
    first = (torch.arange(len(x), device=x.device) + 1) // 2 * 2 - 1
    return (x[first.clamp(min=0)] + x[(first + 1).clamp(max=len(x) - 1)]) / 2


def means(x, s):
    """[1, 1, H, W]: means of s x s pixels of x, whose last row and column are repeated where they are missing"""
    h, w = x.shape
    return F.avg_pool2d(F.pad(x[None, None], (0, -w % s, 0, -h % s), mode='replicate'), s)


def resize(x, scale):
    return F.interpolate(x, scale_factor=scale, mode='bilinear', align_corners=False)


def sample(x, v, u):
    """x at rows v and columns u (their shapes together are [H, W]), in pixels with centres at + 0.5, border clamped"""
    h, w = x.shape[2:]
    grid = torch.stack(torch.broadcast_tensors(2 * u / w - 1, 2 * v / h - 1), -1)
    return F.grid_sample(x, grid[None], 'bilinear', 'border', align_corners=False)


def triangle(n, m, width=1, step=None):
    """[m, n]: n pixels resized to m with a triangle `width` times as wide as two of the new pixels; bilinear when those are not fewer than before. `step`: old pixels
    per new one, for a picture that they do not fill; what lies behind them is zero"""
    step = step or n / m
    centre = (torch.arange(m, dtype=torch.float64)[:, None] + 0.5) * step
    reach = width * step if step > 1 else 1
    share = (1 - (torch.arange(n, dtype=torch.float64) + 0.5 - centre).abs() / reach).clamp(min=0)
    return torch.where(centre < n, share / share.sum(1, keepdim=True).clamp_min(1e-12), 0)
