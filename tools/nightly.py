"""Tests what GitHub's machines cannot, on a computer of one's own with a GPU. It pulls: nothing of a public repository may start work here.

  python tools/nightly.py prepare <folder>   the newest main into this checkout, built; exit status 3 if it was tested before
  RIFE_GPU=<UUID as nvidia-smi shows it> python tools/nightly.py test <folder>

The engine's tests and the films of tests/test_films.py run with the real engine on that GPU; with sway and Xwayland on the PATH, films on screens of 60 to 144 Hz
as well, for which the GPU has to be idle. <folder>/table.md gets a line per suite, <folder>/failed is there while something fails, and the logs stay beside
them. It repairs nothing. Use a checkout for this alone; its .env holds the paths."""

import re
import shutil
import subprocess
import sys
import time
import xml.etree.ElementTree as xml
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HEAD = '| date | commit | suite | passed | failed | not run, why | s |\n|---|---|---|---:|---:|---|---:|\n'


def run(*command, **options):
    return subprocess.run([str(c) for c in command], cwd=ROOT, check=True, **options)


def commit():
    return run('git', 'rev-parse', '--short', 'HEAD', capture_output=True, text=True).stdout.strip()


def prepare(folder):
    run('git', 'pull', '-q', '--ff-only', 'origin', 'main')
    table = folder / 'table.md'
    if table.exists() and f'| {commit()} |' in table.read_text():
        return 3
    run('uv', 'sync', '-q', '--locked')
    headers = run('uv', 'run', 'vapoursynth', 'get-include', capture_output=True, text=True).stdout.strip()
    run('cmake', '-S', '.', '-B', 'build', '-DCMAKE_BUILD_TYPE=Release', '-DRIFE_TESTS=ON', '-DRIFE_BENCH=ON', '-DRIFE_VAPOURSYNTH=ON', f'-DRIFE_VAPOURSYNTH_INCLUDE={headers}')  # fmt: skip
    run('cmake', '--build', 'build', '--parallel', 16)
    return 0


def suites():
    pytest = [ROOT / '.venv/bin/python', '-m', 'pytest', '-q', '-rfs']
    yield 'engine', [*pytest, 'tests/test_engine.py']
    yield 'films', [*pytest, 'tests/test_films.py']
    if shutil.which('sway'):
        for rate in 60, 100, 120, 144:
            screen = [sys.executable, 'app/window_test/screen.py', 2560, 1440, rate]
            yield f'screen {rate} Hz', [*screen, *pytest, '-s', '-m', 'screen', 'tests/test_screen.py']


def test(folder):
    table, failed = folder / 'table.md', folder / 'failed'
    now, bad = time.strftime('%Y-%m-%d %H:%M'), []
    if not table.exists():
        table.write_text(HEAD)
    for name, command in suites():
        report, log = folder / 'report.xml', folder / f'{commit()}-{name.replace(" ", "_")}.log'
        report.unlink(missing_ok=True)
        with log.open('w') as out:
            subprocess.run([*map(str, command), f'--junitxml={report}'], cwd=ROOT, stdout=out, stderr=subprocess.STDOUT)
        try:
            suite = next(xml.parse(report).iter('testsuite'))
        except (OSError, xml.ParseError):
            total, broken, skipped, seconds, why = 0, 1, 0, 0, 'did not start'
        else:
            total, skipped = int(suite.get('tests')), int(suite.get('skipped'))
            broken, seconds = int(suite.get('failures')) + int(suite.get('errors')), float(suite.get('time'))
            reasons = {re.sub(r'\d+', 'n', s.get('message')): s.get('message') for s in suite.iter('skipped')}
            why = f'{skipped}: {"; ".join(reasons.values())}' if skipped else ''
        with table.open('a') as out:
            out.write(f'| {now} | {commit()} | {name} | {total - skipped - broken} | {broken} | {why} | {seconds:.0f} |\n')  # fmt: skip
        if broken:
            bad.append(f'{name}: {broken} failed, {log}')
    if bad:
        failed.write_text(f'{now} {commit()}\n' + '\n'.join(bad) + '\n')
    else:
        failed.unlink(missing_ok=True)
    return int(bool(bad))


if __name__ == '__main__':
    where = Path(sys.argv[2]).resolve()
    where.mkdir(parents=True, exist_ok=True)
    sys.exit({'prepare': prepare, 'test': test}[sys.argv[1]](where))
