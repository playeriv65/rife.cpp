"""The sampler of a GPU for tests/reference.py. That of NVIDIA: a place between texels has 8 fraction bits, and so have the weights of the four texels. Found on a Quadro RTX 6000:
with exact samples the reference agrees with it to 54.5 dB on pictures with much grain, with rounded places alone to 54.5, with both to 58.7.
That of Apple rounds the place in the same way and multiplies the two fractions exactly: samples of one bright texel at 4096 places on an M1."""

import torch
from conftest import BACKEND


def fetch(x, v, u):
    """x at rows v and columns u, whole numbers at the centres of the texels, border clamped"""
    h, w = x.shape[2:]
    v, u = torch.broadcast_tensors(v.double().clamp(0, h - 1), u.double().clamp(0, w - 1))
    rounded = lambda x: (x * 256).round() / 256
    v, u = rounded(v), rounded(u)
    i, j = v.floor().long(), u.floor().long()
    f, g = v - i, u - j
    both = f * g if BACKEND == 'metal' else rounded(f * g)
    below, right = (i + 1).clamp(max=h - 1), (j + 1).clamp(max=w - 1)
    x = x.double()
    return (
        x[..., i, j] * (1 - f - g + both)
        + x[..., i, right] * (g - both)
        + x[..., below, j] * (f - both)
        + x[..., below, right] * both
    )


def sample(x, v, u):
    """For reference.sample"""
    return fetch(x, v - 0.5, u - 0.5).float()


def warp(x, flow, kernel=None):
    """For reference.warp. A kernel is that of the B-spline, whose taps are sampled in pairs, as output.slang does"""
    h, w = x.shape[2:]
    u = torch.arange(w).view(1, -1) + flow[0, 0].double()
    v = torch.arange(h).view(-1, 1) + flow[0, 1].double()
    if kernel is None:
        return fetch(x, v, u).float()
    u, v = u.clamp(0, w - 1), v.clamp(0, h - 1)
    i, j = v.floor(), u.floor()

    def pairs(f):
        """Weight and place of each"""
        a, b, c, d = kernel(f)
        return (a + b, b / (a + b) - 1), (c + d, d / (c + d) + 1)

    return sum(fetch(x, i + y, j + z) * p * q for p, y in pairs(v - i) for q, z in pairs(u - j)).clamp(0, 1).float()
