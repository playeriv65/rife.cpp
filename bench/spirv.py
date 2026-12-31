"""Validate the modules of the Linux lint build, including the packed copies after Vulkan's rewrites."""

import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from itertools import product
from pathlib import Path
from tempfile import TemporaryDirectory

FP16_ONLY = ('conv_', 'conv8_', 'sum_', 'places_', 'input8_', 'reduce8_', 'b4_', 'enc', 'plain_') + (
    'probe_mm',
    'probe_mad16_',
    'any_',
    'images_',
)
ARITHMETIC = ('IAdd', 'ISub', 'IMul', 'BitwiseAnd', 'BitwiseOr')
COMPARE = ('IEqual', 'INotEqual', 'SGreaterThan', 'SGreaterThanEqual', 'SLessThan')
GROUP_ID = {'plain': 1, 'any': 1, 'b4': 2, 'correct': 4, 'conv': 0, 'conv8': 0, 'sum': 0, 'probe': 0}


def specializations(path):
    """Check the complete set of *uses*, including driver- and model-dependent SpecIds.

    Vulkan::compile writes only LocalSize. Numeric values in instructions do not change their types.
    The only variable dimensions are direct, positive lane counts and shared array lengths. In constant
    expressions division needs a nonzero divisor and shifts need an in-range count. Reject new uses here
    until their domains are known. Also send concrete pipeline constants through the adapter and freeze them.
    """
    name = path.stem.removeprefix('rgb_').removesuffix('_fp32_only')
    lines = subprocess.check_output(['spirv-dis', '--raw-id', path], text=True).splitlines()
    ids, known, defaults = {}, {}, {}
    minus_eight = None
    local = []
    for line in lines:
        match line.split():
            case ['OpDecorate', ref, 'SpecId', index]:
                ids[ref] = int(index)
            case [ref, '=', 'OpConstant', _, value]:
                known[ref] = value
            case [ref, '=', 'OpSpecConstant', _, value]:
                defaults[ids[ref]] = int(value)
            case [ref, '=', 'OpSpecConstantOp', _, op, a, b]:
                if op in ('SDiv', 'SRem'):
                    if b not in known:
                        # conv_shared: GROUP and MT. Sampling: PIXELS per word.
                        assert (name.startswith('conv_shared_') and ids[b] in (0, 2)) or (
                            (name == 'output' or name.startswith('beside_')) and ids[b] == 4
                        ), (name, line)
                    else:
                        assert int(known[b]) > 0
                elif op.startswith('Shift'):
                    if b in known:
                        assert 0 <= int(known[b]) < 32
                    else:
                        assert name.startswith('system_output') and (ids.get(b) == 3 or b == minus_eight)
                elif op not in ARITHMETIC + COMPARE:
                    raise ValueError((name, line))
                if op == 'ISub' and ids.get(a) == 3 and known.get(b) == '8':
                    minus_eight = ref
            case [_, '=', 'OpTypeArray', _, length] if length not in known:
                # THREADS in head, SUMS in plain/any and conv or SHARED_SIZE in conv_shared.
                assert ids[length] == (
                    3 if name.startswith('b4_') else 6 if name.startswith(('plain_', 'any_')) else 7
                ), (name, line)
            case ['OpExecutionModeId', _, 'LocalSizeId', *dims]:
                local = dims
            case [_, '=', 'OpSpecConstantOp', *_]:
                raise ValueError((name, line))
    for d in local:
        if d not in known:
            # All dimensions are direct SpecIds, never expressions. Check which host argument is used.
            assert ids[d] == GROUP_ID[name.split('_')[0]], (name, d)
    if not ids:
        return [()]
    if name.startswith('probe_'):
        return [(), (128,), (256,)]
    if name.startswith('b4_'):
        return [(), (1, 4, 8, 128), (2, 4, 16, 256)]
    if name.startswith('correct'):
        return [(), (1, 0, 0, 1, 128), (0, 1, 1, 0, 256)]
    if name.startswith('system_output'):
        return [(), *((2126, 722, 0, bits, 0) for bits in range(8, 17))]
    if name.startswith('beside_') or name == 'output':
        return [(), (0, 0, 0, 0, 2, 1, 0), (0, 0, 0, 0, 4, 1, 0)]
    if name.startswith('plain_'):
        # Network::plain: across is 1..16 or 32, parts a power of two. Extra output tiles only up to 128 lanes.
        sizes = set(range(1, 129)) | {x * p for x in range(1, 17) for p in (16, 32)}
        return [(), *((8, g, 1, g, 1, 0, g * (4 if 'features' in name else 8) if g > 1 else 1) for g in sorted(sizes))]
    if name.startswith('any_'):  # lab search, not in the library
        return [(), (8, 32, 32, 1, 1, 1, 1, 0, 0), (8, 128, 8, 8, 2, 0, 1024, 0, 0)]
    if name.startswith('conv_shared_'):
        if name.endswith(('head', 'cells')):
            return [(), (256, 2, 1, 4, 4, 1, 4, 1485, 2)]
        return [(), *((32 * w, 2, mt, 4, 8, 0, 0, 972, 2) for mt in (1, 2, 4) for w in range(2, 9))]
    if name.startswith(('conv_', 'conv8_')) and not name.endswith('_64x64'):
        # Network::matrix clamps waves to device limits and can raise them for very wide maps.
        lanes = 8 if name.endswith('_8x8') else 16 if name.endswith('_8x16') else 32
        return [
            (),
            *((g, 1, 4, 0, 0, 0, 1, 1, 0) for g in range(lanes, 1025, lanes)),
            (8 * lanes, 2, 4, 0, 0, 0, 8, 4096, 0),
        ]
    return [(), tuple(defaults.get(i, 0) for i in range(max(defaults) + 1))]


