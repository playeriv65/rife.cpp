"""What a run of the lab has found: python bench/lab/table.py <folder with results.jsonl>"""

import contextlib
import json
import sys
from pathlib import Path
from statistics import mean

TIMES = ('mean_ms', 'p90_ms', 'p95_ms', 'p99_ms', 'max_ms')


def lines(path):
    """The lines of JSON of a file; what a crash has cut off is left out"""
    for text in path.read_text(errors='replace').splitlines():
        with contextlib.suppress(json.JSONDecodeError):
            yield json.loads(text)


def tail(ms):
    ms = sorted(ms)
    at = lambda share: ms[min(len(ms) - 1, int(share * len(ms)))]
    return [mean(ms), at(0.9), at(0.95), at(0.99), ms[-1]]


def summary(case):
    out = []
    for x in case:
        if 'check' in x:
            out.append(
                f'{x["blocks"]} blocks {min(x[f"{p}_db"] for p in "yuv"):.1f} dB, off by {max(x[f"{p}_largest"] for p in "yuv")}'
            )
        elif 'checked' in x or 'soak_s' in x or 'skip' in x or 'reference' in x:
            out.append(json.dumps(x))
        elif 'end_to_end' in x:
            for name in ('end_to_end', 'gpu'):
                out.append(f'{name} n={x[name]["count"]} ' + ' '.join(f'{x[name][k]:.1f}' for k in TIMES))
        elif 'samples' in x:
            out.append(
                f'{x["blocks"]} blocks {x["samples"].split(":")[0]} '
                + ' '.join(f'{t:.1f}' for t in tail([f[0] for f in x['frames']]))
            )
        elif 'play' in x or ('sustained' in x and x['s'] % 60 < 10):
            out.append(json.dumps({k: v for k, v in x.items() if k not in ('uptime', 'play', 'frames')}))
        elif 'largest_difference' in x:
            out.append(json.dumps(x))
        elif 'after_ms' in x:
            out.append(f'{x["level"]}: {x["before_ms"]:.1f} -> {x["after_ms"]:.1f}')
    return out


def main():
    folder = Path(sys.argv[1])
    for x in lines(folder / 'facts.log') if (folder / 'facts.log').exists() else ():
        if 'extensions' not in x:
            print(json.dumps(x))
    for r in lines(folder / 'results.jsonl'):
        if 'begins' in r:
            continue
        if 'skipped' in r:
            print(f'-- {r["case"]}: {r["skipped"]}')
            continue
        how = (
            'ok'
            if r['exit'] == 0
            else 'time over'
            if r['timed_out']
            else f'signal {r["signal"]}'
            if r['signal']
            else f'exit {r["exit"]}'
        )
        after = r['after']
        print(
            f'== {r["case"]}: {how}, {r["seconds"]:.0f} s, battery {after.get("battery_c")} C, thermal {after["thermal_status"]}'
        )
        for text in summary(lines(folder / f'{r["case"]}.log')):
            print('   ', text)
        if how != 'ok':
            print('    last:', r.get('last_line', '')[:300])


if __name__ == '__main__':
    main()
