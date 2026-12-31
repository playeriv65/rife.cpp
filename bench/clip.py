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
    ap.add_argument(
        '--cases', type=Path, help='also make the reference pictures for levels and filters in this lab table'
    )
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

        def picture(level, older, time, lines=a.lines, output_filter=None):
            first, second = pieces[:3], pieces[3:]
            if older:
                first, second = second, first
            for p in reference.planes(
                first, second, time, level, lines, bits=bits, shared=True, off=a.off, output_filter=output_filter
            ):
                f.write((p.clamp(0, 1) * (2**bits - 1)).round().cpu().numpy().astype(video.dtype).tobytes())

        for level in range(len(last)):
            picture(level, 0, a.time)
        # The two alternating intervals of 24 and 30 fps at 60 Hz.
        for level, block in enumerate(last):
            for older, times in enumerate(((0.4, 0.8, 0.5), (0.2, 0.6, 0.5))):
                for time in times:
                    if not older and time == a.time:
                        continue
                    f.write(f'output {a.lines} {block} {older} {time} -\n'.encode())
                    picture(level, older, time)

        if a.cases:
            made = {(a.lines, block, '-') for block in last if a.time == 0.5}
            for row in a.cases.read_text().splitlines():
                args = row.split('|')[-1].split()
                if Path(a.out).name not in args or '--end-to-end' not in args:
                    continue
                lines, blocks = map(int, args[args.index('--level') + 1].split('-'))
                name = args[args.index('--filter') + 1] if '--filter' in args else '-'
                key = lines, blocks - 1, name
                if key in made:
                    continue
                made.add(key)
                reference.levels = [(0, blocks - 1)]
                f.write(f'output {lines} {blocks - 1} 0 0.5 {name}\n'.encode())
                picture(0, 0, 0.5, lines, None if name == '-' else name)


if __name__ == '__main__':
    main()
