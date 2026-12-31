"""What `device.benchmark` checks a GPU with: the picture between two made-up frames, as the network in PyTorch computes it (src/core/check.h).

python tools/check.py models/rife-*.gguf     puts it into these files: needed again whenever the engine computes something new on purpose"""

import shutil
import sys
import tempfile
from pathlib import Path

import gguf
import numpy as np
import torch
import torch.nn.functional as F

sys.path.append(str(Path(__file__).resolve().parents[1] / 'tests'))

from reference import ALL_PARTS, Reference, resize

W, H, TIME, STEP = 640, 360, 0.4, 37


def corner(x, y, seed):
    with np.errstate(over='ignore'):
        h = (
            x.astype(np.uint32) * np.uint32(374761393)
            + y.astype(np.uint32) * np.uint32(668265263)
            + np.uint32(seed) * np.uint32(2246822519)
        )
        return ((h ^ h >> np.uint32(13)) * np.uint32(1274126177) >> np.uint32(24)).astype(np.int64)


def noise(x, y, cell, seed):
    x, y = x + (1 << 14), y + (1 << 14)
    i, j, u, v = x // cell, y // cell, x % cell, y % cell
    upper = corner(i, j, seed) * (cell - u) + corner(i + 1, j, seed) * u
    lower = corner(i, j + 1, seed) * (cell - u) + corner(i + 1, j + 1, seed) * u
    return (upper * (cell - v) + lower * v) // (cell * cell)


def frame(n):
    """Y, U and V of frame `n`, uint8"""
    planes = []
    for plane in range(3):
        s = 2 if plane else 1
        y, x = np.mgrid[0:H:s, 0:W:s]
        front = (abs(x - 320 + 14 * n) < 120) & (abs(y - 180 - 6 * n) < 80)
        p, q = np.where(front, x + 14 * n, x - 9 * n), np.where(front, y - 6 * n, y + 5 * n)
        which = lambda k, plane=plane: 10 * plane + k
        texture = lambda k, p=p, q=q, which=which: (
            (2 * noise(p, q, 48, which(k)) + noise(p, q, 11, which(k + 1)) + noise(p, q, 4, which(k + 2))) // 4
        )
        v = np.where(front, texture(3), texture(0))
        planes.append((64 + v // 2 if plane else 16 + v * 219 // 255).astype(np.uint8))
    return planes


def packed(planes):
    """Every 37th sample, four in a number: `rife.check` of the model file"""
    codes = np.concatenate([p.ravel() for p in planes])[::STEP].astype(np.uint32)
    codes = np.pad(codes, (0, -len(codes) % 4)).reshape(-1, 4)
    return (codes << np.arange(0, 32, 8, dtype=np.uint32)).sum(1, dtype=np.uint32)


PLACES = 48


def sampled(maps):
    """All channels of a map [1, C, H, W] at the places of Check::place"""
    h, w = maps.shape[2:]
    at = [(i * 2654435769 % 2**32) * h * w >> 32 for i in range(PLACES)]
    return maps[0].flatten(1)[:, at].T.flatten()


class Watched(Reference):
    """Keeps what the stages of the last run have returned"""

    def encode(self, x):
        self.features.append(super().encode(x))
        return self.features[-1]

    def maps(self, x, y, t, last):
        self.features, self.picture = [], x
        return super().maps(x, y, t, last)

    def stages(self):
        """What Check::stages names: the picture and the features of frame 0, what every block adds to the flow, and its mask, the correction"""
        maps, flow = self.run
        out = [F.pad(self.picture, (0, 0, 0, 0, 0, 1)) if self.rgb else self.picture, self.features[0]]
        for k, made in enumerate(maps):
            s = self.scales[k]
            added = made[:, :4]
            if self.area_inputs and k and s > 1:  # it has the flow that the block has read
                added = added - resize(maps[k - 1][:, :4], self.scales[k - 1] / s) * self.scales[k - 1] / s
            out.append(torch.cat((added, made[:, 4:5]), 1))
        out = [sampled(m) for m in out]
        # a run for its own time has no correction; stages with nothing but zeros are not compared
        return [*out, torch.zeros(2 * PLACES) if flow.u is None else sampled(flow.u[0])]


def values(model):
    """One picture per distinct network size and last block, including levels for larger films."""
    r = Watched(model)
    size = min((n for n in r.frames if n >= H), default=0)
    best = max(i for i, n in enumerate(r.frames) if n == size)
    a, b = ([torch.from_numpy(p) / 255 for p in frame(n)] for n in (0, 1))

    def picture(i):
        return packed([(p * 255).round().clamp(0, 255).byte().numpy() for p in r.planes(a, b, TIME, i)])

    def key(i):
        lines, block = r.levels[i]
        return min(lines or H, H), block

    result = {'check': picture(best), 'check_stages': torch.cat(r.stages()).numpy().astype(np.float32).view(np.uint32)}
    seen = {key(best)}
    extra = []
    for i in range(len(r.levels)):
        if key(i) not in seen:
            seen.add(key(i))
            extra.append(picture(i))
    if extra:
        result['check_levels'] = np.concatenate(extra)
    return result


def renewed(path, file):
    """Writes `file`: the model of `path` with new numbers. `path` is closed again at the end, or Windows would not let it be replaced"""
    old = gguf.GGUFReader(path)
    new = {f'rife.{key}': [int(v) for v in made] for key, made in values(path).items()}
    f = gguf.GGUFWriter(file, 'rife')
    for name, v in old.fields.items():
        if not name.startswith('GGUF.') and name not in ('general.architecture', 'rife.check_parts', *new):
            f.add_key_value(name, v.contents(), v.types[0], v.types[1] if len(v.types) > 1 else None)
    for name, made in new.items():
        f.add_key_value(name, made, gguf.GGUFValueType.ARRAY, gguf.GGUFValueType.UINT32)
    f.add_uint32('rife.check_parts', ALL_PARTS)
    for t in old.tensors:
        f.add_tensor(t.name, t.data)
    f.write_header_to_file()
    f.write_kv_data_to_file()
    f.write_tensors_to_file()
    f.close()


def renew(path):
    with tempfile.TemporaryDirectory() as folder:
        renewed(path, f'{folder}/model.gguf')
        shutil.move(f'{folder}/model.gguf', path)


if __name__ == '__main__':
    for file in sys.argv[1:]:
        renew(file)
