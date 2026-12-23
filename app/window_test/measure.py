"""What a person sees and feels, in numbers: frames that reach the screen, a window that follows the mouse, jumps. For a real screen with nobody at the mouse.

  python measure.py <rife-player> <video>... [--seconds 24] [--only play,drag,jump] [--rate <of the screen to use>] [--out <file>]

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


class Beat:
    """How long the desktop itself takes from picture to picture meanwhile; only on Windows"""

    def __enter__(self):
        self.times, self.running = [], hasattr(desktop, 'beat')
        self.thread = threading.Thread(target=self._watch)
        self.thread.start()
        return self

    def _watch(self):
        while self.running:
            desktop.beat()
            self.times.append(time.perf_counter())

    def __exit__(self, *_):
        self.running = False
        self.thread.join()

    def spread(self):
        waits = [1000 * (b - a) for a, b in zip(self.times, self.times[1:], strict=False)]
        return {'desktop_ms': spread(waits)} if waits else {}


def play(panel, seconds):
    rows, apart = [], []
    left_out = int(panel.new_frames().get('left-out', 0))
    with Beat() as beat:
        for _ in range(seconds + 1):
            rows.append((time.monotonic(), panel['time-pos'], panel['frame-drop-count']))
            for _ in range(4):
                time.sleep(0.25)
                apart.append(1000 * abs(panel['avsync'] or 0))
    (began, start, dropped), (ended, end, now_dropped) = rows[0], rows[-1]
    said = panel.new_frames()
    fps = float(said.get('fps') or 0) or panel['estimated-vf-fps']
    lost = [b[2] - a[2] for a, b in zip(rows, rows[1:], strict=False)]
    passes = [p['samples'] for p in (panel['vo-passes'] or {}).get('fresh', []) if p['samples']]
    drawn = [sum(sample) / 1e6 for sample in zip(*passes, strict=False)]
    minutes = (ended - began) / 60
    return {
        'speed': round((end - start) / (ended - began), 3),
        'fps': round(fps, 2),
        'dropped_per_minute': round((now_dropped - dropped) / minutes, 1),
        'left_out_per_minute': round((int(said.get('left-out', 0)) - left_out) / minutes, 1),
        'dropped_in_a_second': spread(lost),
        'avsync_ms': spread(apart),
        'draw_ms': spread(drawn, 2) if drawn else None,
        'size': [panel['video-out-params/w'], panel['video-out-params/h']],
        'screen': panel['display-fps'],
        **beat.spread(),
        **{k: v for k, v in said.items() if k in KEPT},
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
    if hasattr(desktop, 'is_ours') and not desktop.is_ours(at):
        raise RuntimeError('another window is in front')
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
    try:
        with Beat() as beat:
            while (t := time.perf_counter() - began) < seconds:
                turn = speed * t / radius
                hand.position = at[0] - radius + round(radius * math.cos(turn)), at[1] + round(radius * math.sin(turn))
                time.sleep(0.004)
        running = False
        watcher.join()
        hand.position = at
        time.sleep(0.3)
    finally:
        running = False
        hand.release(mouse.Button.left)
    time.sleep(0.5)
    steps = [b[0] for a, b in zip(seen, seen[1:], strict=False) if a[1] != b[1]]
    waits = [1000 * (b - a) for a, b in zip(steps, steps[1:], strict=False)]
    late = [1000 * behind / speed for _, _, behind in seen]
    return {
        'steps_per_second': round(len(steps) / seconds, 1),
        'step_ms': waits and spread(waits),
        'behind_ms': spread(late),
        **beat.spread(),
    }


def jump(panel, how, times=8):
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
    return {'times': times, 'first_picture_ms': spread(waits), 'lost_in_the_next_second': spread(lost)}


def in_the_way():
    """A game or a film of somebody who uses the computer"""
    if not hasattr(desktop, 'foreground'):
        return None
    name, box = desktop.foreground()
    full = any(box == screen for screen, _ in desktop.screens())
    return name if full and name not in ('Progman', 'WorkerW') else None


def measure(program, video, seconds, only, rate, out):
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
        if rate:
            screen = next(box for box, times in desktop.screens() if abs(times - rate) <= 1)
            desktop.place(desktop.Box(screen.x + 200, screen.y + 100, 1500, 950))
        time.sleep(4)
        if 'play' in only:
            tell('window', play(panel, seconds // 3))
            panel.command('set_property', 'fullscreen', True)
            time.sleep(4)
            tell('full screen', play(panel, seconds))
            switch(panel, False)
            tell('full screen, no new frames', play(panel, seconds // 3))
            panel.command('set_property', 'fullscreen', False)
            time.sleep(1)
            switch(panel, True)
        if 'drag' in only:
            if hasattr(desktop, 'place'):
                desktop.place(desktop.frame())  # full screen may have left it behind others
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
    parser.add_argument('--seconds', type=int, default=24)
    parser.add_argument('--rate', type=float, help='of the screen to use, if there are several')
    parser.add_argument('--only', default='play,drag,jump')
    parser.add_argument('--out')
    args = parser.parse_args()
    if name := in_the_way():
        raise SystemExit(f'the screen is in use: {name}')
    for video in args.videos:
        measure(args.panel, video, args.seconds, args.only.split(','), args.rate, args.out)
