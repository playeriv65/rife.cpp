"""A network in 8 bit for the tests, made from one in fp16 with the largest values that its maps have for one pair of pictures. scripts/int8 of the research
repository chooses better steps."""

import gguf
import numpy as np
import torch
from reference import Integers, Reference

FACTOR = 255  # largest factor of a sum; 16 bits would do


class Watched(Reference):
    """Keeps the largest value of every channel that a layer reads, and of what the transposed layers return"""

    def __init__(self, path):
        super().__init__(path)
        self.read, self.made = {}, {}

    def conv(self, name, x, **options):
        self.read[name] = x.abs().amax((0, 2, 3)).double()
        return super().conv(name, x, **options)

    def transposed(self, name, x):
        out = super().transposed(name, x)
        self.read[name], self.made[name] = (v.abs().amax((0, 2, 3)).double() for v in (x, out))
        return out


def write_codes(model, path, a, b):
    """The tensors of `model` in 8 bit (docs/model_file.md) to `path`. a, b: luma [1, 1, H, W], padded"""
    net = Watched(model)
    net.maps(a, b, 0.5, len(net.scales) - 1)
    resconvs = [len(d) for d in net.dilations]
    wide = Integers.wide_maps(resconvs)
    out, steps = {}, {'picture': torch.full((1,), 1 / 255).double()}
    even = lambda step, n: torch.full((n,), step).double()

    def layer(name, source, target, transposed=False, leaky=True, step=None):
        """`target`: map whose codes the layer makes; `step`: per output channel, if not that of the map"""
        w, bias = net.w[f'{name}.weight'].double(), net.w[f'{name}.bias'].double()
        s_in, s_out = steps[source], steps[target] if step is None else step
        fine = name.endswith(('entry.0', 'last'))
        before = 8 if fine or source in wide else 0
        real = w * s_in.view((-1, 1, 1, 1) if transposed else (1, -1, 1, 1))
        dims = (0, 2, 3) if transposed else (1, 2, 3)
        # a sum of 1; sums stay below 2^23, or 2^31 where they are shifted
        room = 2.0 ** (22 + before)
        largest = (real.abs().sum(dims) * 32767 if source in wide or fine else real.abs().sum(dims) * 255) + bias.abs()
        one = torch.maximum(real.abs().amax(dims) / (32639 if fine else 127), largest / room)
        residual = '.res.' in name
        if residual:
            one = torch.maximum(one, s_in / 32767)
        unit = 5 if leaky else 1
        ratio = one * 2.0**before / s_out / unit
        shift = (FACTOR / unit / ratio).log2().floor()
        factor = (ratio * shift.exp2()).round().clamp_min(1) * unit
        view = (1, -1, 1, 1) if transposed else (-1, 1, 1, 1)
        out[f'{name}.weight'] = (real / one.view(view)).round(), np.int16 if fine else np.int8
        out[f'{name}.bias'] = (bias / one).round(), np.int32
        out[f'{name}.factor'], out[f'{name}.shift'] = (factor, np.int16), (shift, np.int8)
        if residual:
            out[f'{name}.residual'] = (s_in / one).round(), np.int16

    def map_of(name, reader):
        steps[name] = net.read[reader].clamp_min(1e-4) / (4095 if name in wide else 127)

    source = 'picture'
    for i in range(3):
        map_of(f'encoder.{i}', f'encoder.{i + 1}')
        layer(f'encoder.{i}', source, f'encoder.{i}')
        source = f'encoder.{i}'
    steps['features'] = net.made['encoder.3'] / 127
    layer('encoder.3', source, 'features', transposed=True, leaky=False)
    for k, n in enumerate(resconvs):
        at = f'block.{k}.'
        given = [even(1 / 255, 2), steps['features'], steps['features'], even(1 / 120, 1)]
        if k:
            mask = net.read[at + 'entry.0'][11:12].clamp_min(1e-4) / 127
            given += [mask, steps[f'block.{k - 1}.level'][5:], even(1 / 32 / net.scales[k], 4)]
        steps[at + 'input'] = torch.cat(given)
        names = ['entry.0', 'entry.1', *(f'res.{j}' for j in range(n)), 'last']
        source = at + 'input'
        for name, reader in zip(names[:-1], names[1:], strict=True):
            map_of(at + name, at + reader)
            layer(at + name, source, at + name)
            source = at + name
        carried = net.made[at + 'last'].view(13, 4).amax(1)[5:].clamp_min(1e-4) / 127
        steps[at + 'level'] = torch.cat((even(1 / 512, 4), even(1 / 256, 1), carried))
        layer(at + 'last', source, None, transposed=True, leaky=False, step=steps[at + 'level'].repeat_interleave(4))
    f = gguf.GGUFWriter(path, 'rife')
    for name, (v, kind) in out.items():
        f.add_tensor(name, np.ascontiguousarray(v.numpy().astype(kind)))
    for name, step in steps.items():
        f.add_tensor(f'{name}.step', step.numpy().astype(np.float32))
    f.write_header_to_file()
    f.write_kv_data_to_file()
    f.write_tensors_to_file()
    f.close()
