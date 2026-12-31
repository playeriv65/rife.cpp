"""Changes updates/engines.json, the signed list by which RIFE Kit finds a newer engine (docs/release.md, "Updates of RIFE Kit").

  python tools/engines.py add <folder with the packages of a release>   that engine, in place of the one before it
  python tools/engines.py remove <version>                              an engine that should not have gone out

{"list": "<JSON>", "signature": "<base64>"}: Ed25519 over the bytes of the text `list`, in one file so that both always belong together. The list has the newest engine of every
interface (the first two numbers of the version), as an installed RIFE Kit takes no other, and the time when it was signed, as it takes no list from before one that it has seen.
The private key, PEM, is in the variable ENGINES_KEY and goes to openssl through a pipe: never on a command line or a disk. Only .github/workflows/engines.yml has it."""

import base64
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import package

LIST = package.ROOT / 'updates/engines.json'


def openssl(data, *arguments):
    """`openssl pkeyutl` over `data`, which it reads from files only"""
    with tempfile.NamedTemporaryFile() as f:
        f.write(data)
        f.flush()
        command = ['openssl', 'pkeyutl', *arguments, '-rawin', '-inkey', '/dev/stdin', '-in', f.name]
        return subprocess.run(command, input=os.environ['ENGINES_KEY'].encode(), capture_output=True)


def sign(data):
    done = openssl(data, '-sign')
    if done.returncode:
        raise SystemExit(f'openssl did not sign: {done.stderr.decode()}')
    return done.stdout


def is_signed(data, signature):
    with tempfile.NamedTemporaryFile() as f:
        f.write(signature)
        f.flush()
        return openssl(data, '-verify', '-sigfile', f.name).returncode == 0


def interface(engine):
    return [int(n) for n in engine['version'].split('.')][:2]


def entry(folder):
    packages, versions = {}, set()
    for system in package.UPDATED:
        (file,) = folder.glob(f'rife.cpp-*-update-{system}{package.ending(system)}')
        version = re.fullmatch(r'rife\.cpp-(\d+\.\d+\.\d+)-update-.*', file.name)[1]
        versions.add(version)
        url = f'{package.REPOSITORY}/releases/download/v{version}/{file.name}'
        data = file.read_bytes()
        packages[system] = {'url': url, 'size': len(data), 'sha256': package.checksum(data)}
    (version,) = versions
    return {'version': version, 'packages': packages}


def present():
    if not LIST.exists():
        return {'signed': 0, 'engines': []}
    file = json.loads(LIST.read_text(encoding='utf-8'))
    # Else whoever can write into the repository would get a signature for what they wrote
    if not is_signed(file['list'].encode(), base64.b64decode(file['signature'])):
        raise SystemExit(f'{LIST} is not signed with this key. To begin a new list, delete that file')
    return json.loads(file['list'])


def write(old, engines):
    signed = max(int(time.time()), old['signed'] + 1)
    text = json.dumps({'schema': 1, 'signed': signed, 'engines': sorted(engines, key=interface)}, indent=1)
    signature = base64.b64encode(sign(text.encode())).decode()
    LIST.parent.mkdir(exist_ok=True)
    LIST.write_text(json.dumps({'list': text, 'signature': signature}, indent=2) + '\n', encoding='utf-8')
    print(text)


def add(folder):
    old, new = present(), entry(Path(folder))
    write(old, [*(e for e in old['engines'] if interface(e) != interface(new)), new])


def remove(version):
    old = present()
    rest = [e for e in old['engines'] if e['version'] != version]
    if len(rest) == len(old['engines']):
        raise SystemExit(f'{LIST} has no engine {version}')
    write(old, rest)


if __name__ == '__main__':
    step, given = sys.argv[1:]
    {'add': add, 'remove': remove}[step](given)
