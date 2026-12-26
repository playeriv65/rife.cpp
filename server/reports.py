#!/usr/bin/env python3
"""Takes the reports that people send from RIFE Kit, one file each, and shows them to us. Python 3.11, nothing else. Set up: docs/release.md, "Reports"

reports.py serve          answers POST behind the web server, on the socket that systemd gives it, else on 127.0.0.1:8377
reports.py list [COUNT]   the newest first: time (TZ says where), computer, GPU, what it was sent at, what the person wrote, the first error, times of the levels
reports.py show NUMBER    all of it; `show NUMBER log` only the log
reports.py table          a line for every GPU with its driver: times of the levels, and whether its pictures are right
reports.py delete NUMBER

Whatever is in a report was written by a stranger: it is only read as JSON, never as a name of a file or a program, and printed without control characters."""

import argparse
import datetime
import gzip
import http.server
import ipaddress
import json
import os
import pathlib
import re
import secrets
import socket
import sys
import threading
import time
import zlib

FOLDER = pathlib.Path(os.environ.get('RIFE_REPORTS', '/var/lib/rife-reports'))
DAYS = 180
PACKED, PLAIN = 512 << 10, 3 << 20  # bytes of a report
PER_HOUR, PER_DAY = 10, 500  # reports from one address, and from all
ROOM = 1 << 30  # bytes of all reports
AT_ONCE = 2  # reports that are unpacked, which takes memory
LETTERS = '23456789ABCDEFGHJKMNPQRSTUVWXYZ'  # none that look alike
NUMBER = re.compile(f'[{LETTERS}]{{6}}')


class Refused(Exception):
    def __init__(self, status):
        self.status = status


def unpacked(body):
    """The report in `body`, or `Refused`."""
    unpack = zlib.decompressobj(wbits=31)
    try:
        plain = unpack.decompress(body, PLAIN)
        if not unpack.eof or unpack.unused_data:
            raise Refused(413 if len(plain) == PLAIN else 400)
        report = json.loads(plain.decode('utf-8'), parse_constant=lambda name: 1 / 0)
    except (zlib.error, ValueError, ArithmeticError, RecursionError):
        raise Refused(400) from None
    if not isinstance(report, dict) or report.get('format') != 1 or not isinstance(report.get('log'), str):
        raise Refused(400)
    return report


class Limits:
    """Counts in memory only; an address is forgotten after an hour."""

    def __init__(self, clock=time.monotonic):
        self.clock, self.lock = clock, threading.Lock()
        self.hour, self.of = clock(), {}
        self.day, self.all = clock(), 0

    def take(self, address):
        try:
            # A household with IPv6 has 2^64 addresses
            address = ipaddress.ip_network((address, 64 if ':' in address else 32), strict=False)
        except ValueError:
            address = None
        with self.lock:
            now = self.clock()
            if now - self.hour >= 3600:
                self.hour, self.of = now, {}
            if now - self.day >= 86400:
                self.day, self.all = now, 0
            if self.of.get(address, 0) >= PER_HOUR or self.all >= PER_DAY:
                raise Refused(429)
            self.of[address] = self.of.get(address, 0) + 1
            self.all += 1


def files():
    return sorted(
        (f for f in FOLDER.glob('*.json.gz') if NUMBER.fullmatch(f.name[:-8])), key=lambda f: f.stat().st_mtime
    )


def tidy():
    """Deletes what is older than DAYS."""
    for file in files():
        if file.stat().st_mtime < time.time() - DAYS * 86400:
            file.unlink(missing_ok=True)


def keep(report):
    """Writes it and returns its number."""
    tidy()
    if sum(f.stat().st_size for f in files()) > ROOM:
        raise Refused(503)
    packed = gzip.compress(json.dumps(report, ensure_ascii=False).encode('utf-8', 'replace'))
    while True:
        number = ''.join(secrets.choice(LETTERS) for _ in range(6))
        try:
            with open(FOLDER / f'{number}.json.gz', 'xb') as f:
                f.write(packed)
            return number
        except FileExistsError:
            continue