def check(job):
    path, target, values = job
    validate = ['spirv-val', '--target-env', target]
    if path.suffix == '.spv':
        # Slang emits LocalSizeId even for Vulkan 1.1. The engine replaces it before creating the module.
        validate += ['--allow-localsizeid']
    subprocess.run([*validate, path], check=True)
    if values:
        spec = ' '.join(f'{i}:{v}' for i, v in enumerate(values))
        freeze = ['--set-spec-const-default-value', spec, '--freeze-spec-const', '--fold-spec-const-op-composite']
        code = subprocess.check_output(['spirv-opt', *freeze, path, '-o', '-'])
        if subprocess.run([*validate, '-'], input=code).returncode:
            raise ValueError((path, target, values))


def main():
    jobs = []
    with TemporaryDirectory() as tmp:
        with subprocess.Popen(
            [Path(sys.argv[1]).resolve()], cwd=tmp, text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE
        ) as writer:
            count = int(writer.stdout.readline())
            files = sorted(Path(tmp).glob('*.spv'))
            assert count == len(files) > 0
            for file in files:
                name = file.stem
                version = int.from_bytes(file.read_bytes()[4:8], 'little')
                target = {0x10300: 'vulkan1.1', 0x10600: 'vulkan1.3'}[version]
                jobs.append((file, target, ()))
                cases = specializations(file)
                # Devices without Float16 use *_fp32_only and all shared kernels except the fp16-only families.
                if name.endswith('_fp32_only'):
                    modes = (0,)
                elif name.removeprefix('rgb_').startswith(FP16_ONLY) or file.with_stem(f'{name}_fp32_only').exists():
                    modes = (1,)
                else:
                    modes = (0, 1)
                for fp16, rte, values in product(modes, (0, 1), cases):
                    path = f'{name}.{fp16}.{rte}.{len(jobs)}'
                    print(name, path, fp16, rte, len(values), *values, file=writer.stdin)
                    jobs.append((Path(tmp) / path, target, values))
        if writer.returncode:
            raise SystemExit(writer.returncode)
        with ThreadPoolExecutor(int(sys.argv[2])) as pool:
            list(pool.map(check, jobs))
        print(
            f'Checked {count} packed modules, {len(jobs) - count} adaptations including {sum(bool(v) for _, _, v in jobs)} specializations'
        )


if __name__ == '__main__':
    main()
