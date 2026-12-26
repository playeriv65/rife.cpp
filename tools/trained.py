"""Makes a model file from weights of the research repository, and refuses to write it unless it computes what that repository's network does.

  python tools/trained.py <run folder> --out models/rife-nightly.gguf --note "scores and weak points"             the run's last EMA, or that of --epoch
  python tools/trained.py weights.pkl --recipe configs/x.toml --name "..." --license MIT --note "..." --out models/rife-x.gguf

A run folder makes an unfinished model with the name nightly-<date>. RIFE_RESEARCH: checkout of the research repository."""

import argparse
import datetime
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

import torch
import torch.nn.functional as F

sys.path.append(str(Path(__file__).resolve().parents[1] / 'tests'))

from convert import checked, layers, write
from reference import ALL_PARTS, Reference

# (most lines of the frame, lines of the network's picture, last block); src/core/levels.h says which of them are worth their time
LEVELS = [
    *((1080, *level) for level in ((360, 3), (480, 3), (720, 3), (720, 4), (0, 4))),
    *((1440, *level) for level in ((480, 3), (720, 3), (1080, 3), (1080, 4), (0, 4))),
    *((0, *level) for level in ((480, 3), (720, 3), (1080, 3), (1080, 4), (0, 4))),
]
BLOCKS = [3, 4]  # the last ones of the levels
TIMES = [0.5, 0.2]
LIMIT = 4e-3  # one step of 8 bits: the file holds fp16 weights, training computes with fp32

# Run by the interpreter of the research repository
TRAINING_NETWORK = """
import sys, torch
from model.infer import TorchRife
from model.recipe import load_recipe
job = torch.load(sys.argv[1])
recipe = job['recipe'] if isinstance(job['recipe'], dict) else load_recipe(job['recipe'])
net = TorchRife(job['state'], recipe, device='cpu')
for slot, picture in enumerate(job['pictures']):
    net.encode(picture.flip(1), slot)  # it computes in BGR
out = []
for t in job['times']:
    net.set_timestep(t)
    out += [net.interpolate(0, 1, block=block).flip(1).clone() for block in job['blocks']]
torch.save({'recipe': recipe, 'frames': out}, sys.argv[2])
"""


def pictures():
    """Two pictures with a motion of (6, -10) pixels, [1, 3, 256, 384], RGB."""
    g = torch.Generator().manual_seed(0)
    big = F.interpolate(torch.rand(1, 3, 40, 60, generator=g), size=(320, 480), mode='bicubic').clamp(0, 1)
    return big[:, :, 32:288, 48:432], big[:, :, 38:294, 38:422]


def training_network(state, recipe):
    """The recipe in full, and the frames that the network of the research repository computes"""
    research = Path(os.environ['RIFE_RESEARCH'])
    with tempfile.TemporaryDirectory() as folder:
        job, out = f'{folder}/job.pt', f'{folder}/out.pt'
        torch.save(
            {
                'state': state,
                'recipe': recipe,
                'blocks': BLOCKS,
                'times': TIMES,
                'pictures': pictures(),
            },
            job,
        )
        subprocess.run([research / '.venv/bin/python', '-c', TRAINING_NETWORK, job, out], cwd=research, check=True)
        result = torch.load(out)
    return result['recipe'], result['frames']


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('source', type=Path)
    ap.add_argument('--out', type=Path, required=True)
    ap.add_argument('--note', required=True)
    ap.add_argument('--epoch', type=int, help='of a run folder; default: the last one')
    ap.add_argument('--recipe', help='of a weights file')
    ap.add_argument('--name', help='of a weights file')
    ap.add_argument('--license', default='Apache-2.0')
    ap.add_argument('--output-filter', choices=('bspline9', 'catmull_rom'), help='default: that of the training')
    ap.add_argument(
        '--reduction-width',
        type=float,
        default=1,
        help="filter of the network's picture, in those of the training, where the frame is larger (docs/model_file.md)",
    )
    ap.add_argument('--int8', help='file with the same network in 8 bit (scripts/int8/export.py there)')
    ap.add_argument('--date', default=datetime.date.today().isoformat())
    a = ap.parse_args()
    run = a.source.is_dir()
    if run:
        weights = sorted(
            a.source.glob(f'ema-archive/**/epoch_{a.epoch:04d}_*.pkl' if a.epoch else 'ema-archive/**/epoch_*.pkl')
        )[-1]
        epoch = int(weights.stem.split('_')[1])
        recipe = json.loads((a.source / 'run_config.json').read_text())['recipe']
        name = 'RIFE nightly'
        note = f'Unfinished network of rife.cpp, still in training; it changes without notice. Epoch {epoch}. {a.note}'
    else:
        weights, recipe, name, note = a.source, str(Path(a.recipe).resolve()), a.name, a.note
    state = {
        k.removeprefix('module.'): v for k, v in torch.load(weights, map_location='cpu', weights_only=True).items()
    }
    recipe, expected = training_network(state, recipe)
    arch = {k: v for k, v in recipe['arch'].items() if k not in ('widths', 'teacher_width')}
    dilations = arch.pop('dilations', None)
    output_filter = arch.pop('output_kernel', 'catmull_rom')
    area_inputs = arch.pop('area_downsample', False)
    if arch.pop('cascade', 'full') != ('level_res' if area_inputs else 'full'):
        raise ValueError('the model file has no field for block inputs at their own resolution without means')
    # these are in the shapes of the weights
    for key in ('depths', 'feature_stride', 'block4_image_stem', 'block4_output_stride'):
        arch.pop(key, None)
    if arch != {'luma_input': True}:
        raise ValueError(f'the model file has no field for {arch}')

    def file(path, output_filter, levels, write=write):
        about = {'date': a.date, 'unfinished': run, 'description': note, 'license': a.license, 'int8': a.int8}
        about |= {'area_inputs': area_inputs, 'reduction_width': a.reduction_width}
        scales = recipe['student_scale']['default']
        write(path, layers(state), name, scales, dilations, output_filter, levels, **about)

    # Compared as it was trained: with the training's filter, the whole picture, without the engine's own parts
    part = a.out.with_suffix('.part')
    file(part, output_filter, [(0, k) for k in BLOCKS])
    ours = Reference(part)
    first, second = pictures()
    made = [ours(first, second, t, level=i, off=ALL_PARTS) for t in TIMES for i in range(len(BLOCKS))]
    worst = max((x - y).abs().max().item() for x, y in zip(made, expected, strict=True))
    part.unlink()
    if worst > LIMIT:
        raise SystemExit(
            f'the file computes another picture than the training network: difference {worst:.4f}, limit {LIMIT}'
        )
    file(a.out, a.output_filter or output_filter, LEVELS, checked)
    print(f'{a.out}: {name}, {weights}, difference to the training network {worst:.5f}')


if __name__ == '__main__':
    main()
