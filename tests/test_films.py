"""Films of every kind that people have, seconds long and made here, in a real mpv with the script for mpv-lazy: does it open, does the status say the right thing,
has every frame its time, and does it go on after a jump, after a pause and with the next film? The stand-in computes the new frames, or with RIFE_GPU the real engine."""

import json
import shutil
import subprocess
import time
from dataclasses import dataclass, field
from fractions import Fraction

import numpy as np
import pytest
from conftest import GPU, ROOT, run
from test_mpv import FFMPEG, Player, pytestmark, script, times  # noqa: F401

NTSC = Fraction(1000, 1001)
HDR10 = ('-c:v', 'libx265', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p10le', '-x265-params',
         'log-level=error:hdr10=1:repeat-headers=1:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:max-cll=1000,400:'
         'master-display=G(13250,34500)B(7500,3000)R(34000,16000)WP(15635,16450)L(10000000,1)')  # fmt: skip
VP9 = ('-c:v', 'libvpx-vp9', '-deadline', 'realtime', '-cpu-used', 8, '-pix_fmt', 'yuv420p')


@dataclass
class Film:
    fps: Fraction
    screen: float  # refresh rate
    wanted: Fraction  # frames per second that are seen; the film's own where nothing is to do
    size: tuple = (1280, 720)
    seen: tuple = None  # the size of what comes out, if it is another one
    options: dict = field(default_factory=dict)  # of the script
    code: tuple = ('-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p')
    frames: int = 0  # else some seconds
    sound: bool = True
    subtitles: bool = False
    varying: bool = False

    @property
    def seconds(self):
        return 6 if self.size[0] < 3840 else 2

    @property
    def new_frames(self):
        return self.wanted != self.fps


FILMS = {
    'film of a disc': Film(24 * NTSC, 60, 60 * NTSC),
    'film of a cinema': Film(Fraction(24), 100, Fraction(50)),
    'television of Europe': Film(Fraction(25), 144, Fraction(72)),
    'television of America': Film(30 * NTSC, 120, 60 * NTSC),
    'telephone': Film(Fraction(30), 60, Fraction(60)),
    'sport of Europe': Film(Fraction(50), 60, Fraction(60)),
    'sport of America': Film(60 * NTSC, 60, 60 * NTSC),
    'game': Film(Fraction(60), 60, Fraction(60)),
    'screen without a rate': Film(Fraction(24), 0, Fraction(60)),
    'varying rate': Film(Fraction(24), 60, Fraction(60), varying=True),
    '1080p, 10 bit': Film(24 * NTSC, 60, 60 * NTSC, (1920, 1080), code=('-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p10le')),
    '4K, HDR10, smaller screen': Film(24 * NTSC, 100, Fraction(50), (3840, 2076), (2560, 1384), {'Screen_W': 2560, 'Screen_H': 1440}, HDR10),
    '4K': Film(Fraction(24), 60, Fraction(60), (3840, 2160)),
    # mpv leaves out the last row and column for VapourSynth, whose pictures have whole samples of colour
    'odd size': Film(Fraction(24), 60, Fraction(60), (853, 479), (852, 478), code=VP9),
    'upright': Film(Fraction(30), 60, Fraction(60), (608, 1080)),
    'no sound, subtitles': Film(Fraction(24), 60, Fraction(60), (640, 360), sound=False, subtitles=True),
    'one frame': Film(Fraction(24), 60, Fraction(60), (640, 360), frames=1),
    'two frames': Film(Fraction(24), 60, Fraction(60), (640, 360), frames=2),
    'half a second': Film(Fraction(24), 60, Fraction(60), (640, 360), frames=12),
}  # fmt: skip


