"""Films in HDR10 and HLG in the player of the browser (web/src/hdr.ts): what the canvas gets, against BT.2100 in numpy. Needs what test_web.py does, and ffmpeg."""

import os
import subprocess

import numpy as np
import pytest
from test_engine import untrained
from test_web import browser, pytestmark  # noqa: F401

FFMPEG = os.environ.get('RIFE_FFMPEG')
W, H, ROWS, COLUMNS = 640, 360, 4, 8
WEIGHTS = np.array([0.2627, 0.678, 0.0593])
TRANSFER = {'pq': 'smpte2084', 'hlg': 'arib-std-b67'}


def patches():
    """Codes of Y, U and V in limited range: greys from black to white, then colours at two levels"""
    greys = [(y, 512, 512) for y in (64, 65, 80, 128, 200, 256, 320, 384, 448, 502, 503, 580, 640, 720, 800, 940)]
    corners = [(1, 0, 0), (0, 1, 0), (0, 0, 1), (0, 1, 1), (1, 0, 1), (1, 1, 0), (1, 0.5, 0.5), (0.5, 1, 0.5)]
    colours = []
    for rgb in np.array([np.array(c) * level for level in (0.5, 0.75) for c in corners]):
        y = WEIGHTS @ rgb
        colours.append((64 + 876 * y, 512 + 896 * (rgb[2] - y) / 1.8814, 512 + 896 * (rgb[0] - y) / 1.4746))
    return np.array(greys + [tuple(round(x) for x in c) for c in colours])


def to_xyz(*primaries):
    white = np.array([0.3127, 0.329])
    columns = np.array([[x / y, 1, (1 - x - y) / y] for x, y in primaries]).T
    return columns * np.linalg.solve(columns, [white[0] / white[1], 1, (1 - white.sum()) / white[1]])


P3 = to_xyz((0.68, 0.32), (0.265, 0.69), (0.15, 0.06))
BT2020 = to_xyz((0.708, 0.292), (0.17, 0.797), (0.131, 0.046))


def rgb_of(codes, weights):
    y, u, v = ((codes - [64, 512, 512]) / [876, 896, 896]).T
    r, b = y + 2 * (1 - weights[0]) * v, y + 2 * (1 - weights[2]) * u
    return np.stack([r, (y - weights[0] * r - weights[2] * b) / weights[1], b], 1)


def light_of(canvas):
    """cd/m2 of BT.2020 red, green and blue, from Display P3 with sRGB's curve and 1 for 203 cd/m2"""
    size = np.abs(canvas)
    p3 = np.sign(canvas) * np.where(size <= 0.04045, size / 12.92, ((size + 0.055) / 1.055) ** 2.4)
    return 203 * p3 @ np.linalg.solve(BT2020, P3).T


def light(signal, transfer):
    """The same for R'G'B' of a film"""
    if transfer == 'pq':
        p = signal ** (1 / 78.84375)
        return 10000 * (np.maximum(p - 0.8359375, 0) / (18.8515625 - 18.6875 * p)) ** (1 / 0.1593017578125)
    scene = np.where(signal <= 0.5, signal**2 / 3, (np.exp((signal - 0.55991073) / 0.17883277) + 0.28466892) / 12)
    return 1000 * scene * np.maximum(scene @ WEIGHTS, 1e-9)[:, None] ** 0.2


def film_in(folder, transfer):
    untrained(folder / 'model.gguf')
    codes = patches().astype(np.uint16)
    grid = codes.reshape(ROWS, COLUMNS, 3)
    planes = [
        np.kron(grid[..., i], np.ones((H // ROWS // n, W // COLUMNS // n), np.uint16)) for i, n in enumerate((1, 2, 2))
    ]
    how = [
        '-color_primaries',
        'bt2020',
        '-color_trc',
        TRANSFER[transfer],
        '-colorspace',
        'bt2020nc',
        '-color_range',
        'tv',
    ]
    raw = ['-f', 'rawvideo', '-pix_fmt', 'yuv420p10le', '-s', f'{W}x{H}', '-r', '24', *how, '-i', '-']
    vp9 = ['-c:v', 'libvpx-vp9', '-profile:v', '2', '-lossless', '1', '-cpu-used', '8', *how]
    film = b''.join(p.astype('<u2').tobytes() for p in planes) * 12
    subprocess.run([FFMPEG, '-v', 'error', *raw, *vp9, folder / 'film.webm'], input=film, check=True)
    return codes


@pytest.mark.skipif(not FFMPEG, reason='needs RIFE_FFMPEG')
@pytest.mark.parametrize('transfer', ['pq', 'hlg'])
@pytest.mark.parametrize('way, off, share', [(None, 2, 0.001), ('texture', 18, 0.01)], ids=['planes', 'texture'])
def test_a_canvas_has_the_light_of_the_film(tmp_path, transfer, way, off, share):
    """As frames of the film and as new ones. Decoders in software hand out 10 bits. As a texture Chrome has 8 of them under Linux, rounded twice, and too little
    blue where there is much: libyuv, which makes RGB there, has no room for this factor. No film is read so there, see `matrixOf`"""
    codes = film_in(tmp_path, transfer)
    points = [
        [(2 * i + 1) * W // COLUMNS // 2, (2 * j + 1) * H // ROWS // 2] for j in range(ROWS) for i in range(COLUMNS)
    ]
    hdr = {'transfer': transfer, 'matrix': [0.2627, 0.0593]}
    seen = browser('shown', tmp_path, {'file': 'film.webm', 'hdr': hdr, 'way': way, 'points': points})
    assert seen['canvas'] == 'extended'
    assert all((c['transfer'], c['primaries'], c['format']) == (transfer, 'bt2020', 'I420P10') for c in seen['colors'])
    rgb = rgb_of(codes, WEIGHTS).clip(0, 1)
    whole = np.ones(len(codes), bool) if way is None else codes[:, 1] < 520
    assert whole.sum() >= 24
    ideal = light(rgb, transfer)
    # What `off` codes of the film are in light, and a share of the brightest of the three, for the darkest: fp16 has 11 bits for it
    step = light(np.minimum(rgb + off / 1023, 1.02), transfer) - ideal + share * ideal.max(1, keepdims=True) + 1e-3
    for kind in ('given', 'new'):
        errors = (np.abs(light_of(np.array(seen[kind])) - ideal) / step).max(1) * whole
        assert errors.max() < 1, (
            kind,
            {tuple(map(int, codes[i])): errors[i].round(2) for i in np.argsort(-errors)[:5]},
        )


@pytest.mark.skipif(not FFMPEG, reason='needs RIFE_FFMPEG')
def test_only_a_screen_with_hdr_gets_it(tmp_path):
    film_in(tmp_path, 'pq')
    seen = browser('ranges', tmp_path, 'film.webm')
    for where, one in seen.items():
        assert one.get('failed') is None and one['frames'], (where, one)
    assert seen['high page']['format'] == 'rgba16float'
    assert seen['standard page']['format'] in ('bgra8unorm', 'rgba8unorm')
