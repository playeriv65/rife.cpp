"""Which colour space and which values the pictures of the app's mpv have for Android: HDR10 and HLG as they are, SDR as without HDR. Patches of known values are
played by the real decoder, with and without new frames; nothing is seen or heard. Takes about four minutes on a phone with Android 14 or later.

  python pixels.py FOLDER MODEL

FOLDER is what build.sh has written, MODEL a file rife-*.gguf. Settings: ADB, ANDROID_SERIAL as for bench/phone.sh; RIFE_FFMPEG, an ffmpeg with libx265."""

import os
import re
import shlex
import subprocess
import sys
from pathlib import Path

import numpy as np

PHONE = '/data/local/tmp/rife_pixels'
WIDTH, HEIGHT, FRAMES, PATCH = 1920, 1080, 48, (240, 160)
# Name: marks of the file, weights of red and blue, bits, data space (android/data_space.h) and format (hardware_buffer.h) of the surface
KINDS = {
    'pq': (('bt2020', 'smpte2084', 'bt2020nc'), (0.2627, 0.0593), 10, 0x9C60000, 43),
    'hlg': (('bt2020', 'arib-std-b67', 'bt2020nc'), (0.2627, 0.0593), 10, 0xA060000, 43),
    'sdr': (('bt709', 'bt709', 'bt709'), (0.2126, 0.0722), 8, 0, 2),
}
MASTERING = 'hdr10=1:repeat-headers=1:master-display=G(13250,34500)B(7500,3000)R(34000,16000)WP(15635,16450)L(10000000,50):max-cll=800,120'


def adb(*command: str, **more) -> subprocess.CompletedProcess:
    return subprocess.run(
        [os.environ.get('ADB') or 'adb', '-s', os.environ['ANDROID_SERIAL'], *command],
        capture_output=True,
        timeout=600,
        **more,
    )


def colours() -> np.ndarray:
    """32 greys and 16 colours, each 0 to 1."""
    return np.concatenate([np.repeat(np.arange(32) / 31, 3).reshape(32, 3), np.random.default_rng(0).random((16, 3))])


