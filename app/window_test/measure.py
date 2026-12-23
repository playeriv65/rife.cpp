"""What a person sees and feels, in numbers: frames that reach the screen, a window that follows the mouse, jumps. For a real screen with nobody at the mouse.

  python measure.py <rife-player> <video>... [--seconds 8] [--only play,drag,jump] [--out <file>]

Prints one line of JSON per result, and adds it to the file. The panel must not play sound: put `mute=yes` into its player/settings/mpv.conf."""

import argparse
import json
import math
import threading
import time

import desktop
from desktop import eventually
from panel import Panel
from pynput import mouse

hand = mouse.Controller()
KEPT = [
    'quality',
    'mean_ms',
    'p95_ms',
    'left_out',
    'frame-mean-ms',
    'frame-p95-ms',
    'mean-ms',
    'p95-ms',
    'p99-ms',
    'max-ms',
    'left-out',
]


def spread(values, digits=1):
    values = sorted(values)
    at = lambda share: round(values[min(len(values) - 1, int(share * len(values)))], digits)
    return {'mean': round(sum(values) / len(values), digits), 'p95': at(0.95), 'p99': at(0.99), 'max': at(1)}


def switch(panel, on):
    """New frames as the panel wants them, or none"""
    panel.command('set_property', 'vf', panel.filters if on else [])
    if on:
        eventually(lambda: panel.new_frames()['state'] == 'working', 60)
    eventually(lambda: False, 2)


def play(panel, seconds):
    rows = []
    for _ in range(seconds + 1):
        rows.append((time.monotonic(), panel['time-pos'], panel['frame-drop-count']))
        time.sleep(1)
    (began, start, dropped), (ended, end, now_dropped) = rows[0], rows[-1]
    fps = panel['estimated-vf-fps']
    worst = min(((b[1] - a[1]) * fps - (b[2] - a[2])) / (b[0] - a[0]) for a, b in zip(rows, rows[1:], strict=False))
    passes = [p['samples'] for p in (panel['vo-passes'] or {}).get('fresh', []) if p['samples']]
    drawn = [sum(sample) / 1e6 for sample in zip(*passes, strict=False)]
    return {
        'speed': round((end - start) / (ended - began), 3),
        'fps': round(fps, 2),
        'shown': round(((end - start) * fps - (now_dropped - dropped)) / (ended - began), 1),
        'shown_worst_second': round(worst, 1),
        'avsync': panel['avsync'],
        'draw_ms': spread(drawn, 2) if drawn else None,
        'size': [panel['video-out-params/w'], panel['video-out-params/h']],
        'screen': panel['display-fps'],
        **{k: v for k, v in panel.new_frames().items() if k in KEPT},
    }


def drag(corner, seconds, speed=600):
    """Pulls the title bar or the lower right corner around in circles. How often the window moves, and how far behind the mouse it is"""
    frame = desktop.frame()
    at = (
        (frame.x + frame.width - 3, frame.y + frame.height - 3)
        if corner
        else (frame.x + frame.width // 2, frame.y + 12)
    )
    hand.position = at
    time.sleep(0.2)
    hand.press(mouse.Button.left)
    seen, running = [], True

    def watch():
        while running:
            f = desktop.frame()
            x, y = hand.position
            edge = (f.width - frame.width, f.height - frame.height) if corner else (f.x - frame.x, f.y - frame.y)
            seen.append((time.perf_counter(), edge, math.dist((x - at[0], y - at[1]), edge)))
            time.sleep(0.001)

    watcher = threading.Thread(target=watch)
    watcher.start()
    radius, began = 90, time.perf_counter()
    while (t := time.perf_counter() - began) < seconds:
        turn = speed * t / radius
        hand.position = at[0] - radius + round(radius * math.cos(turn)), at[1] + round(radius * math.sin(turn))
        time.sleep(0.004)
    running = False
    watcher.join()
    hand.position = at
    time.sleep(0.3)
    hand.release(mouse.Button.left)
    time.sleep(0.5)
    steps = [b[0] for a, b in zip(seen, seen[1:], strict=False) if a[1] != b[1]]
    waits = [1000 * (b - a) for a, b in zip(steps, steps[1:], strict=False)]
    late = [1000 * behind / speed for _, _, behind in seen]
    return {
        'steps_per_second': round(len(steps) / seconds, 1),
        'step_ms': waits and spread(waits),
        'behind_ms': spread(late),
    }


def jump(panel, how, times=6):
    panel.command('seek', 1, 'absolute+keyframes')
    time.sleep(1.5)
    waits, lost = [], []
    for _ in range(times):
        panel.events.clear()
        began = time.perf_counter()
        panel.command('seek', 5, how)
        panel.event('playback-restart')
        waits.append(1000 * (time.perf_counter() - began))
        dropped = panel['frame-drop-count']
        time.sleep(1)
        lost.append(panel['frame-drop-count'] - dropped)
    return {'first_picture_ms': [round(w) for w in waits], 'lost_in_the_next_second': lost}


def measure(program, video, seconds, only, out):
    def tell(what, result):
        line = json.dumps({'video': video.replace('\\', '/').rsplit('/', 1)[-1], 'what': what, **result})
        print(line, flush=True)
        if out:
            with open(out, 'a') as f:
                f.write(line + '\n')

    panel = Panel(program, video)
    try:
        eventually(lambda: panel.new_frames()['state'] == 'working', 60)
        panel.filters = panel['vf']
        desktop.resize(1500, 950)
        time.sleep(4)
        if 'play' in only:
            tell('window', play(panel, seconds))
            panel.command('set_property', 'fullscreen', True)
            time.sleep(4)
            tell('full screen', play(panel, seconds))
            switch(panel, False)
            tell('full screen, no new frames', play(panel, seconds // 2))
            panel.command('set_property', 'fullscreen', False)
            time.sleep(1)
            switch(panel, True)
        if 'drag' in only:
            for state in ('new frames', 'no new frames', 'paused'):
                if state != 'new frames':
                    switch(panel, False)
                panel.command('set_property', 'pause', state == 'paused')
                for corner in (False, True):
                    tell(('size, ' if corner else 'move, ') + state, drag(corner, 3))
            panel.command('set_property', 'pause', False)
            switch(panel, True)
        if 'jump' in only:
            for on in (True, False):
                if not on:
                    switch(panel, False)
                for how in ('relative+keyframes', 'relative+exact'):
                    tell(f'jump, {how}, {"new frames" if on else "no new frames"}', jump(panel, how))
    finally:
        panel.stop()


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('panel')
    parser.add_argument('videos', nargs='+')
    parser.add_argument('--seconds', type=int, default=8)
    parser.add_argument('--only', default='play,drag,jump')
    parser.add_argument('--out')
    args = parser.parse_args()
    for video in args.videos:
        measure(args.panel, video, args.seconds, args.only.split(','), args.out)
