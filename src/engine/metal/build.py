"""Compiles the kernels of the Metal engine: those that kernels.txt names from Slang to Metal's language, then all of them with Apple's compiler to one library in kernels.cpp.

python src/engine/metal/build.py --slangc slangc --out <folder> [--sdk macosx] [--target air64-apple-macos13.0] [--source-only]

--source-only: without Apple's compiler, which there is on a Mac only; for a look at the sources and for the tests on other systems.
"""

import argparse
import json
import os
import re
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
SHADERS = HERE.parent / 'shaders'
OWN = ('conv', 'encoder')


def run(*command):
    done = subprocess.run([str(c) for c in command], capture_output=True, text=True, check=False)
    if done.returncode:
        raise SystemExit(f'{" ".join(map(str, command))}\n{done.stdout}{done.stderr}')


def lines(path):
    return [words for line in path.read_text().splitlines() if (words := line.partition('#')[0].split())]


def translated(slangc, name, file, defines, out):
    """Writes the kernel in Metal's language, and returns its entry of metal_kernels()"""
    common = [slangc, SHADERS / f'{file}.slang', '-entry', 'main', '-stage', 'compute', '-I', SHADERS, '-O0', '-Wno-41012', *(f'-D{d}' for d in defines)]  # fmt: skip
    vulkan, metal, code = (out / f'{name}.{s}' for s in ('vulkan.json', 'metal.json', 'metal'))
    run(*common, '-target', 'spirv', '-profile', 'spirv_1_6', '-reflection-json', vulkan, '-o', out / f'{name}.spv')
    run(*common, '-target', 'metal', '-DMETAL', '-line-directive-mode', 'none', '-reflection-json', metal, '-o', code)
    slots = {p['name']: p['binding'] for p in json.loads(vulkan.read_text())['parameters']}
    about = json.loads(metal.read_text())
    places = {}
    for p in about['parameters']:
        if slots[p['name']]['kind'] == 'descriptorTableSlot':
            (place,) = {
                b['index'] for b in p.get('bindings', [p.get('binding')])
            }  # a texture has the number of its sampler
            places[slots[p['name']].get('index', 0)] = place
        elif slots[p['name']]['kind'] == 'pushConstantBuffer':
            assert p['binding']['index'] == 0, name  # the arguments are the first buffer
    text = code.read_text()
    text, n = re.subn(r'\[\[kernel\]\] void main_0\(', f'[[kernel]] void {name}(', text)
    assert n == 1, name
    code.write_text(re.sub(r'^(?=[A-Za-z]\w* (?:thread\* )?\w+\([^;]*\)\n\{)', 'static ', text, flags=re.M))
    group = ', '.join(map(str, about['entryPoints'][0]['threadGroupSize']))
    return f'{{"{name}", {{{{{group}}}, {{{", ".join(str(places.get(i, -1)) for i in range(max(places, default=-1) + 1))}}}}}}},'


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    ap.add_argument('--slangc', required=True, type=Path)
    ap.add_argument('--out', required=True, type=Path)
    ap.add_argument('--sdk', default='macosx', help='or iphoneos, iphonesimulator')
    ap.add_argument('--target', default='air64-apple-macos13.0')
    ap.add_argument('--source-only', action='store_true')
    a = ap.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)
    known = {
        name: (file, [d for d in defines if d != 'ALSO_FP32'])
        for name, file, *defines in lines(SHADERS / 'kernels.txt')
    }
    names = [name for (name,) in lines(HERE / 'kernels.txt')]
    # Network::head chooses rows at launch. Metal needs a separate function for each group size.
    for name in names.copy():
        file, defines = known[name]
        if file == 'head':
            names.append(name + '_small')
            known[name + '_small'] = file, [*defines, 'SMALL_HEAD']
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        entries = list(pool.map(lambda name: translated(a.slangc, name, *known[name], a.out), names))
        if a.source_only:
            return
        metal = ['xcrun', '-sdk', a.sdk, 'metal', '-target', a.target, '-std=metal3.0', '-O2', '-Wno-unused-variable']
        sources = [a.out / f'{name}.metal' for name in names] + [HERE / f'{name}.metal' for name in OWN]
        parts = [a.out / f'{source.stem}.air' for source in sources]
        done = [pool.submit(run, *metal, '-c', source, '-o', part) for source, part in zip(sources, parts, strict=True)]
    if failed := [str(d.exception()) for d in done if d.exception()]:
        raise SystemExit('\n'.join(failed))
    library = a.out / 'rife.metallib'
    run('xcrun', '-sdk', a.sdk, 'metallib', *parts, '-o', library)
    code = library.read_bytes()
    padded = code + bytes(-len(code) % 8)
    words = [f'0x{int.from_bytes(padded[i : i + 8], "little"):x}' for i in range(0, len(padded), 8)]
    rows = '\n'.join('  ' + ', '.join(words[i : i + 8]) + ',' for i in range(0, len(words), 8))
    (a.out / 'kernels.cpp').write_text(
        f"""#include "kernels.h"

const std::map<std::string, MetalKernel>& metal_kernels() {{
  static const std::map<std::string, MetalKernel> all = {{
      {(chr(10) + '      ').join(entries)}
  }};
  return all;
}}
extern const uint64_t metal_library[] = {{
{rows}
}};
extern const size_t metal_library_bytes = {len(code)};
"""
    )
    print(f'{len(code) / 1e6:.2f} MB of kernels')


if __name__ == '__main__':
    main()
