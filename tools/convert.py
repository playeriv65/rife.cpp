"""Makes a model file for rife.cpp from the weights of RIFE 4.25 or 4.25.lite, or of a network of the same family.

  python tools/convert.py train_log/flownet.pkl rife-4.25.lite.gguf --name "Practical-RIFE 4.25.lite" --date 2024-10-20 --scales 32 16 8 4 1

The file holds the network's convolutions in fp16; the factor `beta` of the ResConvs is multiplied into filter and bias (docs/model_file.md)."""

import argparse
import re

import gguf
import numpy as np
import torch


def layers(state):
    """The state dict of `flownet.pkl` -> {name in the model file: tensor}, without the parts that only training uses."""
    state = {k.removeprefix('module.'): v.float() for k, v in state.items()}
    out = {}
    for key, v in state.items():
        block, layer, kind = re.fullmatch(r'(encode|block\d+|teacher|caltime)\.(.+)\.(weight|bias|beta)', key).groups()
        if block in ('teacher', 'caltime') or kind == 'beta':
            continue
        if block == 'encode':
            name = 'encoder.' + layer.removeprefix('cnn')
        elif m := re.fullmatch(r'conv0\.(\d)\.0', layer):
            name = f'block.{block[5:]}.entry.{m[1]}'
        elif m := re.fullmatch(r'convblock\.(\d+)\.conv', layer):
            name = f'block.{block[5:]}.res.{m[1]}'
            beta = state[f'{block}.convblock.{m[1]}.beta'].flatten()  # leaky_relu(conv(x) * beta + x)
            v = v * beta.view(-1, 1, 1, 1) if kind == 'weight' else v * beta
        elif layer == 'lastconv.0':
            name = f'block.{block[5:]}.last'
        else:
            raise ValueError(f'unknown layer {key}')
        out[f'{name}.{kind}'] = v
    return out


def write(
    path,
    tensors,
    name,
    scales,
    dilations=None,
    output_filter='catmull_rom',
    exits=None,
    *,
    date,
    description,
    license,
    unfinished=False,
):
    """`dilations`: a list per block, default 1 everywhere. `exits`: the last block of every exit, default only the last one. `date`: of the weights,
    2026-12-22."""
    blocks = range(1 + max(int(n.split('.')[1]) for n in tensors if n.startswith('block.')))
    res = [sum(re.fullmatch(rf'block\.{k}\.res\.\d+\.weight', n) is not None for n in tensors) for k in blocks]
    dilations = dilations or [[1] * n for n in res]
    if len(scales) != len(blocks) or [len(d) for d in dilations] != res:
        raise ValueError(f'the weights have {len(blocks)} blocks with {res} ResConvs')
    f = gguf.GGUFWriter(path, 'rife')
    f.add_name(name)
    f.add_description(description)
    f.add_license(license)
    f.add_uint32('rife.version', 1)
    f.add_string('rife.date', date)
    f.add_uint32('rife.unfinished', int(unfinished))
    f.add_uint32('rife.input_channels', tensors['encoder.0.weight'].shape[1])
    f.add_string('rife.output_filter', output_filter)
    lists = {
        'rife.block.scale': scales,
        'rife.block.entry': [tensors[f'block.{k}.entry.0.weight'].shape[0] for k in blocks],
        'rife.block.width': [tensors[f'block.{k}.entry.1.weight'].shape[0] for k in blocks],
        'rife.block.resconvs': res,
        'rife.dilation': [d for block in dilations for d in block],
        'rife.exit.block': exits or [len(blocks) - 1],
    }
    for key, values in lists.items():
        f.add_key_value(key, [int(v) for v in values], gguf.GGUFValueType.ARRAY, gguf.GGUFValueType.UINT32)
    for tensor, v in tensors.items():
        half = v.detach().cpu().half()
        if not half.isfinite().all():
            raise ValueError(f'{tensor} does not fit into fp16')
        f.add_tensor(tensor, np.ascontiguousarray(half.numpy()))
    f.write_header_to_file()
    f.write_kv_data_to_file()
    f.write_tensors_to_file()
    f.close()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('weights', help='flownet.pkl')
    ap.add_argument('out', help='model file')
    ap.add_argument('--name', required=True, help='name and version of the weights')
    ap.add_argument(
        '--scales',
        type=int,
        nargs='+',
        required=True,
        help='of the blocks: 32 16 8 4 1 for lite, 16 8 4 2 1 for the full network',
    )
    ap.add_argument(
        '--dilations', type=int, nargs='+', action='append', help='of the ResConvs of one block; once per block'
    )
    ap.add_argument(
        '--exits', type=int, nargs='+', help='last block of every exit, fastest first; default: only the last block'
    )
    ap.add_argument(
        '--output-filter', choices=('catmull_rom', 'bilinear'), default='catmull_rom', help='bilinear: as the original'
    )
    ap.add_argument('--date', required=True, help='of the weights: 2024-10-20')
    ap.add_argument('--description', default='Weights by the author of RIFE, https://github.com/hzwer/Practical-RIFE')
    ap.add_argument('--license', default='MIT')
    a = ap.parse_args()
    state = torch.load(a.weights, map_location='cpu', weights_only=True)
    about = {'date': a.date, 'description': a.description, 'license': a.license}
    write(a.out, layers(state), a.name, a.scales, a.dilations, a.output_filter, a.exits, **about)


if __name__ == '__main__':
    main()