class Handler(http.server.BaseHTTPRequestHandler):
    timeout = 20
    server_version, sys_version = 'reports', ''

    def do_POST(self):
        try:
            body = self.body()
            # The web server in front writes the last address itself; those before it are what the sender claims
            self.server.limits.take(self.headers.get('X-Forwarded-For', '').rsplit(',')[-1].strip())
            with self.server.places:
                number = keep(unpacked(body))
            self.answer(200, {'number': number})
        except Refused as e:
            self.answer(e.status, {})
        except OSError:  # a full disk, or the sender is gone
            self.answer(503, {})

    def body(self):
        length = self.headers.get('Content-Length', '')
        if not re.fullmatch('[0-9]{1,9}', length):
            raise Refused(411)
        if int(length) > PACKED:
            raise Refused(413)
        body, end = b'', time.monotonic() + 60
        while len(body) < int(length):
            piece = self.rfile.read1(int(length) - len(body))
            if not piece or time.monotonic() > end:
                raise Refused(400)
            body += piece
        return body

    def answer(self, status, value):
        body = json.dumps(value).encode()
        try:
            self.send_response(status)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(body)))
            self.send_header(
                'Access-Control-Allow-Origin', '*'
            )  # the page of the browser extension is of another origin
            self.end_headers()
            self.wfile.write(body)
        except OSError:
            pass

    def log_message(self, *_):
        """Nobody's address is written down."""


def server(port):
    FOLDER.mkdir(parents=True, exist_ok=True, mode=0o700)
    systemd = os.environ.get('LISTEN_FDS') == '1'
    it = http.server.ThreadingHTTPServer(('127.0.0.1', port), Handler, bind_and_activate=not systemd)
    if systemd:
        it.socket.close()
        it.socket = socket.socket(fileno=3)
    it.daemon_threads = True
    it.limits, it.places = Limits(), threading.Semaphore(AT_ONCE)

    def daily():
        while True:
            tidy()
            time.sleep(86400)

    threading.Thread(target=daily, daemon=True).start()
    return it


# What we look at them with


def plain(value, longest=None):
    """A text for a terminal: no control characters, which could move the cursor or name another colour, and none that turn the direction."""
    text = value if isinstance(value, str) else json.dumps(value, ensure_ascii=False)
    text = ''.join(c if c == '\n' and longest is None or c.isprintable() else '\N{REPLACEMENT CHARACTER}' for c in text)
    return text if longest is None or len(text) <= longest else text[: longest - 1] + '…'


def path_of(number):
    if not NUMBER.fullmatch(number.upper()):
        sys.exit(f'{plain(number)} is no number of a report')
    file = FOLDER / f'{number.upper()}.json.gz'
    return file if file.exists() else sys.exit(f'There is no report {number.upper()}')


def read(file):
    return json.loads(gzip.decompress(file.read_bytes()))


def time_of(file):
    return datetime.datetime.fromtimestamp(file.stat().st_mtime).strftime('%Y-%m-%d %H:%M')


def at(value, *names):
    """The value under these names, or None, whatever shape a stranger gave it."""
    for name in names:
        value = value.get(name) if isinstance(value, dict) else None
    return value


def several(value):
    return value if isinstance(value, list) else []


def speeds(benchmark, lines):
    """Milliseconds of the GPU per new frame at so many lines, by level, as they were timed."""
    return [
        (plain(at(item, 'level') or '?', 12), f'{ms:.1f}')
        for size in several(at(benchmark, 'sizes'))
        if at(size, 'lines') == lines
        for item in several(at(size, 'items'))[:12]
        if isinstance(ms := at(item, 'gpu_mean_ms'), (int, float)) and abs(ms) < 1e6
    ]


def picture(report):
    if 'wrong_picture' in str(at(report, 'benchmark', 'error')):
        return 'WRONG'
    last = [check for device in several(report.get('devices'))[:1] for check in several(at(device, 'checks'))][-1:]
    return plain(at(last[0], 'result') or '-', 12) if last else '-'


BROWSERS = {
    'Edge': r'Edg(?:A|iOS)?/(\d+)',
    'Opera': r'OPR/(\d+)',
    'Samsung Internet': r'SamsungBrowser/(\d+)',
    'Firefox': r'(?:Firefox|FxiOS)/(\d+)',
    'Chrome': r'(?:Chrome|CriOS)/(\d+)',
    'Safari': r'Version/([\d.]+).* Safari/',
}
SYSTEMS = {
    r'(iPhone|iPad).*? OS ([\d_]+)': r'\1, iOS \2',
    r'Android ([\d.]+)': r'Android \1',
    'Mac OS X': 'Mac',
    'Windows': 'Windows',
    'CrOS': 'ChromeOS',
    'Linux': 'Linux',
}


def computer(system):
    """Device, system and browser out of what a browser calls itself; it hides the device, which then stands in brackets behind it. Programs say it themselves."""
    if not system.startswith('Mozilla/'):
        return system
    if more := re.search(r'\[([^\]]+)\]$', system):
        words = [more[1]]
    else:
        found = ((re.search(name, system), text) for name, text in SYSTEMS.items())
        words = [match.expand(text).replace('_', '.') for match, text in found if match][:1]
    words += [f'{name} {match[1]}' for name, version in BROWSERS.items() if (match := re.search(version, system))][:1]
    return ', '.join(words) or system


