"""Compiles the kernels of the CUDA engine: those that kernels.txt names from Slang to C++, then all with nvcc for every generation of GPUs, into kernels.cpp.

python src/engine/cuda/build.py --slangc slangc --nvcc nvcc --out <folder>

Slang puts the parameters of a kernel into a global variable, which a launch would have to write first. Here they become a parameter that every function hands on.
"""

import argparse
import json
import re
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
SHADERS = HERE.parent / 'shaders'
# The first of a generation: its code runs on all others with the same first digits. Turing; Ampere, Ada; Hopper; Blackwell
GENERATIONS = ('75', '80', '90', '120')
# Bytes of parameters. Windows with a GeForce RTX 3070 Ti and driver 576.80 refuses the whole file (200) if one kernel has 8192; 4112 still load
MOST = 4096


def run(*command):
    done = subprocess.run([str(c) for c in command], capture_output=True, text=True, check=False)
    if done.returncode:
        raise SystemExit(f'{" ".join(map(str, command))}\n{done.stdout}{done.stderr}')


def lines(path):
    return [words for line in path.read_text().splitlines() if (words := line.partition('#')[0].split())]


def translated(slangc, words, known, out):
    """A line of kernels.txt: the kernel as C++ in a namespace of its own, and an entry of cuda_kernels()"""
    file, defines = known[words[0]]
    name = '_'.join(words)
    source = SHADERS / f'{file}.slang'
    common = [slangc, source, '-entry', 'main', '-stage', 'compute', '-I', SHADERS, '-O0', '-Wno-41012', *(f'-D{d}' for d in defines)]  # fmt: skip
    vulkan, cuda, code = (out / f'{name}.{s}' for s in ('vulkan.json', 'cuda.json', 'cu'))
    run(*common, '-target', 'spirv', '-profile', 'spirv_1_6', '-reflection-json', vulkan, '-o', out / f'{name}.spv')
    run(*common, '-target', 'cuda', '-DCUDA', '-line-directive-mode', 'none', '-reflection-json', cuda, '-o', code)
    where = {p['name']: p['binding'] for p in json.loads(vulkan.read_text())['parameters']}
    about = json.loads(cuda.read_text())
    constants, slots, args, end = {}, {}, -1, 0
    text = code.read_text()
    for p in about['parameters']:
        at, size = p['binding']['offset'], p['binding']['size']
        if p['type']['kind'] == 'struct' and p['name'] == 'k':  # weights: in constant memory of the module, see MOST
            assert p is about['parameters'][-1], name
            slots[where['k']['index']] = (-1, size)
            text, n = re.subn(
                r'^(struct (?:alignas\(16\) )?GlobalParams_0\n\{[^}]*?)    (\w+) k_0;\n',
                rf'extern "C" __constant__ \2 {name}_weights;\n\1',
                text,
                flags=re.M,
            )
            assert n == 1, name
            text = text.replace('globalParams_0->k_0', f'{name}_weights')
            continue
        end = max(end, at + size)
        kind, index = where[p['name']]['kind'], where[p['name']].get('index', 0)
        if kind == 'pushConstantBuffer':
            args = at
        elif kind == 'specializationConstant':
            constants[index] = at
            if words[1 + index :]:
                text = re.sub(rf'\bglobalParams_0->{p["name"]}_0\b', f'int({words[1 + index]})', text)
        else:
            slots[index] = (at, size)
    end = (end + 15) // 16 * 16
    assert end <= MOST, f'{name}: {end} bytes of parameters'
    lanes_are = -1
    sized = re.search(r'\[numthreads\((\w+), 1, 1\)\]', source.read_text())
    if sized and (constant := re.search(rf'^GROUP_CONSTANT\((\d+), {sized[1]},', source.read_text(), re.M)):
        lanes_are = int(constant[1])
    group = about['entryPoints'][0]['threadGroupSize']
    numbers = ', '.join(str(constants.get(i, -1)) for i in range(max(constants, default=-1) + 1))
    places = ', '.join('{{{}, {}}}'.format(*slots.get(i, (0, 0))) for i in range(max(slots, default=-1) + 1))
    entry = (
        f'{{"{name}", {{{{{", ".join(map(str, group))}}}, {lanes_are}, {end}, {args}, {{{numbers}}}, {{{places}}}}}}},'
    )
    return in_namespace(name, text, bool(about['parameters'])), entry


