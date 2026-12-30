"""Enters a published release into updates/engines.json, the signed list by which RIFE Kit finds a newer engine (docs/release.md, "Updates of RIFE Kit").

  python tools/engines.py <folder with the files of the release> <private key, PEM>

{"list": "<JSON>", "signature": "<base64>"}: Ed25519 over the bytes of the text `list`, in one file so that both always belong together. The list has the newest engine of every
interface (the first two numbers of the version), as an installed RIFE Kit takes no other. The key never comes near GitHub. Needs openssl."""

import base64
import json
import subprocess
import sys
import tempfile
from pathlib import Path

import package

LIST = package.ROOT / 'updates/engines.json'


def numbers(version):
    return [int(n) for n in version.split('.')]


def sign(data, key):
    with tempfile.NamedTemporaryFile() as f:  # openssl reads what it signs at once from files only
        f.write(data)
        f.flush()
        command = ['openssl', 'pkeyutl', '-sign', '-rawin', '-inkey', key, '-in', f.name]
        return subprocess.run(command, check=True, capture_output=True).stdout


def entry(folder):
    def of(system):
        name = package.update_file(system)
        data = (folder / name).read_bytes()
        url = f'{package.REPOSITORY}/releases/download/{package.tag()}/{name}'
        return {'url': url, 'size': len(data), 'sha256': package.checksum(data)}

    return {'version': package.version(), 'packages': {system: of(system) for system in package.UPDATED}}


def write(folder, key, to=LIST):
    new = entry(folder)
    old = json.loads(json.loads(to.read_text(encoding='utf-8'))['list'])['engines'] if to.exists() else []
    interface = lambda e: numbers(e['version'])[:2]
    engines = sorted([*(e for e in old if interface(e) != interface(new)), new], key=interface)
    text = json.dumps({'schema': 1, 'engines': engines}, indent=1)
    signature = base64.b64encode(sign(text.encode(), key)).decode()
    to.parent.mkdir(exist_ok=True)
    to.write_text(json.dumps({'list': text, 'signature': signature}, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    write(Path(sys.argv[1]), sys.argv[2])