def first_error(log):
    """The first line since the last start that sounds like one, without its time."""
    lines = log[max(log.rfind(' kit: started'), 0) :].splitlines()
    found = (line for line in lines if re.search(r'error|failed|\bLOST\b|no device|no adapter', line, re.IGNORECASE))
    return re.sub(r'^\S+ \S+Z ', '', next(found, ''))


def video_lines(text):
    """Of the extension: the page that was looked at first, and the last that its player said."""
    first = re.split(r'\n(?=site: )', text)[0].splitlines()
    new = [line for line in first if ' video: new, ' in line][-1:]
    return [f'  {plain(line, 400)}' for line in first[:1] + [re.sub(r'^\S+ \S+Z ', '', line) for line in new]]


def show_list(arguments):
    blocks = []
    for file in files()[::-1][: arguments.count]:
        report = read(file)
        gpu = at(report, 'benchmark', 'device') or next((at(d, 'name') for d in several(report.get('devices'))), None)
        first = [
            file.name[:-8],
            time_of(file),
            plain(report.get('platform') or '-', 10),
            plain(computer(str(report.get('system') or '-')), 60),
            plain(gpu or 'no GPU', 40),
            plain(report.get('program') or '-', 24),
        ]
        said = plain(report.get('said') or '', 300)
        lines = ['  '.join(first), f'  from {plain(report.get("about") or "-", 24)}' + (f': {said}' if said else '')]
        if videos := report.get('videos'):
            lines += video_lines(str(videos))
        if (
            error := first_error(str(report.get('videos') or ''))
            or first_error(report['log'])
            or at(report, 'benchmark', 'error')
        ):
            lines.append(f'  first error: {plain(error, 200)}')
        for size in (1080, 1440, 2160):
            if times := speeds(report.get('benchmark'), size):
                lines.append(f'  {size}p: {", ".join(" ".join(pair) for pair in times)} ms')
        blocks.append('\n'.join(lines))
    print('\n\n'.join(blocks))


def show(arguments):
    report = read(path_of(arguments.number))
    if arguments.part:
        report = report.get(arguments.part)
        print(plain(report) if isinstance(report, str) else plain(json.dumps(report, ensure_ascii=False, indent=2)))
        return
    log = report.pop('log')
    print(plain(json.dumps(report, ensure_ascii=False, indent=2)), plain(log), sep='\n\n')


def table(_):
    """The latest report of every GPU and driver that was measured; the number leads to the rest."""
    rows = {}
    for file in files():
        report = read(file)
        benchmark = report.get('benchmark')
        devices = report.get('devices')
        tested = [at(benchmark, 'device'), at(benchmark, 'driver')]
        if tested[0] is None:
            first = devices[0] if isinstance(devices, list) and devices else {}
            tested = [at(first, 'name') or 'no GPU', at(first, 'driver')]
        name, driver = plain(tested[0], 40), plain(tested[1] or '-', 24)
        rows[name, driver] = [
            name,
            driver,
            plain(report.get('system') or '-', 24),
            *(' '.join(ms for _, ms in speeds(benchmark, x)) or '-' for x in (1080, 2160)),
        ]
        rows[name, driver] += [picture(report), file.name[:-8]]
    head = ['GPU', 'driver', 'system', '1080p, ms', '4K, ms', 'picture', 'report']
    rows = [head, *(rows[key] for key in sorted(rows))]
    widths = [max(len(row[i]) for row in rows) for i in range(len(head))]
    for row in rows:
        print('  '.join(cell.ljust(width) for cell, width in zip(row, widths, strict=True)).rstrip())


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    actions = parser.add_subparsers(required=True)
    serve = actions.add_parser('serve')
    serve.add_argument('--port', type=int, default=8377)
    serve.set_defaults(run=lambda a: server(a.port).serve_forever())
    latest = actions.add_parser('list')
    latest.add_argument('count', nargs='?', type=int, default=20)
    latest.set_defaults(run=show_list)
    one = actions.add_parser('show')
    one.add_argument('number')
    one.add_argument('part', nargs='?')
    one.set_defaults(run=show)
    actions.add_parser('table').set_defaults(run=table)
    gone = actions.add_parser('delete')
    gone.add_argument('number')
    gone.set_defaults(run=lambda a: path_of(a.number).unlink())
    arguments = parser.parse_args()
    arguments.run(arguments)


if __name__ == '__main__':
    main()