def in_namespace(name, code, has_parameters):
    code = re.sub(r'#include .*slang-cuda-prelude.h"', '', code)
    code = re.sub(r'extern "C" __constant__ GlobalParams_0 SLANG_globalParams;\n#define globalParams_0 .*\n', '', code)
    code = code.replace('__device__ ', '__device__ __forceinline__ ').replace('tex2DLod<', 'rife_sampled<')
    code = re.sub(r'Slang_CUDA_WMMA::coopMatMulAdd<.*, false>\(', 'rife_matrix_step(', code)
    code = code.replace(
        'struct GlobalParams_0', 'struct alignas(16) GlobalParams_0'
    )  # a launch has to give exactly its size
    if has_parameters:
        functions = set(re.findall(r'^(?:static )?__device__ __forceinline__ [^=;{]*?\b(\w+)\([^;]*\)\n\{', code, re.M))
        for f in functions:
            code = re.sub(rf'\b{f}\(\s*\)', f'{f}(globalParams_0)', code)
            code = re.sub(rf'\b{f}\((?!globalParams_0\))', f'{f}(globalParams_0, ', code)
        header = re.compile(
            rf'^((?:static )?__device__ __forceinline__ [^=;{{]*?\b(?:{"|".join(functions) or "-"})\()globalParams_0\b',
            re.M,
        )
        code = header.sub(r'\1const GlobalParams_0* globalParams_0', code)
    parameter = 'const __grid_constant__ GlobalParams_0 parameters' if has_parameters else ''
    start = 'const GlobalParams_0* const globalParams_0 = &parameters;' if has_parameters else ''
    code, n = re.subn(
        r'extern "C" __global__ void main_0\(\)\s*\{',
        f'extern "C" __global__ void {name}({parameter})\n{{\n{start}',
        code,
    )
    assert n == 1, name
    return f'namespace kernel_{name} {{\n{code}\n}}\n'


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    ap.add_argument('--slangc', required=True, type=Path)
    ap.add_argument('--nvcc', required=True, type=Path)
    ap.add_argument('--generations', nargs='+', default=GENERATIONS, choices=GENERATIONS)
    ap.add_argument('--out', required=True, type=Path)
    a = ap.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)
    known = {name: (file, defines) for name, file, *defines in lines(SHADERS / 'kernels.txt')}
    codes, entries = zip(
        *(translated(a.slangc, words, known, a.out) for words in lines(HERE / 'kernels.txt')), strict=True
    )
    prelude = a.slangc.resolve().parents[1] / 'include/slang-cuda-prelude.h'
    head = f"""#define SLANG_CUDA_ENABLE_HALF 1
#define SLANG_BOUND_CHECK(index, count)
#include "{prelude}"
#include "{HERE / 'slang.h'}"
"""
    everything = a.out / 'kernels.cu'
    everything.write_text(head + ''.join(codes) + f'#include "{HERE / "conv.cu"}"\n#include "{HERE / "encoder.cu"}"\n')
    architectures = [f'-gencode=arch=compute_{g},code=sm_{g}' for g in a.generations]
    fatbin = a.out / 'kernels.fatbin'
    # Division as fast and as exact as in Vulkan
    run(
        a.nvcc,
        '-std=c++17',
        '-O3',
        '-use_fast_math',
        '-w',
        '--threads',
        '4',
        *architectures,
        '-Xfatbin=-compress-all',
        '--fatbin',
        everything,
        '-o',
        fatbin,
    )
    code = fatbin.read_bytes()
    code += bytes(-len(code) % 8)
    words = [f'0x{int.from_bytes(code[i : i + 8], "little"):x}' for i in range(0, len(code), 8)]
    rows = '\n'.join('  ' + ', '.join(words[i : i + 8]) + ',' for i in range(0, len(words), 8))
    (a.out / 'kernels.cpp').write_text(
        f"""#include "kernels.h"

const std::map<std::string, CudaKernel>& cuda_kernels() {{
  static const std::map<std::string, CudaKernel> all = {{
      {(chr(10) + '      ').join(entries)}
  }};
  return all;
}}
extern const uint64_t cuda_code[] = {{
{rows}
}};
"""
    )
    print(f'{len(code) / 1e6:.1f} MB of machine code')


if __name__ == '__main__':
    main()
