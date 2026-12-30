"""Films on a screen with a beat, drawn and given new frames by a real GPU that nobody else is using. No runner of CI can do that; tools/nightly.py does:

RIFE_GPU=<UUID> python app/window_test/screen.py 2560 1440 100 pytest -m screen"""

import json
import os
import time

import pytest
from conftest import GPU, ROOT, run
from test_films import FILMS, make  # noqa: F401
from test_mpv import FFMPEG, Player, eventually, script

pytestmark = [
    pytest.mark.screen,
    pytest.mark.skipif(not (GPU and 'RIFE_SCREEN' in os.environ), reason='needs a screen with a beat and a GPU'),
]
WANTED = {60: 59.94, 100: 50, 120: 59.94, 144: 71.93}
SECONDS = 10


@pytest.mark.parametrize('name', ['film of a disc', '4K, HDR10, smaller screen'])
def test_every_frame_arrives(make, tmp_path, name):  # noqa: F811
    status, film = tmp_path / 'status', tmp_path / 'film.mkv'
    run(FFMPEG, '-v', 'error', '-stream_loop', 60 // FILMS[name].seconds, '-i', make(name), '-c', 'copy', film)
    size = {'Screen_W': 2560, 'Screen_H': 1440} if FILMS[name].seen else {}
    file = script(
        ROOT / 'models/rife-4.25-lite-enhanced-20261223.gguf', tmp_path, {**size, 'Status': str(status)}, 'rifecpp'
    )
    player = Player(film, tmp_path, '--no-config', '--vo=gpu-next', '--gpu-context=x11vk', '--fullscreen', f'--vf=vapoursynth={file}:concurrent-frames=6')  # fmt: skip
    get = lambda name: player.command('get_property', name)
    eventually(lambda: status.exists() and json.loads(status.read_text()).get('new_frames'), 90)
    time.sleep(4)
    rate, wanted = get('display-fps'), WANTED[round(get('display-fps'))]
    names = ('frame-drop-count', 'vo-delayed-frame-count', 'mistimed-frame-count')
    before = [get(n) or 0 for n in names]
    time.sleep(SECONDS)
    dropped, delayed, mistimed = ((get(n) or 0) - b for n, b in zip(names, before, strict=True))
    fps, offset, now = get('estimated-vf-fps'), get('avsync'), json.loads(status.read_text())
    player.command('quit')
    player.process.communicate(timeout=20)
    print(f'{rate:.2f} Hz, {name}: {fps:.2f} frames per second, in {SECONDS} s {dropped} dropped, {delayed} late, {mistimed} at another refresh than meant; sound {1e3 * offset:.0f} ms; {now}')  # fmt: skip
    arrived = dropped + delayed <= 0.01 * SECONDS * wanted and abs(offset) < 0.04 and now['left_out'] == 0
    if not arrived:  # where others keep the processors busy, only a good result says something
        player.needs_a_quiet_machine()
    assert arrived and fps == pytest.approx(wanted, rel=0.01)
