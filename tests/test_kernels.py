"""What a driver has failed at must not come back into the compiled kernels. As WGSL and for Metal they are compiled by web/build.mjs and cmake/metal.cmake."""

import re

from conftest import BUILD, ROOT


def instructions(kernel):
    """Of a compiled kernel's SPIR-V: number and operands of each"""
    words = memoryview(kernel.read_bytes()).cast('I')
    at = 5  # behind the header
    while at < len(words):
        length = words[at] >> 16
        yield words[at] & 0xFFFF, words[at + 1 : at + length]
        at += length


def test_the_wide_plain_kernel_leaves_no_loop_to_unroll():
    """A driver of AMD left one that it was asked to unroll, and chose every value of the filter by comparing its index: 7 times as slow"""
    loop_merge, unroll = 246, 1
    controls = [x[2] for kind, x in instructions(BUILD / 'rife_kernels/plain_lrelu_wide.spv') if kind == loop_merge]
    assert controls and not any(c & unroll for c in controls)


def test_no_function_of_a_kernel_gets_an_array():
    """Arm's compiler for the Mali-G57, G68, G77 and G78 crashed at one that changed its own"""
    array, pointer, function = 28, 32, 33
    kernels = list((BUILD / 'rife_kernels').glob('*.spv'))
    found = set()
    for kernel in kernels:
        arrays = set()  # and pointers to them
        for kind, x in instructions(kernel):
            if kind == array or (kind == pointer and x[2] in arrays):
                arrays.add(x[0])
            elif kind == function and arrays & set(x[2:]):
                found.add(kernel.stem)
    assert kernels and not found


def test_no_matrix_of_one_constant_is_made_at_run_time():
    """A compiler with matrix steps of 64 x 64 crashed at one that a loop then adds to"""
    matrix, constant, construct = 4456, 43, 80
    kernels = list((BUILD / 'rife_kernels').glob('*.spv'))
    found = set()
    for kernel in kernels:
        kinds, constants = set(), set()
        for kind, x in instructions(kernel):
            if kind == matrix:
                kinds.add(x[0])
            elif kind == constant:
                constants.add(x[1])
            elif kind == construct and x[0] in kinds and x[2] in constants:
                found.add(kernel.stem)
    assert kernels and not found


def test_a_loop_over_steps_of_64_does_one_before_it_asks():
    """The same compiler refused sums that are read one by one behind a loop that may do none"""
    merge, branch, call, dont_unroll = 246, 250, 57, 2
    kernels = list((BUILD / 'rife_kernels').glob('conv_*_64x64.spv'))
    asks_first = set()
    for kernel in kernels:
        code = list(instructions(kernel))
        loop = next(i for i, (kind, x) in enumerate(code) if kind == merge and x[2] & dont_unroll)
        if next(kind for kind, _ in code[loop:] if kind in (branch, call)) == branch:
            asks_first.add(kernel.stem)
    assert kernels and not asks_first


def test_every_constant_of_the_metal_sources_has_its_own_number():
    """The app of bench compiles conv.metal and encoder.metal as one text (bench/iphone/build.sh)"""
    sources = (ROOT / 'src/engine/metal').glob('*.metal')
    numbers = [n for p in sources for n in re.findall(r'function_constant\((\d+)\)', p.read_text(encoding='utf-8'))]
    assert numbers and len(numbers) == len(set(numbers))
