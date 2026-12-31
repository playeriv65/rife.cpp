"""Makes a model file for rife.cpp from the weights of RIFE 4.25 lite, or of a network of the same family.

  python tools/convert.py train_log/flownet.pkl rife-4.25-lite.gguf --name "RIFE 4.25 lite" --date 2024-10-20 --scales 32 16 8 4 1

The file holds the network's convolutions in fp16; the factor `beta` of the ResConvs is multiplied into filter and bias (docs/model_file.md).

A network that sees RGB keeps its weights and makes the pictures of the original. With --luma they are folded: the filters of the three colours are added up. Such a network is
faster and runs on every engine; grey pictures give the same result as before, colours another one."""

import argparse
import re
import tempfile
from pathlib import Path

import gguf
import numpy as np
import torch


def luma(filters, pictures):
    """Filters [out, in, 3, 3] whose first inputs are `pictures` RGB pictures -> the same with one input per picture."""
    n = 3 * pictures
    return torch.cat((filters[:, :n].unflatten(1, (pictures, 3)).sum(2), filters[:, n:]), 1)


def layers(state, fold=False):
    """The state dict of `flownet.pkl` -> {name in the model file: tensor}, without the parts that only training uses. `fold`: a network for RGB into one for luma"""
    state = {k.removeprefix('module.'): v.float() for k, v in state.items()}
    out = {}
    for key, v in state.items():
        block, layer, kind = re.fullmatch(r'(encode|block\d+|teacher|caltime)\.(.+)\.(weight|bias|beta)', key).groups()
        if block in ('teacher', 'caltime') or kind == 'beta':
            continue
        if block == 'encode':
            name = 'encoder.' + layer.removeprefix('cnn')
        elif m := re.fullmatch(r'conv0\.(\d)\.(0|images)', layer):
            name = f'block.{block[5:]}.entry.{m[1]}'
        elif layer == 'conv0.0.maps':
            name = f'block.{block[5:]}.maps'
        elif m := re.fullmatch(r'convblock\.(\d+)\.conv', layer):
            name = f'block.{block[5:]}.res.{m[1]}'
            beta = state[f'{block}.convblock.{m[1]}.beta'].flatten()  # leaky_relu(conv(x) * beta + x)
            v = v * beta.view(-1, 1, 1, 1) if kind == 'weight' else v * beta
        elif layer == 'lastconv.0':
            name = f'block.{block[5:]}.last'
        else:
            raise ValueError(f'unknown layer {key}')
        out[f'{name}.{kind}'] = v
    if fold and out['encoder.0.weight'].shape[1] == 3:
        for name in out:
            if name == 'encoder.0.weight' or name.endswith('entry.0.weight'):
                out[name] = luma(out[name], 1 if name.startswith('encoder') else 2)
    return out


