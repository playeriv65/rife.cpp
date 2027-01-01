"""tools/sbom.py: the SPDX document of every file of a release, from what lies in it."""

import hashlib
import io
import json
import tarfile
import zipfile

import pytest
import sbom
from conftest import ROOT


def zipped(**members):
    data = io.BytesIO()
    with zipfile.ZipFile(data, 'w') as z:
        for name, content in members.items():
            z.writestr(name.replace('__', '/').replace('_dot_', '.'), content)
    return data.getvalue()


def holds(tmp_path, name, data):
    (tmp_path / 'files').mkdir(exist_ok=True)
    (tmp_path / 'files' / name).write_bytes(data)
    sbom.write(tmp_path / 'files', tmp_path / 'sboms')
    said = json.loads((tmp_path / 'sboms' / f'{name}.spdx.json').read_text())
    described, *parts = said['packages']
    assert described['packageFileName'] == name
    assert described['checksums'] == [{'algorithm': 'SHA256', 'checksumValue': hashlib.sha256(data).hexdigest()}]
    assert [r['relatedSpdxElement'] for r in said['relationships'][1:]] == [p['SPDXID'] for p in parts]
    return {p['name'] for p in parts}


@pytest.mark.parametrize(
    'member, content, found',
    [
        ('lib__librife_dot_so', b'\x7fELF NSt3__1 vkGetInstanceProcAddr', {'LLVM', 'Vulkan-Headers'}),
        ('jni__librife_jni_dot_so', b'\x7fELF NSt6__ndk1', {'LLVM'}),
        ('lib__librife_dot_dylib', b'\xcf\xfa\xed\xfe NSt3__1', set()),  # the C++ of the system
        ('rife_dot_exe', b'MZ WEBPVP8 unknown image type', {'libwebp', 'stb', 'Microsoft Visual C++'}),
        ('plugin__rifecpp_dot_so', b'\x7fELF VapourSynthPluginInit2', {'VapourSynth'}),
        ('dist__mediabunny_dot_js', b'export', {'Mediabunny'}),
        ('dist__plan_dot_wasm', b'\0asm', {'Emscripten'}),
        ('models__a_dot_gguf', b'GGUF', {'Practical-RIFE'}),
        ('cli_dot_md', b'vkGetInstanceProcAddr', set()),  # a text is not linked with anything
    ],
)
def test_names_what_lies_in_an_archive(tmp_path, member, content, found):
    assert holds(tmp_path, 'package.zip', zipped(**{member: content})) == found


def test_looks_into_tar_and_into_archives_inside(tmp_path):
    inner = zipped(librife_jni_dot_so=b'\x7fELF NSt6__ndk1')
    data = io.BytesIO()
    with tarfile.open(fileobj=data, mode='w:gz') as t:
        entry = tarfile.TarInfo('a/rife.aar')
        entry.size = len(inner)
        t.addfile(entry, io.BytesIO(inner))
    assert holds(tmp_path, 'package.tar.gz', data.getvalue()) == {'LLVM'}


def test_every_component_is_one_that_notice_names():
    notice = (ROOT / 'NOTICE').read_text(encoding='utf-8')
    assert [c.name for c in sbom.COMPONENTS if c.name not in notice] == []


def test_the_standalone_model_keeps_its_own_license(tmp_path):
    model = tmp_path / 'rife.gguf'
    model.write_bytes(b'GGUF')
    (entry,) = sbom.document(model, '2027-01-01T00:00:00Z')['packages']
    assert entry['licenseDeclared'] == 'MIT'


def test_plugin_license_stays_with_the_plugin_in_an_update(tmp_path):
    plugin = b'MZ VapourSynthPluginInit2'
    license = 'Apache-2.0 OR GPL-2.0-or-later'
    archive = tmp_path / 'rife.cpp-0.2.4-mpv-windows-x64.zip'
    archive.write_bytes(zipped(rifecpp_dot_dll=plugin, models__a_dot_gguf=b'GGUF'))
    ours, *parts = sbom.document(archive, '2027-01-01T00:00:00Z')['packages']
    assert ours['licenseDeclared'] == license
    licenses = {p['name']: p['licenseDeclared'] for p in parts}
    assert licenses['Practical-RIFE'] == 'MIT'
    assert licenses['VapourSynth'] == 'LGPL-2.1-or-later'

    update = tmp_path / 'rife.cpp-0.2.4-update-windows-x64.zip'
    update.write_bytes(zipped(rife_dot_exe=b'MZ', players__rifecpp_dot_dll=plugin, players__rife_dot_lua=b''))
    ours, *parts = sbom.document(update, '2027-01-01T00:00:00Z')['packages']
    assert ours['licenseDeclared'] == 'Apache-2.0'
    assert {p['name']: p['licenseDeclared'] for p in parts}['VapourSynth plugin'] == license
