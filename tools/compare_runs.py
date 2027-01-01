"""Results of a real device beside the best ones so far: a table in Markdown, and exit status 1 if something got worse.

  <measurements> | python tools/compare_runs.py <folder> <name of the device> <commit>

One JSON object per line: {"what": "4K, jump", "value": 81, "unit": "ms", "better": "lower"}, with "higher" or "none" (only written down) for `better`; `limit`, how many
per cent it may get worse (3); `least`, below which it is wrong whatever came before. Or the result of `rife device.benchmark` with a "size" for its name.
Every run is kept as <folder>/<name>-<time>-<commit>.json."""

import json
import sys
import time
from pathlib import Path


def rows_of(line):
    if 'items' not in line:
        return [line]
    size = line['size']
    names = {'gpu_mean_ms': 'GPU mean', 'gpu_p95_ms': 'GPU P95', 'cpu_mean_ms': 'CPU mean'}
    rows = [
        {'what': f'{size}, {item["level"]}, new frames', 'value': item['fps'], 'unit': 'FPS', 'better': 'higher'}
        for item in line['items']
        if 'fps' in item
    ]
    rows += [
        {'what': f'{size}, {item["level"]}, {name}', 'value': item[key], 'unit': 'ms', 'better': 'lower', **({'limit': 25} if key == 'cpu_mean_ms' else {})}
        for item in line['items']
        for key, name in names.items()
    ]  # fmt: skip
    if 'check_db' in line:
        rows.append(
            {'what': f'{size}, picture', 'value': line['check_db'], 'unit': 'dB', 'better': 'higher', 'least': 45}
        )
    return rows


def main(folder, name, commit):
    folder = Path(folder)
    before = [json.loads(p.read_text()) for p in sorted(folder.glob(f'{name}-*.json'))]
    rows = [row for line in sys.stdin if line.strip() for row in rows_of(json.loads(line))]
    folder.mkdir(parents=True, exist_ok=True)
    (folder / f'{name}-{time.strftime("%Y%m%d-%H%M%S")}{time.time_ns() % 10**9:09}-{commit}.json').write_text(
        json.dumps(rows, indent=1) + '\n'
    )

    lines = []  # bad or not, text
    for row in rows:
        what, value, unit, better = row['what'], row['value'], row['unit'], row['better']
        seen = [r['value'] for run in before for r in run if r['what'] == what]
        best = (min if better == 'lower' else max if better == 'higher' else lambda s: s[-1])(seen) if seen else None
        change = 100 * (value - best) / abs(best) if best else 0
        worse = {'lower': change, 'higher': -change, 'none': 0}[better] > row.get('limit', 3)
        wrong = value < row.get('least', value)
        verdict = f'{change:+.1f}%{" worse" if worse else ""}' if best else ''
        verdict += f' below {row["least"]}' if wrong else ''
        lines.append(
            (worse or wrong, f'| {what} | {value:.4g} {unit} | {f"{best:.4g} {unit}" if best else ""} | {verdict} |')
        )
    if before:
        gone = {r['what'] for r in before[-1]} - {r['what'] for r in rows}
        lines += [(True, f'| {what} | missing | | |') for what in sorted(gone)]
    print(
        f'{name}, {commit}{"" if before else ": nothing to compare with"}\n\n| | now | best so far | |\n|---|---:|---:|---|'
    )
    for _, text in sorted(lines, key=lambda line: not line[0]):
        print(text)
    return int(any(bad for bad, _ in lines))


if __name__ == '__main__':
    sys.exit(main(*sys.argv[1:]))
