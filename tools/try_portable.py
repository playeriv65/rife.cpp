"""Presses the keys of the trial folder (tools/portable.py) in its player and checks what they do. On Windows, with the folder's own Python, without a window:

player\\python\\python.exe try_portable.py <trial folder> <video that is longer than 30 s>"""

import json
import os
import subprocess
import sys
import time
from pathlib import Path

folder, clip = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
pipe = rf'\\.\pipe\rife-trial-{os.getpid()}'
options = [
    '--vo=null',
    '--ao=null',
    '--force-window=no',
    f'--input-ipc-server={pipe}',
    f'--log-file={folder / "player/data/mpv.log"}',
]
subprocess.run(['cmd', '/c', str(folder / 'play.bat'), *options, str(clip)], check=True)
for _ in range(100):
    time.sleep(0.2)
    try:
        mpv = open(pipe, 'r+b', buffering=0)  # noqa: SIM115
        break
    except OSError:
        pass


def command(*words):
    mpv.write(json.dumps({'command': words}).encode() + b'\n')
    while True:
        line = b''
        while not line.endswith(b'\n'):
            line += mpv.read(1)
        answer = json.loads(line)
        if 'error' in answer:
            return answer.get('data')


def look(what, seconds=4):
    """Waits until frames are shown again, then watches"""
    begin, at = time.monotonic(), command('get_property', 'time-pos')
    while (now := command('get_property', 'time-pos')) is None or now == at:
        time.sleep(0.05)
    waited = time.monotonic() - begin
    dropped = command('get_property', 'frame-drop-count')
    time.sleep(seconds)
    status = folder / 'player/portable_config/rife-status.json'
    seen = {
        'fps': round(command('get_property', 'estimated-vf-fps'), 2),
        'sound against picture': command('get_property', 'avsync'),
        'dropped': command('get_property', 'frame-drop-count') - dropped,
        'started after s': round(waited, 2),
        'status': json.loads(status.read_text()) if status.exists() else None,
    }
    print(what, json.dumps(seen), flush=True)
    return seen


try:
    source = command('get_property', 'container-fps')
    first = look('on', 6)
    assert first['fps'] > 1.5 * source and first['status']
    command('keypress', 'TAB')
    off = look('off')
    assert abs(off['fps'] - source) < 1 and not off['status']
    command('keypress', 'TAB')
    assert look('on again')['fps'] > 1.5 * source
    command('keypress', 'Shift+TAB')
    for key, quality in enumerate(('fastest', 'fast', 'balanced', 'high', 'best'), 1):
        command('keypress', str(key))
        assert look(quality)['status']['frames']
finally:
    command('quit')