@pytest.fixture(scope='module')
def make(tmp_path_factory):
    folder = tmp_path_factory.mktemp('films')

    def film(name):
        """As a file; the pictures move all the time"""
        path, f = folder / f'{name}.mkv', FILMS[name]
        if path.exists():
            return path
        w, h = f.size
        # Every fifth of 30 frames is left out: 24 per second at uneven times, as phones record them
        source = f'testsrc2=size={w}x{h}:rate=' + ("30,select='mod(n,5)'" if f.varying else f'{f.fps}')
        length = ('-frames:v', f.frames) if f.frames else ('-t', f.seconds)
        sound = ('-f', 'lavfi', '-i', 'sine') if f.sound else ()
        run(FFMPEG, '-v', 'error', '-f', 'lavfi', '-i', source, *sound, *length, *(('-shortest',) if f.sound else ()), '-fps_mode', 'vfr', *f.code, '-g', 48, path)  # fmt: skip
        if f.subtitles:
            text, with_text = folder / 'text.srt', folder / 'with_text.mkv'
            text.write_text('1\n00:00:00,500 --> 00:00:02,000\nHello\n\n2\n00:00:03,000 --> 00:00:05,000\nGood bye\n')
            run(FFMPEG, '-v', 'error', '-i', path, '-i', text, '-c', 'copy', '-c:s', 'srt', with_text)
            shutil.move(with_text, path)
        return path

    return film


def filter_with(small_model, folder, options):
    if GPU:
        return script(ROOT / 'models/rife-4.25.lite-exits.gguf', folder, options, 'rifecpp')
    return script(small_model, folder, options)


@pytest.mark.parametrize('name', FILMS)
def test_every_frame_has_its_time(make, small_model, tmp_path, name):
    film, file = FILMS[name], make(name)
    source = times(file)
    options = {'Display': film.screen, **film.options}
    made = times(file, f'--vf=vapoursynth={filter_with(small_model, tmp_path, options)}')
    if film.new_frames:
        wanted = np.arange(int(source[-1] * film.wanted + 1e-6) + 1) / float(film.wanted)
        assert len(made) - len(wanted) in (0, 1)  # the last frame of the film may be shown once more
        made = made[: len(wanted)]
    else:
        wanted = source
    assert made == pytest.approx(wanted, abs=1.1e-3)


def eventually(value, seconds=90 if GPU else 20):  # a GPU that others use opens the network slowly
    """The first true value, or a failure that says what came instead"""
    end = time.monotonic() + seconds
    while not (v := value()):
        assert time.monotonic() < end, 'nothing happens'
        time.sleep(0.05)
    return v


@pytest.mark.parametrize('name', FILMS)
def test_an_evening(make, small_model, tmp_path, name):
    """Opens, jumps, pauses for 5 seconds, plays to the end, and the next film follows"""
    film, status = FILMS[name], tmp_path / 'status'
    after = (
        'sport of America' if film.new_frames else 'film of a disc'
    )  # one film needs new frames, the other one does not
    file = filter_with(small_model, tmp_path, {**film.options, 'Status': str(status)})
    player = Player(
        make(after),
        tmp_path,
        '--no-config',
        f'--vf=vapoursynth={file}:concurrent-frames=6',
        '--display-fps-override=60',
        *(() if film.frames else ('--loop-file=inf',)),  # a film does not wait for the first new frames
        make(name),
    )
    get = lambda name: player.command('get_property', name)

    def says(new_frames):
        text = status.read_text() if status.exists() else '{}'
        return json.loads(text).get('new_frames') is new_frames

    def goes_on():
        """The picture moves"""
        before = eventually(lambda: get('time-pos') is not None and (get('time-pos'),))[0]
        eventually(lambda: (get('time-pos') or 0) > before + 0.2)

    if not film.frames:
        eventually(lambda: says(film.new_frames))
        player.command('set_property', 'loop-file', 'no')
        goes_on()
        shown = get('video-out-params')
        assert (shown['w'], shown['h']) == (film.seen or film.size)
        for how in ('exact', 'keyframes'):
            player.command('seek', 1, 'absolute', how)
            goes_on()
        player.command('set_property', 'pause', True)
        time.sleep(5)
        player.command('set_property', 'pause', False)
        goes_on()
        player.command('seek', 95, 'absolute-percent')
    eventually(lambda: get('playlist-pos') == 1)
    player.command('set_property', 'loop-file', 'inf')
    eventually(lambda: says(FILMS[after].new_frames))
    goes_on()
    player.command('quit')
    try:
        output = player.process.communicate(timeout=10)[0]
    except subprocess.TimeoutExpired:
        player.process.kill()
        raise
    assert player.process.returncode == 0 and 'error' not in output.lower(), output
