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
        s = self.scales[k]
        resize = lambda x, scale: F.interpolate(x, scale_factor=scale, mode='bilinear', align_corners=False)
        x = resize(x, 1 / s)
        if flow is not None:
            x = torch.cat((x, resize(flow, 1 / s) / s), 1)
        for i in range(2):
            x = F.leaky_relu(self.conv(f'block.{k}.entry.{i}', x, stride=2, padding=1), 0.2)
        for j, d in enumerate(self.dilations[k]):
            x = F.leaky_relu(self.conv(f'block.{k}.res.{j}', x, padding=d, dilation=d) + x, 0.2)
        x = resize(F.pixel_shuffle(self.transposed(f'block.{k}.last', x), 2), s)
        return x[:, :4] * s, x[:, 4:5], x[:, 5:]

    @torch.inference_mode()
    def __call__(self, a, b, t=0.5, level=-1, lines=0):
        """a, b: pictures [1, 3, H, W], RGB 0 to 1, any size; returns the picture between them. `lines`: as network_height."""
        h, w = a.shape[2:]
        most, last = self.levels[level]
        most = min(n for n in (most, lines, h, w) if n)  # of the shorter side
        size = round(h * most / min(h, w)), round(w * most / min(h, w))
        luma = lambda p: (p * p.new_tensor(LUMA).view(1, 3, 1, 1)).sum(1, keepdim=True)
        shrink = lambda p: F.interpolate(p, size=size, mode='bilinear', align_corners=False, antialias=True)
        x, y = (F.pad(shrink(luma(p)), (0, -size[1] % self.padding, 0, -size[0] % self.padding)) for p in (a, b))
        fx, fy = self.encode(x), self.encode(y)
        time = torch.full_like(x[:, :1], t)
        flow = None
        for k in range(last + 1):
            if flow is None:
                flow, mask, carried = self.block(k, torch.cat((x, y, fx, fy, time), 1), None)
                continue
            f, g = flow[:, :2], flow[:, 2:]
            warped = [warp(p, d) for p, d in ((x, f), (y, g), (fx, f), (fy, g))]
            step, mask, carried = self.block(k, torch.cat((*warped, time, mask, carried), 1), flow)
            flow = flow + step
        flow, mask = flow[:, :, : size[0], : size[1]], mask[:, :, : size[0], : size[1]].sigmoid()
        if size != (h, w):
            flow, mask = (F.interpolate(m, size=(h, w), mode='bilinear', align_corners=False) for m in (flow, mask))
            flow = flow * flow.new_tensor([w / size[1], h / size[0]] * 2).view(1, 4, 1, 1)
        return warp(a, flow[:, :2], self.cubic) * mask + warp(b, flow[:, 2:], self.cubic) * (1 - mask)
