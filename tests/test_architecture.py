"""The direction of the includes, docs/architecture.md: everything may use the core, the core uses nothing but the standard library."""

import re

from conftest import ROOT

CODE = [
    p
    for d in ('include', 'src', 'cli', 'vapoursynth', 'tests')
    for p in (ROOT / d).rglob('*')
    if p.suffix in ('.h', '.cpp', '.mm') and p.parent.name != 'dsp'  # that is a program for another processor
]

RULES = [  # folder, what its files may include beside the standard library and their own folder, why
    ('src/core', ['include/rife.h'], 'the core knows no GPU, no file format of videos and no program'),
    (
        'src/engine',
        [
            *(
                'include/rife.h',
                'src/core/',
                'vulkan/vulkan.h',
                'vulkan/vulkan_android.h',
                'vulkan/vulkan_win32.h',
                'android/hardware_buffer.h',
                'android/thermal.h',
                'd3d11_4.h',
                'd3d12.h',
                'wrl/client.h',
            ),
            *(
                'malloc.h',
                'sys/ioctl.h',
                'sys/mman.h',
                'linux/dma-buf.h',
                'dlfcn.h',
                'unistd.h',
                'windows.h',
                'sched.h',
                'asm/hwcap.h',
                'sys/auxv.h',
                'arm_neon.h',
                'sys/auxv.h',
                'cpuid.h',
            ),
            *(
                'intrin.h',
                'immintrin.h',
                'xmmintrin.h',
                'remote.h',
                'rpcmem.h',
                'AEEStdErr.h',
                'cuda_fp16.h',
                'Foundation/Foundation.h',
            ),
            *('Metal/Metal.h', 'IOKit/IOKitLib.h', 'TargetConditionals.h'),
        ],
        'an engine computes, it does not know who asks',
    ),
    (
        'src/rife.cpp',
        [
            'include/rife.h',
            'src/checked.h',
            'src/tuned.h',
            'src/core/',
            'src/engine/engine.h',
            'android/log.h',
            'malloc.h',
        ],
        'the C interface chooses no engine, the build does',
    ),
    (
        'src/checked',
        ['include/rife.h', 'src/core/', 'src/engine/engine.h', 'windows.h', 'fcntl.h', 'sys/file.h', 'unistd.h'],
        'it knows an engine and a file, which only the system can lock',
    ),
    (
        'src/gpu_alone',
        ['include/rife.h', 'src/core/', 'src/engine/engine.h', 'src/tuned.h'],
        'it stands in for engines and for the tuning',
    ),
    ('src/tuned', ['include/rife.h', 'src/core/', 'src/engine/engine.h'], 'it knows an engine and a file'),
    (
        'vapoursynth',
        ['include/rife.h', 'src/core/', 'VapourSynth4.h', 'VSHelper4.h', 'windows.h'],
        'a player gets frames through the C interface',
    ),
    (
        'cli',
        ['include/rife.h', 'src/core/', 'windows.h', 'stb_image', 'webp/'],
        'the program computes through the C interface',
    ),
]
SYSTEM = {
    *('windows.h', 'shellapi.h', 'shlobj.h', 'tlhelp32.h', 'winhttp.h', 'io.h', 'fcntl.h', 'mach-o/dyld.h'),
    *('signal.h', 'spawn.h', 'poll.h', 'unistd.h', 'sys/wait.h', 'sys/types.h'),
}
STANDARD = re.compile(r'^[a-z_0-9]+$|^std(def|int)\.h$')


def includes(path):
    """Files that `path` includes: relative to the repository where they exist there, else as written."""
    for name in re.findall(r'^\s*#\s*(?:include|import)\s+[<"]([^>"]+)[>"]', path.read_text(encoding='utf-8'), re.M):
        for base in (path.parent, ROOT / 'include', ROOT / 'src'):
            if (base / name).exists():
                yield (base / name).resolve().relative_to(ROOT).as_posix()
                break
        else:
            yield name


def test_includes_point_inwards():
    wrong = []
    for folder, allowed, why in RULES:
        for path in CODE:
            file = path.relative_to(ROOT).as_posix()
            if not file.startswith(folder):
                continue
            for name in includes(path):
                own = name.startswith(folder)
                system = name in SYSTEM and folder == 'cli'
                if not (own or system or STANDARD.match(name) or name.startswith(tuple(allowed))):
                    wrong.append(f'{file} includes {name}: {why}')
    assert not wrong, '\n'.join(wrong)


def test_only_the_vulkan_engine_speaks_vulkan():
    """And src/engine/webgpu, cuda and metal, which have other bodies for its class Vulkan, and the other program of test_shared_memory.py"""
    outside = [
        p
        for p in CODE
        if not re.search('src/engine/(vulkan|webgpu|cuda|metal)|tests/other_device', p.as_posix())
        and re.search(r'\bVk[A-Z]|\bvk[A-Z]\w+\(', p.read_text(encoding='utf-8'))
    ]
    assert not outside


def test_a_class_has_a_name_of_its_own():
    """Program, plugin and engine become one file. Where two classes of one name have each an inline destructor, the linker keeps one of them for both.
    The engines for CUDA, Metal and WebGPU are not linked with the one for Vulkan, whose names they take on purpose"""
    found = {}
    for path in CODE:
        file = path.relative_to(ROOT).as_posix()
        if re.match('tests/|src/engine/(webgpu|cuda|metal)/', file):
            continue
        space, body = '', False  # the namespace, and whether a function or class is open in it
        for line in path.read_text(encoding='utf-8').splitlines():
            if m := re.match(r'namespace (\w*) ?\{$', line):
                space = f'{m[1] or file}::'
            elif line.startswith('}  // namespace') or (line == '}' and not body):
                space = ''
            else:
                if m := re.match(r'(?:template <.*> )?(?:class|struct) (\w+)(?!\w|::)[^;{]*\{', line):
                    found.setdefault(space + m[1], []).append(file)
                body = bool(re.match(r'\S.*\{$', line)) or (body and not line.startswith('}'))
    assert len(found) > 50
    assert {name: files for name, files in found.items() if len(files) > 1} == {}
