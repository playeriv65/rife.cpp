"""The receiver of reports, server/reports.py: what it keeps, and that nothing a stranger sends breaks it or gets out of its folder."""

import gzip
import http.client
import importlib.util
import json
import os
import pathlib
import socket
import subprocess
import sys
import threading
import time

import pytest

SCRIPT = pathlib.Path(__file__).parent.parent / 'server' / 'reports.py'
REPORT = {
    'format': 1,
    'program': 'RIFE Kit 0.1.0',
    'system': 'windows 11',
    'about': 'wrong_picture',
    'said': '画面是绿的',
    'log': 'one\ntwo',
    'devices': [{'name': 'Radeon 780M', 'driver': '32.0.21030.2001'}],
    'benchmark': {
        'device': 'Radeon 780M',
        'driver': '32.0.21030.2001',
        'sizes': [{'lines': 1080, 'items': [{'level': '360/3', 'gpu_mean_ms': 3.14}]}],
    },
}


@pytest.fixture
def reports(tmp_path, monkeypatch):
    monkeypatch.setenv('RIFE_REPORTS', str(tmp_path / 'reports'))
    spec = importlib.util.spec_from_file_location('reports', SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@pytest.fixture
def send(reports):
    server = reports.server(0)
    threading.Thread(target=server.serve_forever, daemon=True).start()

    def send(body, sender='1.2.3.4', headers=None, method='POST', path='/report'):
        connection = http.client.HTTPConnection('127.0.0.1', server.server_port, timeout=10)
        connection.request(method, path, body, {'X-Forwarded-For': sender, **(headers or {})})
        answer = connection.getresponse()
        return answer.status, json.loads(answer.read() or '{}') if answer.status < 500 and method == 'POST' else {}

    send.port = server.server_port
    yield send
    server.shutdown()


def packed(report):
    return gzip.compress(json.dumps(report).encode())


def run(reports, *arguments):
    result = subprocess.run(
        [sys.executable, SCRIPT, *arguments],
        capture_output=True,
        text=True,
        encoding='utf-8',
        env={**os.environ, 'PYTHONUTF8': '1'},
    )
    return result.returncode, result.stdout, result.stderr


def test_a_report_gets_a_number_and_is_found_by_it(reports, send):
    status, answer = send(packed(REPORT))
    assert status == 200 and reports.NUMBER.fullmatch(answer['number'])
    (file,) = reports.files()
    assert reports.read(file) == REPORT
    assert '1.2.3.4' not in gzip.decompress(file.read_bytes()).decode() + file.name
    number = answer['number']
    assert number in run(reports, 'list')[1] and '画面是绿的' in run(reports, 'list')[1]
    assert run(reports, 'show', number.lower(), 'log')[1] == 'one\ntwo\n'
    assert run(reports, 'delete', number)[0] == 0 and reports.files() == []
    assert 'no report' in run(reports, 'show', number)[2]


@pytest.mark.parametrize(
    ('body', 'status'),
    {
        'empty': (b'', 400),
        'not packed': (json.dumps(REPORT).encode(), 400),
        'cut off': (packed(REPORT)[:-9], 400),
        'two of them': (packed(REPORT) * 2, 400),
        'not JSON': (gzip.compress(b'<?php'), 400),
        'not UTF-8': (gzip.compress(b'{"format":1,"log":"\xff"}'), 400),
        'a list': (packed([REPORT]), 400),
        'log of another kind': (packed({**REPORT, 'log': {}}), 400),
        'another format': (packed({**REPORT, 'format': 2}), 400),
        'a huge number': (gzip.compress(b'{"format":1,"log":"","x":' + b'9' * 100000 + b'}'), 400),
        'deep': (gzip.compress(b'[' * 1000000), 400),
        'a bomb': (gzip.compress(b' ' * 400_000_000, 1)[: 512 << 10], 413),
        'too much inside': (packed({**REPORT, 'log': 'x' * (3 << 20)}), 413),
    }.values(),
    ids=lambda x: str(x)[:20] if isinstance(x, int) else f'{len(x)} bytes',
)
def test_what_is_no_report_is_refused(reports, send, body, status):
    assert send(body)[0] == status
    assert reports.files() == []
    assert send(packed(REPORT))[0] == 200  # and it goes on


def test_what_is_too_large_is_refused_before_it_comes(send):
    assert send(None, headers={'Content-Length': str((512 << 10) + 1)})[0] == 413


def test_other_requests(send):
    assert send(None, method='GET')[0] == 501
    with socket.create_connection(('127.0.0.1', send.port), timeout=10) as s:
        s.sendall(b'POST /report HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n')
        assert b' 411 ' in s.recv(100)
    with socket.create_connection(('127.0.0.1', send.port), timeout=10) as s:
        s.sendall(b'POST /report HTTP/1.1\r\nHost: x\r\nContent-Length: 100\r\n\r\nabc')
        s.shutdown(socket.SHUT_WR)
        assert b' 400 ' in s.recv(100)


def test_one_sender_cannot_fill_it(reports, send):
    assert [send(packed(REPORT))[0] for _ in range(reports.PER_HOUR + 1)] == [200] * reports.PER_HOUR + [429]
    assert send(packed(REPORT), sender='1.2.3.4, 5.6.7.8')[0] == 200  # the last one is the true one
    assert send(packed(REPORT), sender='5.6.7.8, 1.2.3.4')[0] == 429


def test_limits(reports):
    now = [0.0]
    limits = reports.Limits(lambda: now[0], per_day=15)
    for i in range(reports.PER_HOUR):
        limits.take(f'2001:db8:1:2:{i}::1')
    with pytest.raises(reports.Refused):
        limits.take('2001:db8:1:2:ffff::1')
    now[0] = 3601
    for _ in range(5):
        limits.take('2001:db8:1:2:3::1')
    with pytest.raises(reports.Refused):
        limits.take('9.9.9.9')
    assert len(limits.of) == 1
    now[0] = 86401
    limits.take('9.9.9.9')


def test_no_more_than_there_is_room_for(reports, send, monkeypatch):
    monkeypatch.setattr(reports, 'ROOM', 10)
    assert [send(packed(REPORT))[0] for _ in range(2)] == [200, 503]


def test_old_ones_go_by_themselves(reports, send):
    send(packed(REPORT))
    (old,) = reports.files()
    then = time.time() - (reports.DAYS + 1) * 86400
    os.utime(old, (then, then))
    (reports.FOLDER / 'notes.txt').write_text('ours')
    send(packed(REPORT))
    assert len(reports.files()) == 1 and not old.exists() and (reports.FOLDER / 'notes.txt').exists()


@pytest.mark.skipif(sys.platform == 'win32', reason='systemd')
def test_it_takes_the_socket_of_systemd(reports, tmp_path):
    path = str(tmp_path / 'socket')
    with socket.socket(socket.AF_UNIX) as listening:
        listening.bind(path)
        listening.listen()
        fd = listening.fileno()
        start = f"import os, sys; os.dup2({fd}, 3); os.execv(sys.executable, ['python', {str(SCRIPT)!r}, 'serve'])"
        process = subprocess.Popen([sys.executable, '-c', start], pass_fds=[fd], env={**os.environ, 'LISTEN_FDS': '1'})
        try:
            with socket.socket(socket.AF_UNIX) as s:
                s.settimeout(10)
                s.connect(path)
                body = packed(REPORT)
                s.sendall(b'POST /report HTTP/1.1\r\nHost: x\r\nContent-Length: %d\r\n\r\n' % len(body) + body)
                assert b' 200 ' in s.recv(100)
        finally:
            process.kill()
            process.wait()
    assert len(reports.files()) == 1


def test_the_page_of_the_extension_may_read_the_answer(send):
    connection = http.client.HTTPConnection('127.0.0.1', send.port, timeout=10)
    connection.request('POST', '/report', packed(REPORT), {'Origin': 'chrome-extension://abc'})
    assert connection.getresponse().getheader('Access-Control-Allow-Origin') == '*'


SPEED = {
    'format': 1,
    'kind': 'speed',
    'platform': 'web',
    'system': 'Mozilla/5.0 (Linux; Android 10; K) Chrome/159.0.0.0 Mobile Safari/537.36 [Pixel 9, Android 16]',
    'program': 'RIFE Kit 0.1.0',
    'engine': '0.1.0',
    'model': 'rife-4.25-lite-enhanced 2026-12-23',
    'device': 'Adreno 750',
    'sizes': [{'lines': 1080, 'items': [{'level': '360/3', 'gpu_mean_ms': 10.3, 'gpu_p99_ms': 11.5}]}],
    'settled': True,
    'busy': False,
}


def test_speeds_lie_apart_from_the_reports(reports, send):
    send(packed(REPORT))
    for ms in (10.3, 9.1):
        sizes = [{'lines': 1080, 'items': [{'level': '360/3', 'gpu_mean_ms': ms, 'gpu_p99_ms': 11.5}]}]
        assert send(packed({**SPEED, 'sizes': sizes}), path='/report?speed')[0] == 200
        time.sleep(0.05)
    assert 'Adreno' not in run(reports, 'list')[1] + run(reports, 'table')[1]
    head, new, old = run(reports, 'speeds')[1].splitlines()
    for part in ('Adreno 750', 'Pixel 9, Android 16, Chrome 159', '0.1.0', '360/3 9.1', time.strftime('%Y-')):
        assert part in new
    assert '360/3 10.3' in old and 'Radeon' not in new + old
    assert len(run(reports, 'speeds', '1')[1].splitlines()) == 2
    assert run(reports, 'delete', new.split()[-1])[0] == 0
    assert len(run(reports, 'speeds')[1].splitlines()) == 2


@pytest.mark.parametrize('more', [{'log': 'x'}, {'kind': 'report'}, {'sizes': None}, {'system': ['x']}], ids=str)
def test_a_speed_has_nothing_else(reports, send, more):
    assert send(packed({**SPEED, **more}), path='/report?speed')[0] == 400
    assert list(reports.FOLDER.rglob('*.gz')) == []


def test_a_speed_is_small(send):
    assert send(None, headers={'Content-Length': str((16 << 10) + 1)}, path='/report?speed')[0] == 413
    assert send(packed({**SPEED, 'system': 'x' * (128 << 10)}), path='/report?speed')[0] == 413


def test_speeds_leave_room_for_reports(reports, send):
    while send(packed(SPEED), path='/report?speed')[0] == 200:
        pass
    assert send(packed(REPORT))[0] == 200


def test_old_speeds_go_too(reports, send):
    send(packed(SPEED), path='/report?speed')
    (file,) = reports.files(reports.SPEEDS)
    os.utime(file, (0, 0))
    reports.tidy()
    assert reports.files(reports.SPEEDS) == []


def test_what_a_stranger_wrote_does_nothing_to_the_terminal(reports, send):
    bad = '\x1b]0;x\x07\x1b[2J\u202e\r\n\x9b31m'
    odd = {'format': 1, 'log': bad, 'said': bad, 'program': [bad], 'system': {'a': bad}, 'about': 7, bad: bad}
    items = [{'gpu_mean_ms': bad, 'level': [bad]}, 3, {'gpu_mean_ms': 1e300}]
    benchmark = {'device': [bad], 'sizes': [bad, {'lines': bad, 'items': items}]}
    odd |= {'videos': [bad], 'devices': [None], 'benchmark': benchmark}
    all_ = {**odd, 'devices': bad}, {**odd, 'benchmark': [bad]}, odd
    numbers = [send(packed(report))[1]['number'] for report in all_]
    sizes = [{'lines': 1080, 'items': [bad, {'level': bad}]}, 7]
    speed = {**SPEED, 'device': bad, 'system': bad, 'program': bad, 'sizes': sizes}
    assert send(packed(speed), path='/report?speed')[0] == 200
    shows = [('show', n, *log) for n in numbers for log in ((), ('log',))]
    for arguments in ('list',), ('table',), ('speeds',), *shows:
        status, out, errors = run(reports, *arguments)
        assert status == 0, errors
        assert not set(out) & set('\x1b\x07\x9b\r\u202e')
    blocks = run(reports, 'list')[1].split('\n\n')
    assert len(blocks) == 3 and all(line.startswith('  ') for block in blocks for line in block.splitlines()[1:])


@pytest.mark.parametrize('number', ['../../etc/passwd', '/etc/passwd', '', 'ABC', 'ABCDEF/..', '*'])
def test_a_number_is_no_path(reports, number):
    status, _, errors = run(reports, 'show', number)
    assert status != 0 and 'no number' in errors
