"""An SPDX document for every file of a release, which the workflows attest beside its provenance.

  python tools/sbom.py <folder with the files> <folder for the documents>

What a document lists is found in the bytes of the file itself, through the archives in it: what was linked in is there, what only the build had is not. A part
without a mark of its own, such as the little that a compiler adds, is not listed. Every name here is one of NOTICE (tests/test_sbom.py)."""

import datetime
import io
import json
import re
import sys
import tarfile
import zipfile
from pathlib import Path
from typing import NamedTuple

import package

ROOT = Path(__file__).resolve().parents[1]
ELF, PE, WASM = b'\x7fELF', b'MZ', b'\0asm'
MACH = b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe\0\0', b'!<arch>\n'  # also the static libraries of an XCFramework
NATIVE = ELF, PE, WASM, *MACH


class Component(NamedTuple):
    name: str  # as NOTICE has it
    license: str  # SPDX
    source: str
    member: str  # a pattern for the name of a file in the archive
    magic: tuple = ()  # it has to be a program or library of one of these; empty: any file
    marks: tuple = ()  # and hold one of these bytes; empty: the name and the kind are enough
    version: str = ''


def pinned(file, pattern):
    return re.search(pattern, (ROOT / file).read_text(encoding='utf-8'))[1]


COMPONENTS = (
    Component('Practical-RIFE', 'MIT', 'https://github.com/hzwer/Practical-RIFE', r'.*\.gguf'),
    Component('libwebp', 'BSD-3-Clause', 'https://github.com/webmproject/libwebp', '.*', NATIVE, (b'WEBPVP8',),
              pinned('cmake/pictures.cmake', r'set\(RIFE_WEBP ([0-9.]+)\)')),
    Component('stb', 'MIT OR Unlicense', 'https://github.com/nothings/stb', '.*', NATIVE, (b'unknown image type',),
              pinned('cmake/pictures.cmake', r'set\(RIFE_STB (\w+)\)')),
    # libc++, libc++abi and libunwind. A Mac and Windows have their own
    Component('LLVM', 'Apache-2.0 WITH LLVM-exception', 'https://github.com/llvm/llvm-project', '.*', (ELF,),
              (b'NSt3__1', b'NSt6__ndk1')),
    Component('LLVM', 'Apache-2.0 WITH LLVM-exception', 'https://github.com/llvm/llvm-project', r'.*librife_dsp_\w+\.so', (ELF,)),
    Component('Vulkan-Headers', 'Apache-2.0', 'https://github.com/KhronosGroup/Vulkan-Headers', '.*', NATIVE, (b'vkGetInstanceProcAddr',),
              pinned('cmake/shaders.cmake', r'rife_download\(vulkan-headers-([0-9.]+)')),
    Component('VapourSynth', 'LGPL-2.1-or-later', 'https://github.com/vapoursynth/vapoursynth', '.*', NATIVE, (b'VapourSynthPluginInit2',)),
    Component('FastRPC', 'BSD-3-Clause', 'https://github.com/qualcomm/fastrpc', '.*', (ELF,), (b'libcdsprpc',)),
    Component('Mediabunny', 'MPL-2.0', 'https://github.com/Vanilagy/mediabunny', r'(.*/)?mediabunny\.js',
              version=pinned('NOTICE', r'Mediabunny (\d+\.\d+\.\d+)')),
    # musl, libc++ and compiler-rt as Emscripten builds them in
    Component('Emscripten', 'MIT', 'https://github.com/emscripten-core/emscripten', r'.*\.wasm', (WASM,)),
    # The runtime of C and C++, linked into every file for Windows
    Component('Microsoft Visual C++', 'LicenseRef-Microsoft-Visual-Studio', 'https://visualstudio.microsoft.com/license-terms/', r'.*\.(exe|dll|pyd)', (PE,)),
)  # fmt: skip
ARCHIVES = '.zip', '.whl', '.aar', '.apk', '.jar'
TARS = '.tar.gz', '.tgz', '.tar'


