"""Writes a clip for bench: two frames and what the network computes between them in PyTorch with fp32.

python bench/clip.py models/rife-4.25-lite-enhanced-20261223.gguf video.mp4 --size 1920x1080 --out clip.bin
"""

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

import numpy as np
import torch

ROOT = Path(__file__).resolve().parents[1]
sys.path += [str(ROOT / 'tests'), str(ROOT / 'python')]
from reference import Reference  # noqa: E402
from rife.library import Video  # noqa: E402

FORMATS = {'yuv420p': (8, 1, 1), 'yuv420p10le': (10, 1, 1), 'yuv444p': (8, 0, 0)}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    ap.add_argument('model')
    ap.add_argument('input', help='anything that ffmpeg reads; a pattern like frames/%%05d.jpg too')
    ap.add_argument('--size', default='1920x1080')
    ap.add_argument('--format', choices=FORMATS, default='yuv420p')
    ap.add_argument('--start', default='0', help='seconds')
    ap.add_argument('--step', type=int, default=1, help='frames from the first to the second one')
    ap.add_argument('--lines', type=int, default=0, help="of the network's picture; 0: those of the frames")
    ap.add_argument('--time', type=float, default=0.5)
    ap.add_argument(
        '--blocks', type=int, nargs='+', default=[5, 4], help='how many blocks run, an expected frame for each'
    )
    ap.add_argument('--off', type=int, default=0, help='sum of the parts of the engine (rife_part) that are left out')
    ap.add_argument('--device', default='cpu', help='where PyTorch runs')
    ap.add_argument('--out', required=True)
    a = ap.parse_args()
    w, h = map(int, a.size.split('x'))
    bits, sx, sy = FORMATS[a.format]
    video = Video(w, h, bits, sx, sy, 0)
    ffmpeg = os.environ.get('RIFE_FFMPEG') or shutil.which('ffmpeg') or sys.exit('ffmpeg is missing')
    filters = f"select='not(mod(n,{a.step}))',scale={w}:{h}:out_color_matrix=bt709:out_range=tv"
    raw = subprocess.run(
        [ffmpeg, '-v', 'error', '-ss', a.start, '-i', a.input, '-vf', filters, '-frames:v', '2',
         '-fps_mode', 'passthrough', '-pix_fmt', a.format, '-f', 'rawvideo', '-'],
        check=True, capture_output=True,
    ).stdout  # fmt: skip
    planes = np.frombuffer(raw, video.dtype)
    ends = np.cumsum([r * c for r, c in video.shapes()] * 2)
    if len(planes) != ends[-1]:
        sys.exit(f'{a.input} has no two frames there')
    pieces = [
        torch.from_numpy(p.astype(np.float32) / (2**bits - 1)).view(s).to(a.device)
        for p, s in zip(np.split(planes, ends[:-1]), video.shapes() * 2, strict=True)
    ]
    reference = Reference(a.model, a.device)
    last = [n - 1 for n in a.blocks]  # the clip and the reference count blocks from 0
    reference.levels = [(0, k) for k in last]
    head = 'clip', w, h, bits, sx, sy, 0, a.lines, a.time, *last, *(('off', a.off) if a.off else ())
    with open(a.out, 'wb') as f:
        f.write((' '.join(map(str, head)) + '\n').encode())
        f.write(raw)
        for level in range(len(a.blocks)):
            for p in reference.planes(
                pieces[:3], pieces[3:], a.time, level, a.lines, bits=bits, shared=True, off=a.off
            ):
                f.write((p.clamp(0, 1) * (2**bits - 1)).round().cpu().numpy().astype(video.dtype).tobytes())


if __name__ == '__main__':
    main()
