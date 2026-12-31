"""The fixed list for an Android phone before a release: speed, late frames, power, pictures, jumps. Takes about 7 minutes; prints a line of JSON per value,
{"what", "value", "unit", "better"}, for tools/compare_runs.py.

  python bench/check_phone.py BUILD SCREEN MODEL CLIP FILM [FILM_4K]

BUILD: build directory for the phone with `bench`. SCREEN: the folder that bench/screen/build.sh wrote. CLIP: bench/clip.py at 1920x1080. FILM, FILM_4K:
videos with 24 frames per second. The films play on the lit screen without sound. The phone must be unlocked and off the charger: power is that of the whole
phone, from its battery. Settings: ADB, ANDROID_SERIAL, BENCH_BLACK_SCREEN, PHONE_DIR as for bench/phone.sh. Losing the window and a screen that is turned off are for a
hand and the player; here the library is closed and opened again."""

import argparse
import json
import os
import re
import shlex
import subprocess
import threading
import time
from pathlib import Path
from statistics import mean

FOLDER = os.environ.get('PHONE_DIR') or '/data/local/tmp/rife_check'
SAMPLER = """while true; do now=$(cmd battery get -f current_now)
set -- $(dumpsys battery | sed -n 's/^  Charge counter: //p; s/^  voltage: //p; s/^  temperature: //p')
echo "$(cut -d' ' -f1 /proc/uptime) $now $1 $2 $3"; sleep 0.9; done"""
HOT = 48


class Phone:
    def __init__(self):
        self.adb = [os.environ.get('ADB') or 'adb', '-s', os.environ['ANDROID_SERIAL']]

    def sh(self, command, check=True):
        r = subprocess.run([*self.adb, 'shell', command], capture_output=True, text=True, stdin=subprocess.DEVNULL)
        if check and (r.returncode or 'error:' in r.stdout):
            raise SystemExit(f'{command}\n{r.stdout[-1500:]}{r.stderr[-500:]}')
        return r.stdout

    def push(self, files):
        self.sh(f'mkdir -p {FOLDER}')
        subprocess.run(
            [*self.adb, 'push', '--sync', *map(str, files), FOLDER + '/'], check=True, stdout=subprocess.DEVNULL
        )

    def ready(self):
        """Raises unless the figures will mean something"""
        if 'isKeyguardShowing=true' in self.sh('dumpsys window'):
            raise SystemExit('the phone is locked')
        if 'powered: true' in self.sh('dumpsys battery'):
            raise SystemExit('the phone is on the charger: its battery cannot tell the power')

    def black(self):
        self.sh(f'am start -n {os.environ["BENCH_BLACK_SCREEN"]} --ez continuous true --ei gray 0 > /dev/null 2>&1')


