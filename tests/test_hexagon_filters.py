"""The filters for the DSP (src/engine/vulkan/hexagon/filters.cpp) read tile by tile, as its matrix unit does, give the layers of the network. No phone."""

import ctypes

import numpy as np
import pytest
import torch
import torch.nn.functional as F
from conftest import ABOUT, built, random_state
from convert import layers, write

T = 32


def leaky(x):
    return F.leaky_relu(x, 0.2)


class Reader:
    """Takes layer after layer, in the order of src/engine/vulkan/hexagon/dsp/net.c"""

    def __init__(self, blob):
        self.blob, self.at = blob, 0

    def layer(self, out, taps, tiles=1):  # out: output tiles -> filter [32 out][taps][32 tiles], bias
        n = out * taps * tiles * T * T
        w = self.blob[self.at : self.at + n].view(out, taps, tiles, T // 2, T, 2)
        b = self.blob[self.at + n : self.at + n + out * 2 * T].view(out * T, 2)
        self.at += n + out * 2 * T
        assert torch.equal(b[:, 0], b[:, 1])
        return w.permute(0, 4, 1, 2, 3, 5).reshape(out * T, taps, tiles * T), b[:, 0]


def convolve(x, w, b, rows, columns, stride=(1, 1)):
    """x [channels][h][w] in tiles of pixels; taps in rows and columns relative to stride * position; zeros outside"""
    pad = 4
    x = F.pad(x, (pad,) * 4)
    h, width = (x.shape[1] - 2 * pad) // stride[0], (x.shape[2] - 2 * pad) // stride[1]
    taps = [x[:, pad + r :: stride[0], pad + c :: stride[1]][:, :h, :width] for r in rows for c in columns]
    return torch.einsum('ntk,tkyx->nyx', w, torch.stack(taps)) + b[:, None, None]


def pairs(x, shift):
    """[c][h][w] -> [32][h][pairs of pixels x - shift, x + 1 - shift], 16 channels each"""
    x = F.pad(x, (shift, shift, 0, 0, 0, 16 - x.shape[0]))
    x = x[:, :, : x.shape[2] // 2 * 2]
    return x.unflatten(2, (-1, 2)).permute(3, 0, 1, 2).flatten(0, 1)


def close(got, want):
    assert (got - want).abs().max() < 2e-3 * want.abs().max()  # the filters are fp16


THREE = (-1, 0, 1)


@pytest.fixture(scope='module')
def network(tmp_path_factory):
    """Its tensors, and the filters of a model with encoder, one coarse block and the full-resolution block"""
    tensors = layers(random_state((192, 128, 96, 64, 24), 3))
    path = tmp_path_factory.mktemp('model') / 'net.gguf'
    write(path, tensors, 'untrained', [32, 16, 8, 4, 1], [[1, 2, 3]] * 4 + [[1, 1, 1]], levels=[(0, 4)], **ABOUT)
    call = ctypes.CDLL(str(built('hexagon_filters'))).hexagon_filters_of
    call.argtypes, call.restype = [ctypes.c_char_p, ctypes.c_void_p, ctypes.c_size_t], ctypes.c_size_t
    blob = np.zeros(call(str(path).encode(), None, 0), np.uint16)
    call(str(path).encode(), blob.ctypes.data, len(blob))
    values = torch.from_numpy(blob.view(np.float16).astype(np.float32))
    return {k: torch.as_tensor(np.asarray(v)).float() for k, v in tensors.items()}, Reader(values)


def test_every_filter_is_the_layer(network):
    g, r = network
    # encoder
    luma = torch.rand(1, 1, 16, 128)
    want = [leaky(F.conv2d(luma, g['encoder.0.weight'], g['encoder.0.bias'], 2, 1))]
    for i in (1, 2):
        want.append(leaky(F.conv2d(want[-1], g[f'encoder.{i}.weight'], g[f'encoder.{i}.bias'], 1, 1)))
    want.append(F.conv_transpose2d(want[-1], g['encoder.3.weight'], g['encoder.3.bias'], 2, 1))
    w, b = r.layer(7, 3)  # a filter for each of 7 output pairs that share a tile of 32 columns from 28 b - 1 on
    rows = F.pad(luma[0, 0], (1, 32, 1, 1))
    for c in range(32):
        i = c % 7
        columns = slice(28 * (c // 7), 28 * (c // 7) + T)
        x = torch.stack([rows[y : 16 + y : 2, columns] for y in range(3)])  # [tap][y][column]
        got = torch.einsum('ntk,tyk->ny', w[T * i : T * i + T], x) + b[T * i : T * i + T, None]
        close(leaky(got), pairs(want[0][0], 0)[:, :, c])
    for i in (1, 2):
        got = convolve(pairs(want[i - 1][0], 1), *r.layer(1, 6), THREE, (0, 1))
        close(leaky(got)[:, :, :32], pairs(want[i][0], 0))
    got = convolve(pairs(want[2][0], 1), *r.layer(1, 6), THREE, (0, 1))[:, :, :32]
    close(got.view(2, 4, 4, 8, 32).permute(2, 3, 0, 4, 1).reshape(4, 16, 128), want[3][0])

    # coarse blocks
    for k, width in enumerate((192, 128, 96, 64)):
        name, tiles = f'block.{k}.', -(-width // T)
        half = -(-(width // 2) // T)
        first = 24 if k else 11
        x = torch.rand(1, first, 32, 32)
        got = leaky(convolve(F.pad(x[0], (0, 0, 0, 0, 0, T - first)), *r.layer(half, 9), THREE, THREE, (2, 2)))
        x = leaky(F.conv2d(x, g[name + 'entry.0.weight'], g[name + 'entry.0.bias'], 2, 1))
        close(got[: width // 2], x[0])
        got = leaky(convolve(got, *r.layer(tiles, 9, half), THREE, THREE, (2, 2)))
        x = leaky(F.conv2d(x, g[name + 'entry.1.weight'], g[name + 'entry.1.bias'], 2, 1))
        close(got[:width], x[0])
        for j, d in enumerate((1, 2, 3)):
            x = leaky(F.conv2d(x, g[f'{name}res.{j}.weight'], g[f'{name}res.{j}.bias'], 1, d, d) + x)
            taps = (-d, 0, d)
            got = leaky(convolve(got, *r.layer(tiles, 9, tiles), taps, taps))
            close(got[:width], x[0])
        out = F.pixel_shuffle(F.conv_transpose2d(x, g[name + 'last.weight'], g[name + 'last.bias'], 2, 1), 2)[0]
        for parity in range(4):
            py, px = parity >> 1, parity & 1
            made = convolve(got, *r.layer(2, 4, tiles), (py - 1, py), (px - 1, px)).view(4, 16, 8, 8)
            for j in range(4):
                pixel = out[:, 2 * py + (j >> 1) :: 4, 2 * px + (j & 1) :: 4]
                close(made[j, :5], pixel[:5])
                close(made[j, 8:], pixel[5:13])

    # the full-resolution block behind entry.0
    half = torch.rand(1, 12, 32, 64)
    x = leaky(F.conv2d(half, g['block.4.entry.1.weight'], g['block.4.entry.1.bias'], 2, 1))
    got = leaky(convolve(pairs(half[0], 1), *r.layer(1, 6), THREE, (0, 1), (2, 1)))[:, :, :32]
    close(got[:24], x[0])
    assert got[24:].abs().max() == 0
    for j in range(3):
        x = leaky(F.conv2d(x, g[f'block.4.res.{j}.weight'], g[f'block.4.res.{j}.bias'], 1, 1) + x)
        got = leaky(convolve(got, *r.layer(1, 9), THREE, THREE))
        close(got[:24], x[0])
    want = F.pixel_shuffle(F.conv_transpose2d(x, g['block.4.last.weight'], g['block.4.last.bias'], 2, 1), 2)[0]
    flow = torch.stack([convolve(got, *r.layer(1, 6), rows, THREE) for rows in ((-1, 0), (0, 1))])
    close(flow.view(2, 2, 4, 4, 16, 32).permute(3, 4, 0, 1, 5, 2).reshape(4, 64, 128), want[:4])
    mask = convolve(got, *r.layer(1, 9), THREE, THREE)[:16].view(4, 4, 16, 32)
    close(mask.permute(2, 0, 3, 1).reshape(64, 128), want[4])
    assert r.at == len(r.blob)
