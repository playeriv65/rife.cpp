"""How well rife_compare tells cuts and repeated frames, on real video.

  python tools/check_cuts.py build/librife_stub_shared.so --clips <shards> --moving <folder of frame folders> [--drawn <folder of frame folders>]

--clips: tar files of https://huggingface.co/datasets/it-just-works/shot-boundary-detection (test split); a clip labelled C has a cut between its frames 30 and 31, E has
none. Generated clips are left out. --moving: consecutive frames of one scene each, for example DAVIS. --drawn: animation. Needs ffmpeg (RIFE_FFMPEG or PATH)."""

import argparse
import collections
import json
import os
import re
import subprocess
import sys
import tarfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np

sys.path.append(str(Path(__file__).resolve().parents[1] / 'python'))

from rife.library import Library, Video, frame

FFMPEG = os.environ.get('RIFE_FFMPEG', 'ffmpeg')


def decode(options, data=None):
    """Luma of all frames, [n, h, w]"""
    r = subprocess.run(
        [
            FFMPEG,
            '-hide_banner',
            '-threads',
            '1',
            *options,
            '-fps_mode',
            'passthrough',
            '-pix_fmt',
            'yuv420p',
            '-f',
            'rawvideo',
            '-',
        ],
        input=data,
        capture_output=True,
        check=False,
    )
    size = re.findall(rb'Video: rawvideo.*? (\d{2,5})x(\d{2,5})', r.stderr)
    if not size:
        return None
    w, h = map(int, size[-1])
    return np.frombuffer(r.stdout, np.uint8).reshape(-1, h * 3 // 2, w)[:, :h]


def compare(library, a, b):
    c = library.compare(Video(a.shape[1], a.shape[0], 8, 1, 1), frame(a), frame(b))
    return c.cut, c.brightest


def labelled(shards):
    for shard in shards:
        with tarfile.open(shard) as t:
            files = collections.defaultdict(dict)
            for m in t:
                stem, end = m.name.split('.')
                files[stem][end] = t.extractfile(m).read()
        for f in files.values():
            about = json.loads(f['json'])
            if about['label'] in 'CE' and 'synthetic' not in about['origin']:
                yield about, f['mp4']


def pairs(folder, frames, folders=600):
    """Consecutive pictures from every folder of pictures of one size"""

    def read(d):
        end = next(p.suffix for p in sorted(d.iterdir()) if p.suffix in ('.jpg', '.png'))
        y = decode(['-pattern_type', 'glob', '-i', f'{d}/*{end}', '-frames:v', str(frames)])
        return [] if y is None else list(zip(y, y[1:], strict=False))

    with ThreadPoolExecutor(16) as pool:
        return [
            p for found in pool.map(read, sorted(p for p in folder.iterdir() if p.is_dir())[:folders]) for p in found
        ]


def share(values, limit):
    values = np.asarray(values)
    return f'{100 * (values > limit).mean():5.1f}% of {len(values)}'


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('library')
    ap.add_argument('--clips', nargs='*', default=[])
    ap.add_argument('--moving', type=Path)
    ap.add_argument('--drawn', type=Path)
    a = ap.parse_args()
    library = Library(a.library)

    def cut_of(clip):
        about, data = clip
        y = decode(['-i', 'pipe:0', '-vf', r'select=between(n\,29\,30)'], data)
        if y is None or len(y) != 2:
            return None
        kind = (
            'cut'
            if about['label'] == 'C'
            else 'none, calm (Pexels)'
            if 'pexels' in about['origin']
            else 'none, web video'
        )
        return kind, compare(library, y[0], y[1])[0]

    scores = collections.defaultdict(list)
    with ThreadPoolExecutor(16) as pool:
        for found in pool.map(cut_of, labelled(a.clips)):
            if found:
                scores[found[0]].append(found[1])
    if a.moving:
        scores['none, moving'] = [compare(library, x, y)[0] for x, y in pairs(a.moving, 13)]
    drawn = pairs(a.drawn, 3) if a.drawn else []
    if drawn:
        scores['none, animation'] = [compare(library, x, y)[0] for x, y in drawn]
    for limit in (0.5, 0.6, 0.7, 0.8, 0.9):
        print(f'cut > {limit}: ' + ', '.join(f'{kind} {share(v, limit)}' for kind, v in scores.items()))
    if drawn:
        print(
            'different pictures, brightest:',
            np.percentile([compare(library, x, y)[1] for x, y in drawn], (1, 5, 10, 50)).round(2),
        )

    y = np.random.default_rng(0).integers(0, 255, (1080, 1920), np.uint8)
    begin = time.perf_counter()
    for _ in range(100):
        compare(library, y, y)
    print(f'{(time.perf_counter() - begin) * 10:.2f} ms per comparison at 1080p')


if __name__ == '__main__':
    main()
