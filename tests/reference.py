"""The network in plain PyTorch, fp32, from a model file: what every kernel is checked against.

Graph and warping follow Practical-RIFE 4.25 (https://github.com/hzwer/Practical-RIFE, MIT License, Copyright (c) 2021 hzwer; see NOTICE)."""

import gguf
import numpy as np
import torch
import torch.nn.functional as F

LUMA = (0.2126, 0.7152, 0.0722)


def warp(x, flow, cubic=False):
    """Samples x at every pixel's position + flow, border clamped. Catmull-Rom clamps the position first, then the taps, and the result to 0 to 1."""
    h, w = x.shape[2:]
    u = torch.arange(w, device=x.device).view(1, 1, -1) + flow[:, 0].double()
    v = torch.arange(h, device=x.device).view(1, -1, 1) + flow[:, 1].double()
    if not cubic:
        grid = torch.stack((u * 2 / (w - 1) - 1, v * 2 / (h - 1) - 1), -1).to(x.dtype)
        return F.grid_sample(x, grid, 'bilinear', 'border', align_corners=True)
    u, v = u.clamp(0, w - 1), v.clamp(0, h - 1)
    out = 0
    for y, wy in zip(*taps(v), strict=True):
        for i, wx in zip(*taps(u), strict=True):
            index = (y.clamp(0, h - 1) * w + i.clamp(0, w - 1)).flatten(1)[:, None].expand(-1, x.shape[1], -1)
            out = out + x.flatten(2).gather(2, index).view_as(x) * (wy * wx)[:, None].to(x.dtype)
    return out.clamp(0, 1)


def taps(p):
    i = p.floor()
    f = p - i
    weights = (
        ((-0.5 * f + 1) * f - 0.5) * f,
        (1.5 * f - 2.5) * f * f + 1,
        ((-1.5 * f + 2) * f + 0.5) * f,
        (0.5 * f - 0.5) * f * f,
    )
    return [i.long() + k for k in (-1, 0, 1, 2)], weights


class Reference:
    def __init__(self, path, device='cpu'):
        f = gguf.GGUFReader(path)
        self.w = {
            t.name: torch.from_numpy(t.data.astype(np.float32)).view(*t.shape.tolist()[::-1]).to(device)
            for t in f.tensors
        }
        value = lambda key: f.fields[key].contents()
        self.cubic = value('rife.output_filter') == 'catmull_rom'
        self.scales = value('rife.block.scale')
        self.levels = list(zip(value('rife.level.lines'), value('rife.level.block'), strict=True))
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
        return self.transposed('encoder.3', x)

    def block(self, k, x, flow):
        """Its step of the flow (in pixels of the block), mask and features, on the block's own grid"""
        s = self.scales[k]
        x = resize(x, 1 / s)
        if flow is not None:
            x = torch.cat((x, resize(flow, 1 / s) / s), 1)
        for i in range(2):
            x = F.leaky_relu(self.conv(f'block.{k}.entry.{i}', x, stride=2, padding=1), 0.2)
        for j, d in enumerate(self.dilations[k]):
            x = F.leaky_relu(self.conv(f'block.{k}.res.{j}', x, padding=d, dilation=d) + x, 0.2)
        return F.pixel_shuffle(self.transposed(f'block.{k}.last', x), 2)

    def maps(self, x, y, t, last):
        """x, y: the network's pictures [1, 1, H, W], padded. What the blocks 0 to `last` return"""
        fx, fy = self.encode(x), self.encode(y)
        time = torch.full_like(x, t)
        out = [self.block(0, torch.cat((x, y, fx, fy, time), 1), None)]
        flow = 0
        for k in range(1, last + 1):
            s = self.scales[k - 1]
            large = resize(out[-1], s)
            flow, mask, carried = flow + large[:, :4] * s, large[:, 4:5], large[:, 5:]
            f, g = flow[:, :2], flow[:, 2:]
            warped = [warp(p, d) for p, d in ((x, f), (y, g), (fx, f), (fy, g))]
            out.append(self.block(k, torch.cat((*warped, time, mask, carried), 1), flow))
        return out

    @torch.inference_mode()
    def planes(self, a, b, t=0.5, level=-1, lines=0, rgb=False, full_range=False, bits=8, chroma_location=0):
        """a, b: the planes [H, W] of two frames, 0 to 1 for the smallest and largest code. Returns the planes between them. `lines`: as network_height."""
        h, w = a[0].shape
        most, last = self.levels[level]
        most = min(n for n in (most, lines, h, w) if n)  # of the shorter side
        nh, nw = (int(n * most / min(h, w) + 0.5) for n in (h, w))

        def picture(p):
            luma = sum(c * f for c, f in zip(p, LUMA, strict=True)) if rgb else p[0]
            if not (rgb or full_range):  # black is 16 and white 235 of 255
                luma = (luma * (2**bits - 1) / 2 ** (bits - 8) - 16) / 219
            luma = area(h, nh).to(luma) @ luma @ area(w, nw).to(luma).T
            return F.pad(luma.clamp(0, 1)[None, None], (0, -nw % self.padding, 0, -nh % self.padding))

        maps = self.maps(picture(a), picture(b), t, last)
        out = []
        for p, q in zip(a, b, strict=True):
            ph, pw = p.shape
            sy, sx = 2 if ph < h else 1, 2 if pw < w else 1
            left, up = sx > 1 and chroma_location in (0, 2, 4), sy > 1 and chroma_location in (2, 3)
            down = sy > 1 and chroma_location in (4, 5)
            # where the plane's samples sit in the network's picture
            x = ((torch.arange(pw).to(p) + 0.5) * sx - 0.5 * left) * nw / w
            y = ((torch.arange(ph).to(p) + 0.5) * sy + 0.5 * (down - up)) * nh / h
            large = [sample(m[:, :5], y / s, x / s) for m, s in zip(maps, self.scales[: last + 1], strict=True)]
            flow = sum(m[:, :4] * s for m, s in zip(large, self.scales[: last + 1], strict=True))
            flow = flow * flow.new_tensor([w / nw / sx, h / nh / sy] * 2).view(1, 4, 1, 1)
            mask = large[-1][:, 4:].sigmoid()
            p, q = (warp(m[None, None], f, self.cubic) for m, f in ((p, flow[:, :2]), (q, flow[:, 2:])))
            out.append((p * mask + q * (1 - mask))[0, 0])
        return out

    def __call__(self, a, b, t=0.5, level=-1, lines=0):
        """The same for pictures [1, 3, H, W], RGB"""
        return torch.stack(self.planes(a[0], b[0], t, level, lines, rgb=True))[None]


def resize(x, scale):
    return F.interpolate(x, scale_factor=scale, mode='bilinear', align_corners=False)


def sample(x, v, u):
    """x at the grid of rows v and columns u, in pixels with centres at + 0.5, border clamped"""
    h, w = x.shape[2:]
    grid = torch.stack(torch.broadcast_tensors(2 * u[None] / w - 1, 2 * v[:, None] / h - 1), -1)
    return F.grid_sample(x, grid[None], 'bilinear', 'border', align_corners=False)


def area(n, m):
    """[m, n]: means over m equal parts of n pixels; a pixel that lies in two parts counts with its shares"""
    edge = torch.arange(m + 1, dtype=torch.float64) * n / m
    i = torch.arange(n, dtype=torch.float64)
    share = torch.minimum(edge[1:, None], i + 1) - torch.maximum(edge[:-1, None], i)
    return share.clamp(min=0) * m / n
