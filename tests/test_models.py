"""The list of models, downloads and their removal, against a server of the test in place of the site and GitHub."""

import functools
import hashlib
import http.server
import json
import re
import shutil
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

import pytest
from catalog import facts
from conftest import ABOUT, ROOT, built, random_state
from convert import layers, write
from package import DEFAULT_MODEL, version

pytestmark = pytest.mark.skipif(not shutil.which('curl'), reason='needs curl')
FIRST, LATER = '2026-12-22', '2026-12-24'
RELEASED = ROOT / 'models' / DEFAULT_MODEL
NEXT = re.sub(r'\d+$', lambda n: str(int(n[0]) + 1), version())  # of the program


class Server(http.server.SimpleHTTPRequestHandler):
    asked = []
    waiting = threading.Event()

    def do_GET(self):
        self.asked.append(self.path)
        file = Path(self.translate_path(self.path))
        if self.path.startswith(('/cut', '/slow')):  # says more than it sends
            data = (file.parent / 'extra.gguf').read_bytes()
            self.send_response(200)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data[: len(data) // 2])
            self.wfile.flush()
            if self.path.startswith('/slow'):
                self.waiting.wait(20)
        else:
            super().do_GET()

    def log_message(self, *_):
        pass


class Place:
    """A program with one model beside it, a user, and a server with a catalog"""

    def __init__(self, folder, monkeypatch):
        self.root = folder
        self.program = folder / 'kit/tools'
        self.site = folder / 'site'
        (self.program / 'models').mkdir(parents=True)
        self.site.mkdir()
        self.data = folder / 'data ü'
        monkeypatch.setenv('LOCALAPPDATA' if sys.platform == 'win32' else 'XDG_DATA_HOME', str(self.data))
        self.user = self.data / ('RIFE Kit' if sys.platform == 'win32' else 'rife-kit') / 'models'
        shutil.copy(built('rife_program_stub', program=True), self.program)
        self.model(self.program / 'models/rife-first.gguf', 'First', FIRST)
        self.server = http.server.ThreadingHTTPServer(
            ('127.0.0.1', 0), functools.partial(Server, directory=str(self.site))
        )
        Server.asked = []
        Server.waiting = threading.Event()
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.address = f'http://127.0.0.1:{self.server.server_port}'
        monkeypatch.setenv('RIFE_CATALOG', f'{self.address}/models.json')
        self.model(self.site / 'extra.gguf', 'Extra', FIRST)
        self.offer(self.entry('rife-extra'))

    @staticmethod
    def model(path, name, date, seed=0):
        write(path, layers(random_state((32, 16), 2, seed)), name, [4, 2], **ABOUT | {'date': date})
        return path

    def entry(self, id, file='extra.gguf', **changes):
        return facts(self.site / file, id, f'{self.address}/{file}', '0.1.0') | changes

    def offer(self, *entries):
        (self.site / 'models.json').write_text(json.dumps({'schema': 1, 'models': entries}))

    def command(self, action, *options, **values):
        program = self.program / built('rife_program_stub', program=True).name
        return [program, action, *(f'{k}={v}' for k, v in values.items()), *options]

    def __call__(self, action, *options, status=0, **values):
        r = subprocess.run(self.command(action, *options, **values), capture_output=True, check=False)
        result = json.loads(r.stdout)
        assert r.returncode == status, result
        return result if status == 0 else result['error']

    def states(self, **values):
        return {m['id']: m['state'] for m in self('model.list', **values)['items']}

    def files(self):
        return sorted(p.name for p in self.user.glob('*'))


@pytest.fixture
def rife(tmp_path, monkeypatch):
    place = Place(tmp_path, monkeypatch)
    yield place
    Server.waiting.set()
    place.server.shutdown()


def test_nothing_is_asked_of_the_network_without_need(rife):
    assert rife.states() == {'rife-first': 'built_in'}
    assert not Server.asked and not rife.data.exists()


def test_a_model_is_downloaded_used_and_removed(rife):
    assert rife.states(which='all') == {'rife-first': 'built_in', 'rife-extra': 'available'}
    offered = rife('model.list', which='all')['items'][1]
    file = rife.site / 'extra.gguf'
    assert (offered['name'], offered['date'], offered['license']) == ('Extra', FIRST, 'none')
    assert offered['size_mb'] == pytest.approx(file.stat().st_size / 1e6, rel=1e-4)
    assert not {'file', 'quality', 'needs_version'} & offered.keys()

    plan = rife('model.download', '--dry-run', model='rife-extra')
    assert plan['output'] == str(rife.user / 'rife-extra.gguf') and not rife.data.exists()
    r = subprocess.run(
        rife.command('model.download', '--progress', model='rife-extra'), capture_output=True, check=True
    )
    assert json.loads(r.stdout) == plan
    assert json.loads(r.stderr.splitlines()[-1])['progress'] == 1
    assert (rife.user / 'rife-extra.gguf').read_bytes() == file.read_bytes() and len(rife.files()) == 1

    asked = len(Server.asked)
    mine = {m['id']: m for m in rife('model.list')['items']}
    assert [(m['state'], m['removable']) for m in mine.values()] == [('installed', True), ('built_in', False)]
    assert mine['rife-extra']['file'] == plan['output'] and len(Server.asked) == asked
    # Every action finds it by its name
    assert rife('device.benchmark', model='rife-extra', width=64, height=64, seconds=0.1)['items']
    assert rife('model.download', model='rife-extra', status=1)['code'] == 'output_exists'

    assert rife('model.remove', '--dry-run', model='rife-extra')['output'] == plan['output'] and rife.files()
    assert rife('model.remove', model='rife-extra')['output'] == plan['output'] and not rife.files()
    assert rife('model.remove', model='rife-extra', status=2)['code'] == 'model_missing'


def test_an_update_is_the_same_model_with_a_later_date(rife):
    rife.model(rife.site / 'later.gguf', 'First', LATER, seed=1)
    rife.offer(rife.entry('rife-first', 'later.gguf'))
    offered = rife('model.list', which='all')['items'][0]
    assert (offered['state'], offered['date'], offered['available_date']) == ('update', FIRST, LATER)
    rife('model.download', model='rife-first')
    now = rife('model.list', which='all')['items']
    assert [(m['state'], m['date'], m['removable']) for m in now] == [('installed', LATER, True)]
    # The one of the program is there again without it, and is never removed
    rife('model.remove', model='rife-first')
    assert rife('model.list')['items'][0]['date'] == FIRST
    assert rife('model.remove', model='rife-first', status=1)['code'] == 'model_built_in'
    # A newer program brings a newer one than the user has
    rife('model.download', model='rife-first')
    rife.model(rife.program / 'models/rife-first.gguf', 'First', '2027-01-01')
    assert rife('model.list')['items'][0]['date'] == '2027-01-01'
    assert rife.states(which='all') == {'rife-first': 'built_in'}


@pytest.mark.parametrize('need', [NEXT, '0.10'])
def test_a_model_for_a_newer_program_is_shown_and_not_downloaded(rife, need):
    rife.offer(rife.entry('rife-extra', minAppVersion=need))
    item = rife('model.list', which='all')['items'][1]
    assert item['state'] == 'needs_newer_program' and item['needs_version'] == need
    assert rife('model.download', model='rife-extra', status=1)['code'] == 'program_too_old'
    assert not rife.data.exists()


def test_the_day_in_the_name_of_a_file_is_not_part_of_the_name_of_the_model(rife):
    """Releases and packages have it there: of two files the later one counts, for the list and for an action"""
    (rife.program / 'models/rife-first.gguf').unlink()
    for day in LATER, FIRST:
        rife.model(rife.program / f'models/rife-first-{day.replace("-", "")}.gguf', 'First', day)
    (item,) = rife('model.list')['items']
    assert (item['id'], item['date'], item['removable']) == ('rife-first', LATER, False)
    assert Path(item['file']).name == 'rife-first-20261224.gguf'
    assert rife('device.benchmark', model='rife-first', width=64, height=64, seconds=0.1)['items']


@pytest.mark.skipif(not RELEASED.exists(), reason='needs the released model in models/')
def test_a_download_of_an_earlier_version_has_its_new_name(rife):
    """Known by its content, without the network, by whichever action comes first; what else has the old name stays as it is"""
    old = rife.user / 'rife-4.25.lite-exits.gguf'
    rife.user.mkdir(parents=True)
    shutil.copy(RELEASED, old)
    model = 'rife-4.25-lite-enhanced'
    # The stand-in for the network found the file, and computes nothing right with real weights
    assert rife('device.benchmark', model=model, width=64, height=64, status=1)['code'] == 'wrong_picture'
    assert rife.files() == [f'{model}.gguf'] and not Server.asked
    assert rife.states() == {'rife-first': 'built_in', model: 'installed'}
    shutil.copy(RELEASED, old)  # an earlier program is still in use
    assert rife.states()[model] == 'installed' and rife.files() == [f'{model}.gguf']
    rife.model(old, 'My own', FIRST)
    assert len(rife.states()) == 3 and old.exists()


def test_a_damaged_download_never_becomes_a_model(rife):
    whole = rife.entry('rife-extra')
    for wrong, code in [
        ({'sha256': hashlib.sha256(b'other').hexdigest()}, 'download_damaged'),
        ({'size': whole['size'] - 1}, 'download_damaged'),
        ({'size': whole['size'] + 1}, 'download_damaged'),
        ({'url': f'{rife.address}/cut'}, 'no_connection'),
        ({'url': f'{rife.address}/nothing'}, 'no_connection'),
        ({'size': 10**18}, 'disk_full'),
    ]:
        rife.offer(whole | wrong)
        assert rife('model.download', model='rife-extra', status=1)['code'] == code, wrong
        assert not rife.files()
    # Nor does it harm the one that is there
    rife.offer(whole)
    rife('model.download', model='rife-extra')
    before = (rife.user / 'rife-extra.gguf').read_bytes()
    rife.offer(whole | {'sha256': '0' * 64})
    assert rife('model.download', '--yes', model='rife-extra', status=1)['code'] == 'download_damaged'
    assert (rife.user / 'rife-extra.gguf').read_bytes() == before and len(rife.files()) == 1


def test_a_download_can_be_cancelled(rife):
    rife.offer(rife.entry('rife-extra', url=f'{rife.address}/slow'))
    pipes = dict.fromkeys(('stdin', 'stdout', 'stderr'), subprocess.PIPE)
    p = subprocess.Popen(rife.command('model.download', '--progress', '--watch-stdin', model='rife-extra'), **pipes)
    assert 0 < json.loads(p.stderr.readline())['progress'] < 1
    out, _ = p.communicate(timeout=10)
    assert json.loads(out)['error']['code'] == 'cancelled' and not rife.files()


def test_mirrors_are_tried_in_turn(rife):
    good, wrong = rife.entry('rife-extra')['url'], rife.model(rife.site / 'wrong.gguf', 'Wrong', FIRST, seed=2).name
    rife.offer(rife.entry('rife-extra', url=f'{rife.address}/nothing', mirrors=[f'{rife.address}/{wrong}', good]))
    file = rife('model.download', model='rife-extra')['output']
    assert Path(file).read_bytes() == (rife.site / 'extra.gguf').read_bytes() and len(rife.files()) == 1


@pytest.fixture
def two(rife, monkeypatch):
    """The site with its copies, and GitHub, both of the test: catalogs in `site/files` and `site`, the file of the model under its release"""
    release = 'releases/download/models-1'
    (rife.site / release).mkdir(parents=True)
    (rife.site / 'files/models-1').mkdir(parents=True)
    for folder in (release, 'files/models-1'):
        shutil.copy(rife.site / 'extra.gguf', rife.site / folder)
    rife.offer(rife.entry('rife-extra', url=f'{rife.address}/{release}/extra.gguf'))
    shutil.copy(rife.site / 'models.json', rife.site / 'files')
    monkeypatch.setenv('RIFE_CATALOG', f'{rife.address}/files/models.json {rife.address}/models.json')
    return rife


def test_the_site_is_asked_first(two):
    assert two.states(which='all') == {'rife-first': 'built_in', 'rife-extra': 'available'}
    two('model.download', model='rife-extra')
    assert Server.asked == ['/files/models.json', '/files/models.json', '/files/models-1/extra.gguf']


@pytest.mark.parametrize('wrong', ['no site', 'no answer', 'no catalog', 'no file', 'another file'])
def test_github_has_what_the_site_has_not(two, monkeypatch, wrong):
    files = two.site / 'files'
    silent = socket.create_server(('127.0.0.1', 0))  # takes connections and says nothing
    port = {'no site': 1, 'no answer': silent.getsockname()[1]}.get(wrong)
    if port:
        monkeypatch.setenv('RIFE_CATALOG', f'http://127.0.0.1:{port}/files/models.json {two.address}/models.json')
    elif wrong == 'no catalog':
        (files / 'models.json').write_text('<html>')
    elif wrong == 'no file':
        (files / 'models-1/extra.gguf').unlink()
    else:
        two.model(files / 'models-1/extra.gguf', 'Wrong', FIRST, seed=2)
    begin = time.monotonic()
    file = two('model.download', model='rife-extra')['output']
    assert time.monotonic() - begin < 18  # twice the wait for a site that does not answer
    assert Path(file).read_bytes() == (two.site / 'extra.gguf').read_bytes() and len(two.files()) == 1
    of_site = wrong == 'no catalog'
    assert Server.asked[-1] == ('/files' if of_site else '/releases/download') + '/models-1/extra.gguf'
    silent.close()


def test_the_program_brings_a_copy_of_the_catalog(rife, monkeypatch):
    """For a computer without a network, and for a catalog that it cannot read"""
    copy = json.loads((ROOT / 'models/models.json').read_text(encoding='utf-8'))['models']
    states = {'rife-first': 'built_in'} | {
        m['id']: 'available' if m['minAppVersion'] <= version() else 'needs_newer_program' for m in copy
    }
    many = {'schema': 1, 'models': [rife.entry('../../evil')]}
    for catalog in 'no JSON', '{"models": 1}', '[' * 100000, json.dumps(many), '{"schema": 2, "models": []}':
        (rife.site / 'models.json').write_text(catalog)
        assert rife.states(which='all') == states and 'not_refreshed' in rife('model.list', which='all'), catalog[:40]
    monkeypatch.setenv('RIFE_CATALOG', 'http://127.0.0.1:1/models.json')
    assert rife.states(which='all') == states


def test_the_catalog_may_say_more_than_this_version_knows(rife):
    texts = {'en-US': 'More "blocks" \\ é', 'zh-CN': '更多 \U0001f600'}
    rife.offer(
        rife.entry('rife-extra', description=texts, tags=['recommended', 'new'], benchmarks={'a': [1.5, None, -2]})
    )
    result = rife('model.list', which='all')
    item = result['items'][1]
    assert (item['description'], item['descriptions']) == (texts['en-US'], texts)
    assert item['tags'] == ['recommended', 'new'] and 'not_refreshed' not in result
    assert rife('model.download', model='rife-other', status=2)['code'] == 'model_missing'


def test_the_models_of_the_program_may_be_elsewhere(rife, monkeypatch, tmp_path):
    elsewhere = tmp_path / '模型 é'  # no code page of Windows but UTF-8 has both
    elsewhere.mkdir()
    rife.model(elsewhere / 'rife-other.gguf', 'rife-other', '2026-12-01')
    monkeypatch.setenv('RIFE_MODELS', str(elsewhere))
    assert rife.states() == {'rife-other': 'built_in'}


@pytest.mark.skipif(sys.platform == 'win32', reason='Windows always has it')
def test_without_curl(rife, monkeypatch, tmp_path):
    rife.offer()
    monkeypatch.setenv('PATH', str(tmp_path))
    assert 'curl' in rife('model.list', which='all')['not_refreshed']
    assert rife('model.download', model='rife-4.25-lite-enhanced', status=2)['code'] == 'curl_missing'


def test_a_portable_program_keeps_models_in_its_folder(rife):
    (rife.root / 'kit/user').mkdir()
    file = rife('model.download', model='rife-extra')['output']
    assert Path(file) == rife.root / 'kit/user/models/rife-extra.gguf' and Path(file).exists()
    assert not rife.data.exists()


def test_the_catalog_of_this_repository():
    """Programs in the field read it: it has to stay readable, and every address has to be a file that never changes"""
    catalog = json.loads((ROOT / 'models/models.json').read_text(encoding='utf-8'))
    assert catalog['schema'] == 1 and len({m['id'] for m in catalog['models']}) == len(catalog['models'])
    for m in catalog['models']:
        assert m.keys() - {'mirrors'} == {
            *('id', 'name', 'date', 'tags', 'publisher', 'license', 'url', 'input'),
            *('size', 'sha256', 'minAppVersion', 'description'),
        }
        assert len(m['sha256']) == 64 and m['size'] > 0 and m['description'].keys() == {'en-US', 'zh-CN'}
        assert m['url'].startswith('https://github.com/playeriv65/rife.cpp/releases/download/models-')
        assert re.sub(r'(-\d{8})?\.gguf$', '', m['url'].rsplit('/', 1)[1]) == m['id']


def test_the_swift_package_names_the_default_model():
    default = json.loads((ROOT / 'models/models.json').read_text(encoding='utf-8'))['models'][0]
    text = (ROOT / 'swift/Sources/Rife/Rife.swift').read_text(encoding='utf-8')
    assert f'"{default["url"]}"' in text and f'"{default["sha256"]}"' in text
