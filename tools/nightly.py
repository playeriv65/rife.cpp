"""Makes the model `nightly` from a training run of the research repository, and refuses to write it unless it computes what that repository's network does.

  python tools/nightly.py <run folder> --note "scores and known weak points" [--epoch 100] [--out rife-nightly.gguf]

RIFE_RESEARCH: checkout of the research repository."""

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

from convert import layers, write
from reference import Reference

LIMIT = 4e-3  # one step of 8 bits: the file holds fp16 weights, training computes with fp32


def pictures():
    """Two pictures with a motion of (6, -10) pixels, [1, 3, 256, 384], RGB."""
    g = torch.Generator().manual_seed(0)
    big = F.interpolate(torch.rand(1, 3, 40, 60, generator=g), size=(320, 480), mode='bicubic').clamp(0, 1)
    return big[:, :, 32:288, 48:432], big[:, :, 38:294, 38:422]


# Run by the interpreter of the research repository
TRAINING_NETWORK = """
import json, sys, torch
from model.infer import TorchRife
job = torch.load(sys.argv[1])
net = TorchRife(job['state'], job['recipe'], device='cpu')
for slot, picture in enumerate(job['pictures']):
    net.encode(picture.flip(1), slot)  # it computes in BGR
out = []
for t in job['times']:
    net.set_timestep(t)
    out += [net.interpolate(0, 1, block=block).flip(1).clone() for block in job['exits']]
torch.save(out, sys.argv[2])
"""


def difference(path, state, recipe, exits):
    """Largest difference to the training network over all exits and two times."""
    research, times = Path(os.environ['RIFE_RESEARCH']), (0.5, 0.2)
    a, b = pictures()
    with tempfile.TemporaryDirectory() as folder:
        job, out = f'{folder}/job.pt', f'{folder}/out.pt'
        torch.save({'state': state, 'recipe': recipe, 'exits': exits, 'times': times, 'pictures': (a, b)}, job)
        subprocess.run([research / '.venv/bin/python', '-c', TRAINING_NETWORK, job, out], cwd=research, check=True)
        expected = torch.load(out)
    ours = Reference(path)
    made = [ours(a, b, t, exit=i) for t in times for i in range(len(exits))]
    return max((x - y).abs().max().item() for x, y in zip(made, expected, strict=True))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('run', type=Path)
    ap.add_argument('--note', required=True)
    ap.add_argument('--epoch', type=int, help='default: the last one')
    ap.add_argument('--out', type=Path, default='rife-nightly.gguf')
    ap.add_argument('--date', default=datetime.date.today().isoformat())
    a = ap.parse_args()
    weights = sorted(
        a.run.glob(f'ema-archive/**/epoch_{a.epoch or 0:04d}_*.pkl' if a.epoch else 'ema-archive/**/epoch_*.pkl')
    )[-1]
    epoch, step = (int(n) for n in weights.stem.split('_')[1::2])
    recipe = json.loads((a.run / 'run_config.json').read_text())['recipe']
    arch = {k: v for k, v in recipe['arch'].items() if k not in ('widths', 'teacher_width')}
    dilations = arch.pop('dilations', None)
    if arch != {'luma_input': True}:
        raise ValueError(f'the model file has no field for {arch}')
    state = {
        k.removeprefix('module.'): v for k, v in torch.load(weights, map_location='cpu', weights_only=True).items()
    }

    exits = [2, 3, 4]
    about = f'Unfinished network of rife.cpp, still in training; it changes without notice. Run {a.run.name}, epoch {epoch}, step {step}. {a.note}'
    part = a.out.with_suffix('.part')
    scales = recipe['student_scale']['default']
    name = f'nightly-{a.date.replace("-", "")}'
    write(
        part,
        layers(state),
        name,
        scales,
        dilations,
        exits=exits,
        date=a.date,
        unfinished=True,
        description=about,
        license='Apache-2.0',
    )
    worst = difference(part, state, recipe, exits)
    if worst > LIMIT:
        part.unlink()
        raise SystemExit(
            f'the file computes another picture than the training network: difference {worst:.4f}, limit {LIMIT}'
        )
    part.replace(a.out)
    print(f'{a.out}: {name}, {weights}, difference to the training network {worst:.5f}')


if __name__ == '__main__':
    main()
