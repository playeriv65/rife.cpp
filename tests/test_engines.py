"""tools/engines.py: the signed list of engines, by which RIFE Kit updates its engine."""

import base64
import hashlib
import json
import os
import shutil
import subprocess

import engines
import pytest

UPDATES = {'windows-x64': 'zip', 'linux-x64': 'tar.gz'}

pytestmark = pytest.mark.skipif(
    os.name == 'nt' or not shutil.which('openssl'),
    reason='needs openssl and /dev/stdin, as on Linux, where the workflow signs',
)


def openssl(*arguments):
    return subprocess.run(['openssl', *map(str, arguments)], check=True, capture_output=True, text=True).stdout


@pytest.fixture
def release(tmp_path, monkeypatch):
    monkeypatch.setattr(engines, 'LIST', tmp_path / 'updates/engines.json')
    monkeypatch.setenv('ENGINES_KEY', openssl('genpkey', '-algorithm', 'ed25519'))

    def make(version):
        folder = tmp_path / version
        folder.mkdir()
        for system, suffix in UPDATES.items():
            name = f'rife.cpp-{version}-update-{system}.{suffix}'
            (folder / name).write_text(f'{version} for {system}')
        engines.add(folder)
        return listed()

    return make


def listed():
    return json.loads(json.loads(engines.LIST.read_text())['list'])


def test_old_kits_refuse_the_new_level_names(release):
    assert release('0.2.4')['schema'] == 2


def test_the_newest_of_every_interface_is_in_the_list(release):
    times = [release(version)['signed'] for version in ('0.2.3', '0.3.0', '0.2.4')]
    assert times == sorted(set(times)), 'RIFE Kit tells by it which one is later'
    now = listed()['engines']
    assert [e['version'] for e in now] == ['0.2.4', '0.3.0']
    for system, suffix in UPDATES.items():
        data = f'0.2.4 for {system}'.encode()
        assert now[0]['packages'][system] == {
            'url': f'https://github.com/playeriv65/rife.cpp/releases/download/v0.2.4/rife.cpp-0.2.4-update-{system}.{suffix}',
            'size': len(data),
            'sha256': hashlib.sha256(data).hexdigest(),
        }


def test_an_engine_can_be_withdrawn(release):
    before = release('0.2.3')
    with pytest.raises(SystemExit, match='no engine'):
        engines.remove('0.2.4')
    engines.remove('0.2.3')
    assert listed()['engines'] == [] and listed()['signed'] > before['signed']


def test_the_signature_is_of_the_list(release, tmp_path, monkeypatch):
    release('0.2.3')
    signed = json.loads(engines.LIST.read_text())
    (tmp_path / 'key.pem').write_text(engines.os.environ['ENGINES_KEY'])
    openssl('pkey', '-in', tmp_path / 'key.pem', '-pubout', '-out', tmp_path / 'public.pem')
    (tmp_path / 'list').write_text(signed['list'])
    (tmp_path / 'signature').write_bytes(base64.b64decode(signed['signature']))
    verify = ('pkeyutl', '-verify', '-rawin', '-pubin', '-inkey', tmp_path / 'public.pem')
    openssl(*verify, '-sigfile', tmp_path / 'signature', '-in', tmp_path / 'list')
    (tmp_path / 'list').write_text(signed['list'].replace('0.2.3', '0.2.9'))
    with pytest.raises(subprocess.CalledProcessError):
        openssl(*verify, '-sigfile', tmp_path / 'signature', '-in', tmp_path / 'list')


def test_what_somebody_else_wrote_into_the_list_is_never_signed(release, monkeypatch):
    release('0.3.0')
    ours = engines.LIST.read_text()
    engines.LIST.write_text(ours.replace('0.3.0', '0.4.0'))
    with pytest.raises(SystemExit, match='not signed'):
        release('0.2.3')
    engines.LIST.write_text(ours)
    monkeypatch.setenv('ENGINES_KEY', openssl('genpkey', '-algorithm', 'ed25519'))
    with pytest.raises(SystemExit, match='not signed'):
        release('0.2.4')
    assert engines.LIST.read_text() == ours


def test_a_wrong_key_is_not_told(release, monkeypatch):
    monkeypatch.setenv('ENGINES_KEY', 'a secret with a mistake')
    with pytest.raises(SystemExit) as failed:
        release('0.2.3')
    assert 'a secret' not in str(failed.value) and not engines.LIST.exists()