def members(name, data):
    """The files in a file, through every archive in it, as (name, bytes); the file itself if it is none"""
    if name.endswith(ARCHIVES):
        with zipfile.ZipFile(io.BytesIO(data)) as z:
            for entry in z.namelist():
                yield from members(entry, z.read(entry))
    elif name.endswith(TARS):
        with tarfile.open(fileobj=io.BytesIO(data)) as t:
            for entry in t:
                if entry.isfile():
                    yield from members(entry.name, t.extractfile(entry).read())
    else:
        yield name, data


def holds(component, name, data):
    return (
        re.fullmatch(component.member, name) is not None
        and (not component.magic or data.startswith(component.magic))
        and (not component.marks or any(mark in data for mark in component.marks))
    )


def document(file, created):
    data = file.read_bytes()
    found = {}
    for name, content in members(file.name, data):
        found.update({c.name: c for c in COMPONENTS if holds(c, name, content)})

    def part(spdx_id, name, license, source, **more):
        return {
            'SPDXID': spdx_id,
            'name': name,
            'downloadLocation': source,
            'filesAnalyzed': False,
            'licenseConcluded': 'NOASSERTION',
            'licenseDeclared': license,
            'copyrightText': 'NOASSERTION',
            **more,
        }

    model = found.pop('Practical-RIFE') if file.suffix == '.gguf' else None
    sha = package.checksum(data)
    parts = [
        part(f'SPDXRef-{re.sub(r"[^A-Za-z0-9.-]", "-", c.name)}', c.name, c.license, c.source, **({'versionInfo': c.version} if c.version else {}))
        for _, c in sorted(found.items())
    ]  # fmt: skip
    ours = part('SPDXRef-file', 'rife.cpp', 'Apache-2.0', package.REPOSITORY, versionInfo=package.version(), packageFileName=file.name,
                checksums=[{'algorithm': 'SHA256', 'checksumValue': sha}])  # fmt: skip
    if 'VapourSynth' in found:
        # The plugin, its built-in engine and the mpv-lazy scripts travel together, also in the Windows update.
        choice = 'Apache-2.0 OR GPL-2.0-or-later'
        if '-mpv-' in file.name:
            ours['licenseDeclared'] = choice
        elif '-update-' in file.name:
            parts.append(part('SPDXRef-plugin', 'VapourSynth plugin', choice, package.REPOSITORY))
    if model:
        ours.update(
            name=file.name,
            licenseDeclared=model.license,
            downloadLocation=f'{package.REPOSITORY}/releases/download/{package.tag()}/{file.name}',
        )
        del ours['versionInfo']
    text = {
        'spdxVersion': 'SPDX-2.3',
        'dataLicense': 'CC0-1.0',
        'SPDXID': 'SPDXRef-DOCUMENT',
        'name': file.name,
        'documentNamespace': f'{package.REPOSITORY}/spdx/{file.name}/{sha}',
        'creationInfo': {'created': created, 'creators': ['Tool: rife.cpp-tools-sbom.py']},
        'packages': [ours, *parts],
        'relationships': [
            {
                'spdxElementId': 'SPDXRef-DOCUMENT',
                'relationshipType': 'DESCRIBES',
                'relatedSpdxElement': 'SPDXRef-file',
            },
            *(
                {'spdxElementId': 'SPDXRef-file', 'relationshipType': 'CONTAINS', 'relatedSpdxElement': p['SPDXID']}
                for p in parts
            ),
        ],
    }
    if any(c.license.startswith('LicenseRef-') for c in found.values()):
        text['hasExtractedLicensingInfos'] = [
            {'licenseId': c.license, 'extractedText': f'The license terms of {c.name}: {c.source}'}
            for _, c in sorted(found.items())
            if c.license.startswith('LicenseRef-')
        ]
    return text


def write(files, out):
    out.mkdir(parents=True, exist_ok=True)
    created = datetime.datetime.now(datetime.UTC).strftime('%Y-%m-%dT%H:%M:%SZ')
    for file in sorted(p for p in files.iterdir() if p.is_file()):
        said = document(file, created)
        (out / f'{file.name}.spdx.json').write_text(json.dumps(said, indent=1) + '\n', encoding='utf-8', newline='\n')
        print(f'| {file.name} | {", ".join(p["name"] for p in said["packages"][1:]) or "-"} |')


if __name__ == '__main__':
    write(*map(Path, sys.argv[1:]))