class Battery(threading.Thread):
    """uptime s, mA, uAh, mV, 0.1 C, once per second"""

    def __init__(self, phone):
        super().__init__(daemon=True)
        self.rows = []
        self.source = subprocess.Popen(
            [*phone.adb, 'shell', SAMPLER], stdout=subprocess.PIPE, stdin=subprocess.DEVNULL, text=True
        )
        self.start()

    def run(self):
        for line in self.source.stdout:
            words = line.split()
            if len(words) == 5:
                self.rows.append([float(x) for x in words])

    def watts(self, start, end):
        """The gauge shows the current of one cell on some phones: scaled to what the charge counter lost in the whole run. It needs some seconds to follow"""
        rows = self.rows
        summed = sum(a[1] * (b[0] - a[0]) / 3.6 for a, b in zip(rows, rows[1:], strict=False))  # uAh
        scale = (rows[0][2] - rows[-1][2]) / summed
        return mean(scale * r[1] * r[3] / 1e6 for r in rows if start + 8 <= r[0] <= end)

    def degrees(self):
        return self.rows[-1][4] / 10


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    for name in ('build', 'screen', 'model', 'clip', 'film'):
        ap.add_argument(name, type=Path)
    ap.add_argument('film_4k', type=Path, nargs='?')
    ap.add_argument('--brightness', type=int, default=1562, help="the phone's own value; 96 nits on a OnePlus 15")
    ap.add_argument('--lines', type=int, default=1272, help='of the screen: what a 4K film is scaled down to')
    a = ap.parse_args()
    phone = Phone()
    phone.ready()
    films = [f for f in (a.film, a.film_4k) if f]
    phone.push(
        [
            a.build / 'bench',
            a.build / 'buffers',
            *a.build.glob('librife_dsp_v*.so'),
            *a.screen.iterdir(),
            a.model,
            a.clip,
            *films,
        ]
    )

    def put(what, value, unit, better='lower', **rest):
        print(json.dumps({'what': what, 'value': round(value, 2), 'unit': unit, 'better': better, **rest}), flush=True)

    def play(film, seconds, *options):
        words = [film.name, str(seconds), '24', *map(str, options)]
        out = phone.sh(f'sh {FOLDER}/show.sh {shlex.join(words)}')
        lines = [json.loads(x) for x in out.splitlines() if x.startswith('{')]
        plays = [x for x in lines if 'play' in x]
        if not plays:
            raise SystemExit(f'nothing was played: {out[-1500:]}')
        if battery.degrees() > HOT:
            raise SystemExit(f'the battery is above {HOT} C')
        return plays, [x for x in lines if 'play' not in x]

    def film_values(name, plays):
        frames = sum(x['count'] for x in plays)
        put(f'{name}, mean', sum(x['mean_ms'] * x['count'] for x in plays) / frames, 'ms')
        put(f'{name}, P95', mean(x['p95_ms'] for x in plays), 'ms')
        put(f'{name}, in time', 100 - 100 * sum(x['late'] for x in plays) / frames, '%', 'higher', limit=0.5)

    before = phone.sh('settings get system screen_brightness_mode; settings get system screen_brightness').split()
    battery = Battery(phone)
    powers = {}
    try:
        phone.black()
        out = phone.sh(f'cd {FOLDER} && ./bench {a.model.name} {a.clip.name} --seconds 1')
        for x in map(json.loads, re.findall(r'^\{"check".*\}$', out, re.M)):
            put(f'picture 1080p, {x["blocks"]} blocks', x['y_db'], 'dB', 'higher', least=55)
        out = phone.sh(f'cd {FOLDER} && ./buffers {a.model.name}')
        worst = max(json.loads(x)['largest_difference'] for x in out.splitlines() if x.startswith('{'))
        put('frame in a buffer against the one in memory, largest difference', worst, 'codes', 'none')
        put('battery at the start', battery.degrees(), 'C', 'none')
        phone.sh(f'settings put system screen_brightness_mode 0; settings put system screen_brightness {a.brightness}')
        powers['1080p film alone'], _ = play(a.film, 60)
        powers['1080p 24 to 60, best'], _ = play(a.film, 60, '--model', a.model.name)
        if a.film_4k:
            powers['4K 24 to 60, best'], _ = play(a.film_4k, 60, '--model', a.model.name, '--height', a.lines)
        for name, plays in list(powers.items())[1:]:
            film_values(name, plays)
        for level in range(4):
            film_values(
                f'1080p 24 to 60, level {level}', play(a.film, 10, '--model', a.model.name, '--level', level)[0]
            )
        _, rest = play(a.film, 10, '--model', a.model.name, '--jumps', 10)
        jumps = [x['jump_ms'] for x in rest if 'jump_ms' in x]
        put('jump, first new frame, mean of 10', mean(jumps), 'ms')
        put('jump, first new frame, longest of 10', max(jumps), 'ms')
        put(
            'closed and opened again, first new frame',
            next(x['opened_again_ms'] for x in rest if 'opened_again_ms' in x),
            'ms',
        )
        time.sleep(2)
        for name, plays in powers.items():
            put(f'power, whole phone, {name}', battery.watts(plays[0]['uptime'][0], plays[-1]['uptime'][1]), 'W')
        put('battery at the end', battery.degrees(), 'C', 'none')
    finally:
        battery.source.terminate()
        phone.sh(
            f'settings put system screen_brightness {before[1]}; settings put system screen_brightness_mode {before[0]}',
            check=False,
        )
        phone.black()
        phone.sh(f'rm -r {FOLDER}', check=False)


if __name__ == '__main__':
    main()