def film(kind: str, path: Path) -> np.ndarray:
    """Writes the patches as a film; a bar moves below them. Returns the red, green and blue that they stand for, 0 to 1, after rounding to its codes."""
    (primaries, transfer, matrix), (kr, kb), *_ = KINDS[kind]
    r, g, b = colours().T
    y = kr * r + (1 - kr - kb) * g + kb * b
    codes = np.rint([64 + 876 * y, 512 + 448 * (b - y) / (1 - kb), 512 + 448 * (r - y) / (1 - kr)])
    planes = []
    for c, half in zip(codes, (1, 2, 2), strict=True):
        patches = c.reshape(6, 8).repeat(PATCH[1] // half, 0).repeat(PATCH[0] // half, 1)
        planes.append(
            np.pad(patches, ((0, 120 // half), (0, 0)), constant_values=64 if half == 1 else 512).astype('<u2')
        )
    data = b''
    for n in range(FRAMES):
        planes[0][960:] = 64
        planes[0][960:, 100 + 24 * n : 200 + 24 * n] = 600
        data += b''.join(p.tobytes() for p in planes)
    marks = f'log-level=error:colorprim={primaries}:transfer={transfer}:colormatrix={matrix}:range=limited' + (
        f':{MASTERING}' if kind == 'pq' else ''
    )
    given = ['-f', 'rawvideo', '-pix_fmt', 'yuv420p10le', '-s', f'{WIDTH}x{HEIGHT}', '-r', '24', '-i', '-']
    # Only names the colours; as options of the output they would have ffmpeg convert into them
    named = ['-vf', f'setparams=color_primaries={primaries}:color_trc={transfer}:colorspace={matrix}:range=tv']
    coded = ['-c:v', 'libx265', '-crf', '4', '-preset', 'fast', '-tag:v', 'hvc1', '-x265-params', marks]
    subprocess.run(
        [os.environ.get('RIFE_FFMPEG') or 'ffmpeg', '-v', 'error', '-y', *given, *named, *coded, path],
        input=data,
        check=True,
    )
    y, u, v = (codes[0] - 64) / 876, (codes[1] - 512) / 448 * (1 - kb), (codes[2] - 512) / 448 * (1 - kr)
    return np.clip(np.stack([y + v, y - (kb * u + kr * v) / (1 - kr - kb), y + u], -1), 0, 1)


def shown(kind: str, hdr: str, before: int, model: str = '') -> tuple[set[tuple[int, int]], np.ndarray]:
    """Colour space and format of the surface once the film is there, and the mean of each patch in the frame after `before`."""
    options = {
        'gpu-context': 'android', 'opengl-es': 'yes', 'hwdec': 'mediacodec', 'vd-queue-enable': 'no', 'aid': 'no', 'ao': 'null', 'idle': 'yes',
        'loop-file': 'inf', 'display-fps-override': '60', 'dither': 'fruit', 'log-file': 'mpv.log', 'input-commands': f'loadfile {kind}.mp4',
    }  # fmt: skip
    if model:
        options['vf'] = f'rife:library={PHONE}/librife.so:model={model}:cache={PHONE}/kernels:display=60'
    given = [hdr, WIDTH, HEIGHT, before, 1, 'out.raw', *(x for pair in options.items() for x in pair)]
    where = f'cd {PHONE} && PIXELS_DIR={PHONE} LD_LIBRARY_PATH={PHONE} CLASSPATH={PHONE}/pixels.dex'
    said = adb(
        'shell', f'{where} timeout 90 app_process {PHONE} Pixels {shlex.join(map(str, given))}', text=True
    ).stdout
    if not said.strip().endswith('done'):
        raise SystemExit(f'{kind}, screen with {hdr}: {said}')
    if model and 'output 1920x1080 with' not in adb('shell', f'cat {PHONE}/mpv.log', text=True).stdout:
        raise SystemExit(f'{kind}: the network was not ready in time')
    last = [(int(space, 16), int(form)) for space, form in re.findall(r'data space 0x(\w+), format (\d+)', said)][-1]
    raw = np.frombuffer(adb('exec-out', f'cat {PHONE}/out.raw').stdout, '<u4').reshape(HEIGHT, WIDTH)
    bits = 10 if last[1] == 43 else 8
    picture = np.stack([raw >> bits * i & (1 << bits) - 1 for i in range(3)], -1)
    w, h = PATCH
    return last, picture[: 6 * h].reshape(6, h, 8, w, 3)[:, h // 4 : -h // 4, :, w // 4 : -w // 4].mean((1, 3)).reshape(
        48, 3
    )


def main(folder: Path, model: Path) -> int:
    failed = 0

    def check(what: str, right: bool, more: str) -> None:
        nonlocal failed
        failed += not right
        print('ok    ' if right else 'FAILED', what, more, flush=True)

    wanted = {kind: film(kind, folder / f'{kind}.mp4') for kind in KINDS}
    sent = adb('push', '--sync', '-z', 'zstd', f'{folder}/.', str(model), f'{PHONE}/', text=True)
    if sent.returncode:
        raise SystemExit(sent.stderr)
    try:
        for kind, (_, _, bits, *surface) in KINDS.items():
            for network in ('', f'{PHONE}/{model.name}'):
                last, patches = shown(kind, 'pq+hlg', 1000 if network else 20, network)
                worst = np.abs(patches - wanted[kind] * ((1 << bits) - 1)).max()
                # A new frame may have the next code of 10 bits: coefficients.slang computes in fp16, which moves 6% of them, by one. That is 1.65 here
                name = f'{kind}, {"through the network" if network else "as it is"}'
                check(
                    name,
                    list(last) == surface and worst < (2 if network or bits == 8 else 1),
                    f'data space {last[0]:#x}, format {last[1]}, at most {worst:.2f} codes off',
                )
        (_, on), (_, off) = shown('sdr', 'pq+hlg', 20), shown('sdr', 'no', 20)
        check('sdr is the same on both kinds of screen', bool((on == off).all()), '')
        last, _ = shown('pq', 'no', 20)
        check('pq on a screen without HDR becomes sdr', last == (0, 2), f'data space {last[0]:#x}, format {last[1]}')
    finally:
        adb('shell', f'rm -rf {PHONE}')
    return failed


if __name__ == '__main__':
    sys.exit(main(Path(sys.argv[1]), Path(sys.argv[2])))
