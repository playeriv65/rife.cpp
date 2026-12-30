"""tools/engines.py: the signed list of engines, by which RIFE Kit updates its engine."""

import base64
import hashlib
import json
import shutil
import subprocess

import engines
import package
import pytest

pytestmark = pytest.mark.skipif(not shutil.which('openssl'), reason='needs openssl')


def openssl(*arguments):
    subprocess.run(['openssl', *map(str, arguments)], check=True, capture_output=True)


@pytest.fixture
def release(tmp_path, monkeypatch):
    openssl('genpkey', '-algorithm', 'ed25519', '-out', tmp_path / 'key.pem')
    openssl('pkey', '-in', tmp_path / 'key.pem', '-pubout', '-out', tmp_path / 'public.pem')
    (tmp_path / 'release').mkdir()

    def make(version):
        monkeypatch.setattr(package, 'version', lambda: version)
        for system in package.UPDATED:
            (tmp_path / 'release' / package.update_file(system)).write_text(f'{version} for {system}')
        engines.write(tmp_path / 'release', tmp_path / 'key.pem', tmp_path / 'engines.json')
        return json.loads((tmp_path / 'engines.json').read_text())

    return make


def test_the_newest_of_every_interface_is_in_the_list(release):
    for version in ('0.2.3', '0.3.0', '0.2.4'):
        signed = release(version)
    listed = json.loads(signed['list'])
    assert [e['version'] for e in listed['engines']] == ['0.2.4', '0.3.0']
    of = listed['engines'][0]['packages']['windows-x64']
    data = b'0.2.4 for windows-x64'
    assert of == {
        'url': 'https://github.com/playeriv65/rife.cpp/releases/download/v0.2.4/rife.cpp-0.2.4-update-windows-x64.zip',
        'size': len(data),
        'sha256': hashlib.sha256(data).hexdigest(),
    }


def test_the_signature_is_of_the_list(release, tmp_path):
    signed = release('0.2.3')
    (tmp_path / 'list').write_text(signed['list'])
    (tmp_path / 'signature').write_bytes(base64.b64decode(signed['signature']))
    verify = (
        'pkeyutl',
        '-verify',
        '-rawin',
        '-pubin',
        '-inkey',
        tmp_path / 'public.pem',
        '-sigfile',
        tmp_path / 'signature',
    )
    openssl(*verify, '-in', tmp_path / 'list')
    (tmp_path / 'list').write_text(signed['list'].replace('0.2.3', '0.2.9'))
    with pytest.raises(subprocess.CalledProcessError):
        openssl(*verify, '-in', tmp_path / 'list')
