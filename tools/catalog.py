"""Enters model files into models/models.json, the catalog that installed programs read (docs/release.md).

python tools/catalog.py models-20261223 models/rife-x-20261223.gguf ...     the release of this repository that has the files
  --program 0.2.0     the oldest version of rife.cpp that can run them; default: the present one

What the file says goes into the entry. Name, tags, publisher, mirrors and descriptions are written by hand and stay as they are."""

import argparse
import hashlib
import json
import re
from pathlib import Path

import gguf

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / 'models/models.json'


def facts(file, id, url, program):
    fields = gguf.GGUFReader(file).fields
    value = lambda key: fields[key].contents()
    return {
        'id': id,
        'name': value('general.name'),
        'date': value('rife.date'),
        'tags': ['unfinished'] if value('rife.unfinished') else [],
        'license': value('general.license'),
        'url': url,
        'size': file.stat().st_size,
        'sha256': hashlib.sha256(file.read_bytes()).hexdigest(),
        'minAppVersion': program,
        # RIFE Kit in a browser does not list those that see RGB
        'input': value('rife.input') if 'rife.input' in fields else 'luma',
        'description': {'en-US': value('general.description')},
    }


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('release')
    ap.add_argument('files', type=Path, nargs='+')
    ap.add_argument('--program')
    a = ap.parse_args()
    present = '.'.join(re.findall(r'^#define RIFE_VERSION_[A-Z]+ (\d+)$', (ROOT / 'include/rife.h').read_text(), re.M))
    catalog = json.loads(CATALOG.read_text(encoding='utf-8'))
    models = {m['id']: m for m in catalog['models']}
    for file in a.files:
        id = re.fullmatch(r'(rife-.+?)(-\d{8})?\.gguf', file.name)[1]
        url = f'https://github.com/playeriv65/rife.cpp/releases/download/{a.release}/{file.name}'
        old = models.get(id, {})
        by_hand = {key: old[key] for key in ('name', 'tags', 'publisher', 'mirrors', 'description') if key in old}
        models[id] = facts(file, id, url, a.program or present) | by_hand
    catalog['models'] = list(models.values())
    CATALOG.write_text(json.dumps(catalog, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')


if __name__ == '__main__':
    main()