def write(
    path,
    tensors,
    name,
    scales,
    dilations=None,
    output_filter='catmull_rom',
    levels=None,
    *,
    date,
    description,
    license,
    unfinished=False,
    check=None,
    check_parts=7,
    check_stages=None,
    check_levels=None,
    int8=None,
    area_inputs=False,
    reduction_width=1,
):
    """`dilations`: a list per block, default 1 everywhere. `levels`: (lines, last block) of every
    speed, fastest first, or (most lines of the frame, lines, last block) for models with speeds of their own for every size of frames;
    default only the whole network. `date`: of the weights,
    2026-12-22. `check`: the numbers that a GPU is checked with (`checked`), computed with
    the parts `check_parts` of the engine (rife_part), and `check_stages` those of the maps on the way to it. `int8`: file with the tensors of the same network in 8 bit
    (scripts/int8/export.py of the research repository). `area_inputs`: the blocks were trained on means of pictures and features over the pixels of their
    grids; the weights do not show it. `reduction_width`: the filter that makes the network's picture from a larger frame is so many times as wide as usual."""
    blocks = range(1 + max(int(n.split('.')[1]) for n in tensors if n.startswith('block.')))
    kernel = lambda n: tensors[n + '.weight'].shape[-1]  # the transposed layers have 4, those that take their place 3
    res = [sum(re.fullmatch(rf'block\.{k}\.res\.\d+\.weight', n) is not None for n in tensors) for k in blocks]
    dilations = dilations or [[1] * n for n in res]
    levels = [v if len(v) == 3 else (0, *v) for v in levels or [(0, len(blocks) - 1)]]
    if len(scales) != len(blocks) or [len(d) for d in dilations] != res:
        raise ValueError(f'the weights have {len(blocks)} blocks with {res} ResConvs')
    f = gguf.GGUFWriter(path, 'rife')
    f.add_name(name)
    f.add_description(description)
    f.add_license(license)
    f.add_uint32('rife.version', 2 if area_inputs else 1)  # programs that do not know this would compute wrong pictures
    f.add_string('rife.date', date)
    f.add_uint32('rife.unfinished', int(unfinished))
    if tensors['encoder.0.weight'].shape[1] == 3:
        f.add_string('rife.input', 'rgb')
    f.add_string('rife.output_filter', output_filter)
    f.add_uint32('rife.feature_stride', 1 if kernel('encoder.3') == 4 else 2)
    if area_inputs:
        f.add_uint32('rife.area_inputs', 1)
    if reduction_width != 1:
        f.add_float32('rife.reduction_width', reduction_width)
    lists = {
        'rife.block.scale': scales,
        'rife.block.entry': [tensors[f'block.{k}.entry.0.weight'].shape[0] for k in blocks],
        'rife.block.width': [tensors[f'block.{k}.entry.1.weight'].shape[0] for k in blocks],
        'rife.block.resconvs': res,
        'rife.block.image_stem': [f'block.{k}.maps.weight' in tensors for k in blocks],
        'rife.block.output_stride': [1 if kernel(f'block.{k}.last') == 4 else 4 for k in blocks],
        'rife.dilation': [d for block in dilations for d in block],
        **{
            f'rife.level.{key}': list(v)
            for key, v in zip(('frame', 'lines', 'block'), zip(*levels, strict=True), strict=True)
        },
    }
    if check is not None:
        lists['rife.check'] = check
        f.add_uint32('rife.check_parts', check_parts)
    if check_levels is not None:
        lists['rife.check_levels'] = check_levels
    if check_stages is not None:
        lists['rife.check_stages'] = check_stages
    for key, values in lists.items():
        f.add_key_value(key, [int(v) for v in values], gguf.GGUFValueType.ARRAY, gguf.GGUFValueType.UINT32)
    for tensor, v in tensors.items():
        half = v.detach().cpu().half()
        if not half.isfinite().all():
            raise ValueError(f'{tensor} does not fit into fp16')
        f.add_tensor(tensor, np.ascontiguousarray(half.numpy()))
    if int8:
        f.add_uint32('rife.int8', 1)
        for t in gguf.GGUFReader(int8).tensors:
            f.add_tensor('int8.' + t.name, t.data.reshape(t.shape.tolist()[::-1]))
    f.write_header_to_file()
    f.write_kv_data_to_file()
    f.write_tensors_to_file()
    f.close()


def checked(path, *args, **options):
    """`write`, with the picture that a GPU has to compute (check.py)"""
    from check import values

    with tempfile.TemporaryDirectory() as folder:
        plain = Path(folder) / 'model.gguf'
        write(plain, *args, **options)
        write(path, *args, **options, **values(plain))


def level_of(name):
    """(lines, index of the last block) of "720-5"; "full": 0 lines"""
    if old := re.fullmatch(r'(all|\d+)/(\d+)', name):
        new = f'{"full" if old[1] == "all" else old[1]}-{int(old[2]) + 1}'
        raise argparse.ArgumentTypeError(f'{name} is now written {new}')
    if not (parts := re.fullmatch(r'(full|\d+)-([1-9]\d*)', name)):
        raise argparse.ArgumentTypeError(f'{name} is no level such as 720-5 or full-5')
    return 0 if parts[1] == 'full' else int(parts[1]), int(parts[2]) - 1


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
        '--levels',
        nargs='+',
        type=level_of,
        help='lines-blocks of every speed, fastest first, for example 480-4 full-5; full: the whole picture',
    )
    ap.add_argument(
        '--output-filter',
        choices=('catmull_rom', 'bspline9', 'bilinear'),
        default='catmull_rom',
        help='bilinear: as the original',
    )
    ap.add_argument('--luma', action='store_true', help='fold a network that sees RGB into one that sees luma')
    ap.add_argument('--int8', help='file with the same network in 8 bit')
    ap.add_argument('--date', required=True, help='of the weights: 2024-10-20')
    ap.add_argument('--description', default='Weights by the author of RIFE, https://github.com/hzwer/Practical-RIFE')
    ap.add_argument('--license', default='MIT')
    a = ap.parse_args()
    state = torch.load(a.weights, map_location='cpu', weights_only=True)
    about = {'date': a.date, 'description': a.description, 'license': a.license, 'int8': a.int8}
    tensors = layers(state, a.luma)
    checked(a.out, tensors, a.name, a.scales, a.dilations, a.output_filter, a.levels, **about)
    colours = tensors['encoder.0.weight'].shape[1] == 3
    print(f'{a.out}: the network sees', 'RGB, as the weights' if colours else 'luma' + ', folded from RGB' * a.luma)


if __name__ == '__main__':
    main()
