"""The network against PyTorch, through the C interface. Mesa's Vulkan for the CPU runs the kernels here, with the matrix step written out; so every shape
of the step that GPUs have is tested without one. `cpu` is the engine for computers without a GPU. A real GPU: RIFE_GPU=<UUID as nvidia-smi shows it>, and RIFE_BACKEND=cuda for its other engine."""

import itertools
import json
import os
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

import check
import gguf
import numpy as np
import pytest
import reference
import sampler
import torch
from codes import write_codes
from conftest import ABOUT, BACKEND, GPU, LAVAPIPE, ROOT, built, random_state
from convert import checked, layers, write
from reference import ALL_PARTS, CORRECTION, LOCAL_CORRECTION, SHARED_RUN, SPARSE_MOTION, Integers, Reference
from rife.library import PROCESSOR, Error, Library, Video, frame, prepared

pytestmark = [
    pytest.mark.engine,
]


CACHED = GPU and BACKEND == 'vulkan'  # Mesa's for the CPU keeps nothing, and CUDA compiles nothing

LACKS = os.environ.get('RIFE_LACKS')

# For what does not depend on the shape of the matrix step
one_step = pytest.mark.parametrize('engine', [None] if GPU else ['16', 'cpu'], indirect=True)
of_vulkan = pytest.mark.parametrize('engine', [None if GPU else '16'], indirect=True)  # and not for the processor


@pytest.fixture(
    scope='module',
    params=[None]
    if GPU
    else [
        '16',
        '16 fp32',
        '16 rows',
        '16 columns',
        '64',
        'plain',
        'plain fp32',
        'plain registers',
        'plain texels',
        'no fp16',
        'cpu',
    ],
)
def engine(request):
    """The library, for one shape of the matrix step, and with the kernels per pixel of NVIDIA (fp32). RIFE_LACKS=shaderFloat16 beside RIFE_GPU: that GPU as if it
    had no 16-bit arithmetic"""
    if request.param == 'cpu':
        with pytest.MonkeyPatch.context() as patch:
            patch.setattr(reference.Flow, 'HALF', False)
            yield OnProcessor(built('rife'))
        return
    if not (GPU or LAVAPIPE):
        pytest.skip("needs Mesa's Vulkan for the CPU (lavapipe) or RIFE_GPU")
    with pytest.MonkeyPatch.context() as environment:
        if request.param == 'no fp16':
            environment.setenv('RIFE_LACKS', 'shaderFloat16')
        elif request.param:
            environment.setenv('RIFE_STEP', request.param)
        yield Library(built(('rife_faulty' if LACKS else 'rife') if GPU else 'rife_emulated'), BACKEND)


class OnProcessor(Library):
    """The library whose GPU 0 is the processor"""

    def open(self, model, video, gpu=0, off=0, exact=True, **options):
        """exact: without the one part that it has beside those of the reference"""
        return super().open(model, video, gpu=PROCESSOR, off=off | (SPARSE_MOTION if exact else 0), **options)


def untrained(path, push=0, seed=0, structure=None, **options):
    """The architecture of 4.25.lite, with fewer and dilated ResConvs. `push`: a motion along x that it always adds, in 1 / 32 pixels. `structure`: random_state"""
    structure = {'resconvs': 3, **(structure or {})}  # of the last block
    for key in ('area_inputs', 'reduction_width'):  # convert.write
        if key in structure:
            options[key] = structure.pop(key)
    dilations = [[1, 2, 3]] * 4 + [[1] * structure.pop('resconvs')]
    tensors = layers(random_state((192, 128, 96, 64, 24), [len(d) for d in dilations], seed, **structure))
    flow = tensors['block.0.last.bias'].view(13, 4)
    flow[0] -= push / 2
    flow[2] += push / 2
    levels = [(0, 3), (0, 4)]
    write(path, tensors, 'untrained', [32, 16, 8, 4, 1], dilations, 'bspline9', levels, **ABOUT, **options)
    return path


@pytest.fixture(scope='module')
def model(tmp_path_factory):
    return untrained(tmp_path_factory.mktemp('model') / 'net.gguf')


def pictures(n, h, w, grain=0.0):
    """Smooth pictures that move by (3, -5) pixels, uint8 [3, h, w]. grain: with this much noise, which moves with them: then every tap of a filter counts"""
    g = torch.Generator().manual_seed(1)
    big = torch.nn.functional.interpolate(
        torch.rand(1, 3, h // 16 + 8, w // 16 + 8, generator=g), size=(h + 64, w + 64), mode='bicubic'
    )
    big = big + grain * (torch.rand(big.shape, generator=g) - 0.5)
    big = (big.clamp(0, 1) * 255).round().byte()[0].numpy()
    return [np.ascontiguousarray(big[:, 3 * i : 3 * i + h, 60 - 5 * i : 60 - 5 * i + w]) for i in range(n)]


def rgb(planes, id):
    return frame(list(planes), id, full_range=1)


def psnr(made, expected, most):
    """Of planes with codes up to `most` against planes from 0 to 1"""
    errors = [(m.astype(float) - np.round(e.numpy() * most)).ravel() for m, e in zip(made, expected, strict=True)]
    return 10 * np.log10(most**2 / max((np.concatenate(errors) ** 2).mean(), 1e-9))


@pytest.fixture
def opened(engine, model, tmp_path):
    def open(video, **options):
        return engine.open(model, video, gpu=engine.gpu(GPU) if GPU else 0, cache=tmp_path, **options)

    return open


@pytest.mark.parametrize('h, w, lines', [(128, 256, 0), (101, 203, 0), (513, 300, 120)])
def test_every_level_computes_the_network(opened, model, h, w, lines):
    """Without the parts that the engine adds to it"""
    a, b = pictures(2, h, w)
    reference = Reference(model)
    with opened(Video(w, h, 8, 0, 0, 1), network_height=lines, off=ALL_PARTS) as network:
        for level in range(network.levels()):
            for t in (0.5, 0.2):
                made = network.interpolate(rgb(a, 1), rgb(b, 2), t, level)
                expected = reference.planes(
                    *(torch.from_numpy(x) / 255 for x in (a, b)), t, level, lines, rgb=True, off=ALL_PARTS
                )
                assert psnr(made, expected, 255) > 55, (level, t)


@pytest.mark.parametrize('widths', [(32, 16), (48, 80), (24, 64), (40, 88), (56, 20), (72, 8)])
def test_blocks_of_every_width(engine, tmp_path, widths):
    path = tmp_path / 'narrow.gguf'
    tensors = layers(random_state(widths, 2))
    for k in range(2):  # flows that show in the picture
        tensors[f'block.{k}.last.weight'] *= 10
    write(path, tensors, 'narrow', [8, 4], None, 'bspline9', [(0, 0), (0, 1)], **ABOUT)
    a, b = pictures(2, 360, 640)
    with engine.open(path, Video(640, 360, 8, 0, 0, 1), gpu=engine.gpu(GPU) if GPU else 0, cache=tmp_path) as network:
        made = network.interpolate(rgb(a, 1), rgb(b, 2), 0.5, 1)
    expected = Reference(path).planes(*(torch.from_numpy(x) / 255 for x in (a, b)), 0.5, 1, rgb=True)
    assert psnr(made, expected, 255) > 50


@pytest.mark.parametrize('engine', [None if GPU else 'cpu'], indirect=True)
def test_motion_between_every_second_pixel(engine, tmp_path):
    """The one approximation of the processor, SPARSE_MOTION: at another time than that of the run the motion is linear between places two pixels apart. Close to the reference where
    motion is smooth, as here; and without it the pictures are others, so the option is there"""
    if not isinstance(engine, OnProcessor):
        pytest.skip('only the processor does so')
    path = tmp_path / 'net.gguf'
    write(path, layers(random_state((32, 16), 2)), 'smooth', [8, 4], None, 'bspline9', [(0, 0), (0, 1)], **ABOUT)
    a, b = pictures(2, 360, 640)
    made = {}
    for exact in (True, False):
        with engine.open(path, Video(640, 360, 8, 0, 0, 1), exact=exact) as network:
            made[exact] = [network.interpolate(rgb(a, 1), rgb(b, 2), t, 1) for t in (0.5, 0.4)]
    expected = Reference(path).planes(*(torch.from_numpy(x) / 255 for x in (a, b)), 0.4, 1, rgb=True)
    assert np.array_equal(made[True][0], made[False][0]) and not np.array_equal(made[True][1], made[False][1])
    assert psnr(made[False][1], expected, 255) > 50


def cut_everywhere(cache, library, kernels, cut):
    """The file of `rife_tune` as if this cut were the fastest for every layer"""
    gpu = library.describe_gpu(library.gpu(GPU) if GPU else 0).contents
    lines = ['\t'.join((gpu.driver.decode(), library.version(), kernels))]
    layers = itertools.product(
        ('lrelu', 'res', 'last', 'flow'),
        (16, 24, 48, 64, 96, 128, 192),
        (5, 16, 24, 48, 64, 96, 128, 192, 13 * 4, 20, 13, 16),
        (4, 9),
    )
    for (mode, inputs, outputs, taps), step in itertools.product(set(layers), range(30)):
        lines.append('\t'.join(map(str, ('cut', f'{mode} {inputs} {outputs} {taps}', round(8 * 1.4**step), *cut))))
    (cache / f'tuned-{gpu.id.decode()}.txt').write_text('\n'.join(lines) + '\n')


def test_every_cut_computes_the_same(engine, opened, tmp_path):
    if isinstance(engine, OnProcessor):
        pytest.skip('the processor has no cuts')
    a, b = pictures(2, 128, 256, grain=0.2)

    def made():
        with opened(Video(256, 128, 8, 0, 0, 1)) as network:
            return network.kernels(), network.interpolate(rgb(a, 1), rgb(b, 2))

    kernels, usual = made()
    if kernels == 'plain':
        cuts = [(8, 32, 0), (0, 0, 1)]
    else:
        cuts = [(1, 0, 0)] if '64x64' in kernels else [(1, 8, 1), (2, 3, 2)]
        cuts = cuts[:1] if BACKEND == 'cuda' else cuts  # nobody has compiled the other one for it
    used = False
    for cut in cuts:
        cut_everywhere(tmp_path, engine, kernels, cut)
        _, planes = made()
        used |= any((p != u).any() for p, u in zip(planes, usual, strict=True))
        assert psnr(planes, [torch.from_numpy(u) / 255 for u in usual], 255) > 58, cut
    assert used  # sums in another order round differently


LUMA_ONLY = {'feature_stride': 2, 'image_stem': True, 'output_stride': 4}
AVERAGED = {**LUMA_ONLY, 'area_inputs': True}  # and every block reads means over the pixels of its grid


@pytest.fixture(scope='module', params=[LUMA_ONLY, AVERAGED], ids=['points', 'averages'])
def luma_only(tmp_path_factory, request):
    """Of what the network reads only the luma has full resolution"""
    return untrained(tmp_path_factory.mktemp('model') / 'luma_only.gguf', structure=request.param)


@pytest.mark.parametrize('h, w, lines', [(101, 203, 0), (513, 300, 120)])
def test_a_network_with_only_luma_at_full_resolution(engine, luma_only, tmp_path, h, w, lines):
    """Alone, and with all parts of the engine"""
    a, b = pictures(2, h, w)
    reference = Reference(luma_only)
    for off in (ALL_PARTS, 0):
        with engine.open(
            luma_only,
            Video(w, h, 8, 0, 0, 1),
            network_height=lines,
            off=off,
            gpu=engine.gpu(GPU) if GPU else 0,
            cache=tmp_path,
        ) as network:
            for level in range(network.levels()):
                for t in (0.5, 0.2):
                    made = network.interpolate(rgb(a, 1), rgb(b, 2), t, level)
                    expected = reference.planes(
                        *(torch.from_numpy(x) / 255 for x in (a, b)), t, level, lines, rgb=True, off=off
                    )
                    assert psnr(made, expected, 255) > 55, (off, level, t)


@one_step
@pytest.mark.parametrize('h, w, lines', [(513, 300, 120), (600, 1066, 480), (128, 256, 0), (100, 256, 0)])
def test_a_wider_filter_for_the_reduced_picture(engine, tmp_path, monkeypatch, h, w, lines):
    """Only where the frame has more pixels than the network's picture. Smooth pictures would hide it, and small flows too"""
    if GPU:
        monkeypatch.setattr(reference, 'sample', sampler.sample)
        monkeypatch.setattr(reference, 'warp', sampler.warp)
    a, b = pictures(2, h, w, 0.3)
    tensors = layers(random_state((32, 16), 2))
    for k in range(2):
        tensors[f'block.{k}.last.weight'] *= 10
    made, expected = [], []
    for width in (1, 1.2):
        path = tmp_path / f'{width}.gguf'
        write(path, tensors, 'width', [8, 4], None, 'bspline9', [(0, 1)], **ABOUT, reduction_width=width)
        options = {'gpu': engine.gpu(GPU) if GPU else 0, 'cache': tmp_path, 'off': ALL_PARTS}
        with engine.open(path, Video(w, h, 8, 0, 0, 1), network_height=lines, **options) as network:
            made.append(network.interpolate(rgb(a, 1), rgb(b, 2), 0.5, 0))
        planes = (torch.from_numpy(x) / 255 for x in (a, b))
        expected.append(Reference(path).planes(*planes, 0.5, 0, lines, rgb=True, off=ALL_PARTS))
    right, other = psnr(made[1], expected[1], 255), psnr(made[1], expected[0], 255)
    assert right > 50 and (other < right - 6 if lines else other == right), (right, other)


@pytest.mark.parametrize(
    'engine', [None] if GPU else ['16', '64', 'cpu'], indirect=True
)  # these keep the grain more exact than plain fp16
@pytest.mark.parametrize('one', [*AVERAGED, 'resconvs'])
def test_every_part_of_that_structure_alone(engine, tmp_path, monkeypatch, one):
    if GPU:  # the kernels for Mesa compute their samples exactly; with so much grain the weights of a sampler count
        monkeypatch.setattr(reference, 'sample', sampler.sample)
        monkeypatch.setattr(reference, 'warp', sampler.warp)
    path = untrained(tmp_path / 'net.gguf', structure={one: {**AVERAGED, 'resconvs': 4}[one]})
    a, b = pictures(2, 128, 256, 0.7)
    options = {
        'gpu': engine.gpu(GPU) if GPU else 0,
        'cache': tmp_path,
        'off': ALL_PARTS,
    }  # the correction would hide mistakes in the flow
    with engine.open(path, Video(256, 128, 8, 0, 0, 1), **options) as network:
        for level in range(network.levels()):
            made = network.interpolate(rgb(a, 1), rgb(b, 2), 0.4, level)
            expected = Reference(path).planes(
                *(torch.from_numpy(x) / 255 for x in (a, b)), 0.4, level, rgb=True, off=ALL_PARTS
            )
            assert psnr(made, expected, 255) > 55, level


@one_step
def test_a_network_with_only_luma_at_full_resolution_has_no_8_bit(engine, luma_only, tmp_path):
    with pytest.raises(Error, match='8 bit'):
        engine.open(luma_only, Video(256, 128, 8, 0, 0, 1), cache=tmp_path, arithmetic='int8')


@pytest.mark.skipif(bool(GPU), reason='a GPU has its own shape')
@pytest.mark.parametrize('step', ['8x8', '8x16'])
@pytest.mark.parametrize('structure', [None, LUMA_ONLY, AVERAGED], ids=['lite', 'luma_only', 'averages'])
def test_matrix_steps_of_intel(tmp_path, monkeypatch, step, structure):
    model = untrained(tmp_path / 'net.gguf', structure=structure)
    monkeypatch.setenv('RIFE_STEP', step)
    a, b = pictures(2, 101, 203)
    with Library(built('rife_emulated')).open(
        model, Video(203, 101, 8, 0, 0, 1), cache=tmp_path, off=ALL_PARTS
    ) as network:
        for level in range(network.levels()):
            made = network.interpolate(rgb(a, 1), rgb(b, 2), 0.5, level)
            expected = Reference(model).planes(
                *(torch.from_numpy(x) / 255 for x in (a, b)), 0.5, level, rgb=True, off=ALL_PARTS
            )
            assert psnr(made, expected, 255) > 55, level


@pytest.mark.skipif(bool(GPU), reason='a GPU has its own kind')
def test_every_kind_of_plain_kernels_runs(tmp_path, monkeypatch, model):
    """So that the tests of `engine` do not compute with the same ones several times: they round at different places"""
    a, b = (p.astype(np.uint16) << 8 for p in pictures(2, 101, 203))
    made = []
    for step in ('plain', 'plain fp32', 'plain registers', 'plain texels', 'no fp16'):
        monkeypatch.setenv('RIFE_STEP', step)
        monkeypatch.setenv('RIFE_LACKS', 'shaderFloat16' if step == 'no fp16' else '')
        with Library(built('rife_emulated')).open(model, Video(203, 101, 16, 0, 0, 1), cache=tmp_path) as network:
            made.append(np.stack(network.interpolate(rgb(a, 1), rgb(b, 2), 0.5)))
    assert not any(np.array_equal(made[i], made[j]) for i, j in itertools.combinations(range(len(made)), 2))


@one_step
@pytest.mark.parametrize(
    'options',
    [{'off': p} for p in (0, SHARED_RUN, LOCAL_CORRECTION, CORRECTION)]
    + [{'output_filter': f} for f in ('catmull_rom', 'bilinear')],
)
def test_every_part_can_be_turned_off(opened, model, options):
    a, b = pictures(2, 128, 256)
    with opened(Video(256, 128, 8, 0, 0, 1), **options) as network:
        for t in (0.5, 0.4, 0.8):
            made = network.interpolate(rgb(a, 1), rgb(b, 2), t)
            expected = Reference(model).planes(*(torch.from_numpy(x) / 255 for x in (a, b)), t, rgb=True, **options)
            assert psnr(made, expected, 255) > 55, t


@one_step
@pytest.mark.parametrize(
    'bits, x, y, full_range, location, lines, t',
    [
        (8, 1, 1, 0, 0, 0, 0.5),
        (10, 1, 1, 0, 2, 120, 0.3),
        (12, 1, 0, 1, 1, 0, 0.5),
        (16, 0, 0, 0, 0, 120, 0.5),
        (8, 0, 0, 1, 0, 0, 0.3),
        (9, 1, 1, 1, 4, 0, 0.5),
    ],
)
def test_planes_of_a_video(opened, model, bits, x, y, full_range, location, lines, t):
    """Y, U and V move together, whatever their size, depth and range."""
    h, w = (257, 407) if lines else (129, 203)
    video = Video(w, h, bits, x, y, 0)
    most = 2**bits - 1
    frames = [
        [np.ascontiguousarray(np.round(p[: s[0] << y * (i > 0) : 1 + y * (i > 0), : s[1] << x * (i > 0) : 1 + x * (i > 0)] / 255 * most)).astype(video.dtype)
         for i, (p, s) in enumerate(zip(picture, video.shapes(), strict=True))]
        for picture in pictures(2, h + 1, w + 1)
    ]  # fmt: skip
    a, b = ([torch.from_numpy(p.astype(np.float32)) / most for p in f] for f in frames)
    options = dict(full_range=full_range, chroma_location=location)
    with opened(video, network_height=lines) as network:
        for level in range(network.levels()):
            made = network.interpolate(*(frame(f, i, **options) for i, f in enumerate(frames)), t, level)
            expected = Reference(model).planes(a, b, t, level, lines, bits=bits, **options)
            assert psnr(made, expected, most) > 52, level
        assert all((p == q).all() for p, q in zip(network.passed(frame(frames[0], 0)), frames[0], strict=True))


@one_step
def test_the_picture_that_a_gpu_is_checked_with(engine, tmp_path):
    """What `device.benchmark` computes, against what the converter writes into a model file"""
    path = tmp_path / 'net.gguf'
    checked(path, layers(random_state((32, 16), 2)), 'checked', [4, 2], None, 'bspline9', [(0, 0), (0, 1)], **ABOUT)
    frames = [check.frame(n) for n in (0, 1)]
    right = np.array(gguf.GGUFReader(path).fields['rife.check'].contents(), np.uint32)
    with engine.open(path, Video(check.W, check.H, 8, 1, 1, 0), cache=tmp_path) as network:
        made = network.interpolate(*(frame(f, n, full_range=0) for n, f in enumerate(frames)), check.TIME)
    unpack = lambda v: (v[:, None] >> np.arange(0, 32, 8, dtype=np.uint32) & 255).astype(float)
    error = unpack(check.packed(made)) - unpack(right)
    assert 20 * np.log10(255) - 10 * np.log10((error**2).mean() + 1e-9) > 55


@pytest.fixture(scope='module')
def unchecked(tmp_path_factory):
    """A small network with three blocks and the values of its stages"""
    path = tmp_path_factory.mktemp('model') / 'checked.gguf'
    tensors = layers(random_state((24, 24, 24), 2))
    for k in range(3):  # flows that show in the picture
        tensors[f'block.{k}.last.weight'] *= 10
    checked(path, tensors, 'checked', [8, 4, 2], None, 'bspline9', [(0, 0), (0, 2)], **ABOUT)
    return path, tensors


@of_vulkan
def test_wrong_kernels_for_matrices_are_not_used(engine, unchecked, tmp_path, monkeypatch):
    """The film then has the pictures of the plain ones, and the note says which part of the network was wrong"""
    if GPU and (BACKEND != 'vulkan' or not engine.describe_gpu(engine.gpu(GPU)).contents.kernels.startswith(b'matrix')):
        pytest.skip('has no such kernels')
    path, _ = unchecked
    faulty = Library(built('rife_faulty')) if GPU else engine
    gpu, cache = faulty.gpu(GPU) if GPU else 0, tmp_path / 'cache'
    video = Video(256, 128, 8, 0, 0, 1)
    a, b = pictures(2, 128, 256)
    monkeypatch.setenv('RIFE_FAULT', 'block.1')
    with faulty.open(path, video, gpu=gpu, cache=cache) as network:
        assert network.kernels() == 'plain'
        made = network.interpolate(rgb(a, 1), rgb(b, 2), 0.5)
    expected = Reference(path).planes(*(torch.from_numpy(x) / 255 for x in (a, b)), 0.5, rgb=True)
    assert psnr(made, expected, 255) > 55
    wrong, right = faulty.checks(gpu, cache)
    assert wrong[1].startswith('matrix') and wrong[2] == 'wrong' and wrong[4].startswith('wrong from block.1 on: ')
    assert right[1:3] == ('plain', 'right') and right[3] > 55


@one_step
def test_wrong_with_every_kernel(engine, unchecked, tmp_path):
    """As if the GPU did not compute what the file says: other weights in one layer, and the values of before"""
    path, tensors = unchecked
    known = {k: gguf.GGUFReader(path).fields[f'rife.{k}'].contents() for k in ('check', 'check_stages')}
    for stages, says in ((known, 'wrong from block.2 on'), ({'check': known['check']}, 'dB instead of')):
        other, cache = tmp_path / f'{len(stages)}.gguf', tmp_path / f'cache {len(stages)}'
        changed = {**tensors, 'block.2.entry.1.weight': -tensors['block.2.entry.1.weight']}
        write(other, changed, 'checked', [8, 4, 2], None, 'bspline9', [(0, 0), (0, 2)], **ABOUT, **stages)
        for _ in range(2):
            with pytest.raises(Error, match=says) as e:
                engine.open(other, Video(64, 64, 8, 0, 0, 1), gpu=engine.gpu(GPU) if GPU else 0, cache=cache)
            assert e.value.code == 5
        assert ('wrong from' in str(e.value)) == ('check_stages' in stages)


@of_vulkan
@pytest.mark.parametrize('wrong', [False, True])
def test_bench_ends_with_an_error_at_a_wrong_picture(engine, small_model, tmp_path, wrong):
    """So that a job that is completed on some GPU has shown right pictures there"""
    if not GPU:
        pytest.skip("bench has no kernels for Mesa's Vulkan")
    frames = [check.frame(n) for n in (0, 1)]
    with engine.open(small_model, Video(check.W, check.H, 8, 1, 1, 0)) as network:
        made = network.interpolate(*(frame(f, n) for n, f in enumerate(frames)), 0.5, 1)
    if wrong:
        made[2][:] = 128
    clip = tmp_path / 'clip.bin'
    planes = b''.join(p.tobytes() for p in (*frames[0], *frames[1], *made))
    clip.write_bytes(f'clip {check.W} {check.H} 8 1 1 0 0 0.5 1\n'.encode() + planes)
    command = [built('bench', program=True), small_model, clip, '--gpu', GPU, '--seconds', '0', '--cache', tmp_path]
    r = subprocess.run(command, capture_output=True, text=True, check=False)
    assert '"check"' in r.stdout, r.stderr
    assert (r.returncode, 'wrong' in r.stderr) == (int(wrong), wrong), r.stdout + r.stderr


@pytest.mark.skipif(not GPU, reason="bench has no kernels for Mesa's Vulkan")
def test_bench_times_new_frames_end_to_end(small_model, tmp_path):
    """The time around the submission holds that of the GPU, for the same frames"""
    clip = tmp_path / 'clip.bin'
    size = check.W * check.H * 3 // 2
    clip.write_bytes(f'clip {check.W} {check.H} 8 1 1 0 0 0.5 1\n'.encode() + bytes(3 * size))
    level = ['--lines', '0', '--block', '1', '--end-to-end', '30']
    command = [built('bench', program=True), small_model, clip, '--gpu', GPU, *level, '--cache', tmp_path]
    r = subprocess.run(command, capture_output=True, text=True, check=True)
    (times,) = [line for line in map(json.loads, r.stdout.splitlines()) if 'end_to_end' in line]
    assert times['end_to_end']['count'] == times['gpu']['count'] == 30
    for value in ('mean_ms', 'p90_ms', 'p95_ms', 'p99_ms', 'max_ms'):
        assert times['end_to_end'][value] > times['gpu'][value] > 0


@pytest.mark.skipif(not GPU, reason="bench has no kernels for Mesa's Vulkan")
@pytest.mark.skipif(BACKEND != 'vulkan', reason='only the engine for Vulkan has them')
def test_bench_tries_other_ways_and_names_the_kernels(small_model, tmp_path):
    """What the package for phones that are far away does (bench/lab)"""
    clip = tmp_path / 'clip.bin'
    size = check.W * check.H * 3 // 2
    clip.write_bytes(f'clip {check.W} {check.H} 8 1 1 0 0 0.5 1\n'.encode() + bytes(3 * size))

    def bench(*options):
        command = [built('bench', program=True), small_model, clip, '--gpu', GPU, '--cache', tmp_path, *options]
        return subprocess.run(command, capture_output=True, text=True, check=False)

    r = bench('--plain', '--one-by-one')
    said = [json.loads(line) for line in r.stdout.splitlines()]
    ran = {x['begins'] for x in said if 'begins' in x}
    assert r.returncode == 0 and all(x['ran_ms'] > 0 for x in said if 'begins' in x)
    assert ran == {x['compiled'] for x in said if 'compiled' in x} == {x['compiles'] for x in said if 'compiles' in x}
    assert '"arithmetic": "fp32"' in bench('--as', 'fp32,unoptimized', '--one-by-one').stdout
    assert all(
        '"compiled": "plain_lrelu' in bench('--as', way, '--plain', '--one-by-one').stdout
        for way in ('parts', 'sums', 'no_rows')
    )
    assert 'no nonsense' in bench('--as', 'nonsense').stderr
    bench('--seconds', '0', '--pictures', tmp_path)
    assert (tmp_path / '0_1.yuv').stat().st_size == size


@pytest.mark.skipif(not GPU, reason="bench has no kernels for Mesa's Vulkan")
@pytest.mark.skipif(BACKEND != 'vulkan', reason='only the engine for Vulkan has it')
def test_a_search_goes_on_behind_the_way_that_a_driver_did_not_survive(small_model, tmp_path):
    clip, found, log = tmp_path / 'clip.bin', tmp_path / 'found', tmp_path / 'found.jsonl'
    rng = np.random.default_rng(1)
    planes = rng.integers(0, 256, 3 * check.W * check.H * 3 // 2, dtype=np.uint8).tobytes()
    clip.write_bytes(f'clip {check.W} {check.H} 8 1 1 0 0 0.5 1\n'.encode() + planes)

    def bench(*options):
        command = [built('bench', program=True), small_model, clip, '--gpu', GPU, '--cache', tmp_path, '--plain']
        r = subprocess.run([*command, '--found', found, *options], capture_output=True, text=True, check=False)
        assert r.returncode == 0, r.stderr
        return [json.loads(line) for line in r.stdout.splitlines()]

    search = lambda: [json.loads(line) for line in (bench('--search', '12'), log.read_text().splitlines())[1]]
    said = search()
    assert said[-1]['compared'] and said[-1]['db_to_usual'] > 50 and not any('wrong' in x for x in said)
    assert len({x['checked'].split()[1] for x in said if 'checked' in x}) > 5  # kernels
    way = next(x['ran'] for x in said if 'ran' in x)
    log.write_text(json.dumps({'tries': way}) + '\n')
    said = search()
    assert said[2]['dead'] == way and way not in [x.get('tries') for x in said[1:]]
    found.write_text('all 0 0 0\n')
    assert any('begins' in x for x in bench('--one-by-one'))


@one_step
def test_large_pictures_have_a_run_for_every_time(opened, model):
    """All other tests have small ones, whose outputs at any time come from one run in the middle."""
    a, b = pictures(2, 600, 640)
    with opened(Video(640, 600, 8, 0, 0, 1)) as network:
        made = network.interpolate(rgb(a, 1), rgb(b, 2), 0.3, 0)
    expected = Reference(model).planes(*(torch.from_numpy(x) / 255 for x in (a, b)), 0.3, 0, rgb=True)
    assert psnr(made, expected, 255) > 55


@one_step
def test_outputs_share_a_run(opened):
    """Whatever was computed before, and also when another pair or level came in between"""
    a, b, c = pictures(3, 128, 256)
    with opened(Video(256, 128, 8, 0, 0, 1)) as network:
        show = lambda x, y, t, level: np.stack(network.interpolate(rgb(x, id(x)), rgb(y, id(y)), t, level))
        calls = [(a, b, 0.4, 1), (a, b, 0.8, 1), (b, c, 0.2, 1), (b, c, 0.5, 1), (a, b, 0.8, 0), (b, a, 0.2, 0)]
        after = [show(*call) for call in calls]
        for call, made in reversed(list(zip(calls, after, strict=True))):
            np.testing.assert_array_equal(show(*call), made)


@of_vulkan
def test_a_gap_changes_only_the_time(opened):
    frames = pictures(5, 128, 256)
    given = lambda i: rgb(frames[i], i)
    with opened(Video(256, 128, 8, 0, 0, 1)) as network, ThreadPoolExecutor(4) as threads:
        show = lambda i, t: np.stack(network.interpolate(given(i), given(i + 1), t))
        passed = lambda i, _: np.stack(network.passed(given(i)))
        compare = lambda i, _: network.compare(given(i), given(i + 1)).cut
        calls = [(f, i, t) for i in range(4) for f, t in ((show, 0.4), (passed, 0), (show, 0.8), (compare, 0))]
        alone = [f(i, t) for f, i, t in calls]

        def changed(gap, f, *call):
            network.set_gap(gap)  # while others are under way
            return f(*call)

        for gaps in ((0.4,), (0.2, 0, 1)):
            made = [threads.submit(changed, gaps[n % len(gaps)], *call) for n, call in enumerate(calls * 3)]
            for n, m in enumerate(made):
                np.testing.assert_array_equal(m.result(), alone[n % len(calls)])
        network.set_gap(5)
        show(0, 0.4)  # from now on every launch has a time
        begin, busy = time.monotonic(), 0
        for i in range(4):
            show(i, 0.8)
            busy += network.milliseconds
        assert (time.monotonic() - begin) * 1e3 > 4 * busy
        with pytest.raises(Error, match='gap'):
            network.set_gap(-1)


@one_step
def test_fast_motion_has_a_run_for_every_output(engine, tmp_path):
    """Files look at the interval itself. Playback at the one before, and at none after a cut"""
    path = untrained(tmp_path / 'net.gguf', push=0.5)
    frames, reference = pictures(5, 128, 256), Reference(path)
    ways = lambda i, t: [
        reference.planes(*(torch.from_numpy(x) / 255 for x in frames[i : i + 2]), t, rgb=True, shared=s)
        for s in (True, False)
    ]
    for realtime in (False, True):
        with engine.open(path, Video(256, 128, 8, 0, 0, 1), realtime=realtime, cache=tmp_path) as network:
            for i, t, alone in ((0, 0.4, not realtime), (0, 0.8, not realtime), (1, 0.2, True), (3, 0.4, not realtime)):
                made = network.interpolate(rgb(frames[i], i), rgb(frames[i + 1], i + 1), t)
                assert [psnr(made, way, 255) > 50 for way in ways(i, t)] == [not alone, alone], (realtime, i, t)


def hermite(plane, size, step, shift):
    """Scaled down to `size` rows and columns, by axis: `step` pixels per pixel of the result, whose grid begins at `shift`"""
    for axis in (0, 1):
        at = (np.arange(size[axis]) + 0.5) * step[axis] + shift[axis]
        d = np.minimum(abs(np.arange(-8, plane.shape[axis] + 8)[None] + 0.5 - at[:, None]) / step[axis], 1)
        weights = (2 * d - 3) * d * d + 1
        weights /= weights.sum(1, keepdims=True)
        padded = np.pad(plane.astype(float), [(8, 8) if i == axis else (0, 0) for i in (0, 1)], 'edge')
        plane = np.moveaxis(np.tensordot(weights, padded, (1, axis)), 0, axis)
    return plane


@one_step
@pytest.mark.parametrize(
    'bits, half, rgb_planes, location',
    [(8, 1, 0, 0), (10, 1, 0, 2), (10, 1, 0, 1), (16, 0, 0, 0), (8, 0, 1, 0)],
)
def test_frames_are_scaled_down_to_the_output(opened, bits, half, rgb_planes, location):
    """By 1.5 and a little less, as a film in 4K on a screen of 1440 lines. Colour stays where it belongs beside the luma"""
    h, w, given_h, given_w = 128, 240, 190, 360
    most = (1 << bits) - 1
    small = Video(w, h, bits, half, half, rgb_planes)
    large = Video(w, h, bits, half, half, rgb_planes, given_w, given_h)
    noise = np.random.default_rng(0).integers(-most // 12, most // 12, (3, given_h, given_w))
    given, expected = [], []
    offset = {0: (0, -0.5), 1: (0, 0), 2: (-0.5, -0.5)}[
        location
    ]  # of a sample of colour from the centre of its pixels, rows and columns
    for p in pictures(2, given_h, given_w):
        full = np.clip(p / 255 * most + noise, 0, most)
        planes = [full[0], *(x[:: 1 + half, :: 1 + half] for x in full[1:])]
        given.append([np.ascontiguousarray(x.round().astype(large.dtype)) for x in planes])
        step = given_h / h, given_w / w
        shift = [offset[i] * (step[i] - 1) / 2 if half else 0 for i in (0, 1)]
        expected.append(
            [
                np.ascontiguousarray(hermite(x, shape, step, shift if i else (0, 0)).round().astype(small.dtype))
                for i, (x, shape) in enumerate(zip(given[-1], small.shapes(), strict=True))
            ]
        )
    info = {'full_range': 1, 'chroma_location': location}
    with opened(large) as network:
        passed = [network.passed(frame(f, i, **info)) for i, f in enumerate(given)]
        made = network.interpolate(frame(given[0], 0, **info), frame(given[1], 1, **info), 0.4)
    for x, y in zip(sum(passed, []), sum(expected, []), strict=True):
        assert abs(x.astype(int) - y.astype(int)).max() <= 1 + (most >> 12)
    with opened(small) as network:
        alike = network.interpolate(frame(expected[0], 0, **info), frame(expected[1], 1, **info), 0.4)
    error = np.concatenate([(x.astype(float) - y).ravel() for x, y in zip(made, alike, strict=True)])
    assert 20 * np.log10(most) - 10 * np.log10((error**2).mean() + 1e-9) > 50


@one_step
@pytest.mark.parametrize('order, bits, given', [(1, 8, 0), (4, 8, 1), (3, 10, 0), (2, 32, 1)])
def test_samples_of_a_pixel_side_by_side(engine, opened, order, bits, given):
    """RGB, RGBA, BGR and BGRA: the same pictures as from three planes, also of odd sizes, with gaps between rows, and scaled down"""
    h, w = 101, 203
    size = (150, 300) if given else (h, w)
    floating, bits = bits == 32, min(bits, 16)  # from 0 to 1, and computed as 16 bits
    most = (1 << bits) - 1
    samples, blue_first = 4 if order in (2, 4) else 3, order > 2
    planes = [
        (p.astype(np.uint32) * most // 255).astype(np.uint8 if bits == 8 else np.uint16) for p in pictures(2, *size)
    ]

    def packed(p):
        colours = [*(p[::-1] if blue_first else p), np.zeros_like(p[0])][:samples]
        memory = np.full((size[0], size[1] + 5, samples), 77, p.dtype)
        memory[:, : size[1]] = np.stack(colours, -1)
        return (memory / most).astype(np.float32) if floating else memory

    video = dict(zip(('given_height', 'given_width'), size, strict=True)) if given else {}
    with opened(Video(w, h, bits, 0, 0, 1, **video)) as network:
        expected = [
            network.passed(rgb(planes[0], 0)),
            network.interpolate(rgb(planes[0], 0), rgb(planes[1], 1), 0.4, 0),
        ]
    with opened(Video(w, h, 32 if floating else bits, 0, 0, 1, order=order, **video)) as network:
        memory = [packed(p) for p in planes]
        frames = [frame([p], i, full_range=1) for i, p in enumerate(memory)]
        made = [network.passed(frames[0]), network.interpolate(*frames, 0.4, 0)]
        assert abs(network.compare(*frames).cut - engine.compare(network.video, *frames).cut) < 0.02
    for (got,), want in zip(made, expected, strict=True):
        assert got.shape == (h, w, samples) and got.dtype == (np.float32 if floating else planes[0].dtype)
        got = np.rint(got * most) if floating else got
        np.testing.assert_array_equal(np.moveaxis(got[..., :3], -1, 0)[:: -1 if blue_first else 1], np.stack(want))
        assert samples == 3 or (got[..., 3] == most).all()


@one_step
def test_floating_point_is_computed_as_the_nearest_of_16_bits(opened):
    """And comes back as these divided by the largest, on every GPU: some round otherwise when they write into an image"""
    h, w = 400, 600  # more than one thread copies
    given = [np.random.default_rng(i).random((h, w, 3), np.float32) for i in range(2)]
    codes = [np.floor(p * np.float32(65535) + np.float32(0.5)).astype(np.uint16) for p in given]
    made = []
    for bits, pictures_ in ((16, codes), (32, given)):
        frames = [frame([p], i, full_range=1) for i, p in enumerate(pictures_)]
        with opened(Video(w, h, bits, 0, 0, 1, order=1)) as network:
            made.append((network.passed(frames[0])[0], network.interpolate(*frames, 0.4, 0)[0]))
    np.testing.assert_array_equal(made[0][0], codes[0])
    for code, got in zip(*made, strict=True):
        np.testing.assert_array_max_ulp(got, code * np.float32(1 / 65535))  # processors of ARM differ in the last bit


@one_step
def test_a_single_output_has_a_run_of_its_own(opened, model):
    """50 to 60 frames per second: one output between two frames; the second interval knows from the first"""
    frames = pictures(3, 128, 256)
    with opened(Video(256, 128, 8, 0, 0, 1)) as network:
        for i, t in ((0, 0.8), (1, 0.6)):
            made = network.interpolate(rgb(frames[i], i), rgb(frames[i + 1], i + 1), t)
            sources = (torch.from_numpy(x) / 255 for x in frames[i : i + 2])
            assert psnr(made, Reference(model).planes(*sources, t, rgb=True, shared=i == 0), 255) > 55


@one_step
@pytest.mark.parametrize('order', [0, 1])
def test_frames_are_told_apart_by_their_numbers(opened, order):
    """In any order and from several threads at once, a pair gives the same picture as alone. Planes, and samples of a pixel side by side, which take other ways"""
    frames = pictures(5, 128, 256)
    rgb = (lambda p, i: frame([p], i, full_range=1)) if order else globals()['rgb']
    frames = [np.stack(list(p), -1) if order else p for p in frames]
    pairs = [(0, 1), (1, 2), (2, 3), (3, 4), (0, 4), (4, 0), (2, 1)]
    with opened(Video(256, 128, 8, 0, 0, 1, order=order)) as network:
        alone = [
            np.stack(network.interpolate(rgb(frames[a], 100 + 10 * i), rgb(frames[b], 101 + 10 * i)))
            for i, (a, b) in enumerate(pairs)
        ]
        with ThreadPoolExecutor(4) as pool:
            together = list(
                pool.map(
                    lambda p: np.stack(network.interpolate(rgb(frames[p[0]], p[0]), rgb(frames[p[1]], p[1]))), pairs * 3
                )
            )
    for i, made in enumerate(together):
        np.testing.assert_array_equal(made, alone[i % len(pairs)])
    assert len({x.tobytes() for x in alone}) == len(pairs)


@one_step
@pytest.mark.parametrize(('h', 'w', 'bits'), [(128, 256, 8), (720, 1000, 8), (396, 700, 10)])
def test_cuts_are_found_on_the_gpu_too(engine, opened, h, w, bits):
    a, b, _, _, c = (
        np.stack([x[0].astype(np.uint16 if bits > 8 else np.uint8) << (bits - 8)] * 3) for x in pictures(5, h, w)
    )
    cut = c[:, ::-1, ::-1].copy()
    video = Video(w, h, bits, 0, 0)
    with opened(video) as network:
        network.interpolate(rgb(a, 0), rgb(b, 1))
        for i, (x, y) in enumerate([(a, b), (b, c), (c, cut), (cut, cut)]):
            there, here = network.compare(rgb(x, i), rgb(y, i + 1)), engine.compare(video, rgb(x, i), rgb(y, i + 1))
            assert abs(there.cut - here.cut) < 0.01 and abs(there.brightest - here.brightest) < 0.1


@one_step
def test_opens_and_closes_again_and_again(opened, tmp_path):
    a, b = pictures(2, 128, 128)
    made = []
    for realtime in (True, False) * (10 if GPU else 2):  # a driver may give up after 16 times
        with opened(Video(128, 128, 8, 0, 0, 1), realtime=realtime) as network:
            made.append(np.stack(network.interpolate(rgb(a, 1), rgb(b, 2))))
            if realtime:
                best = network.levels() - 1
                assert wait(lambda: network.pick_level(1e9, best) == best)  # noqa: B023
                assert wait(lambda: network.pick_level(1e9, 0) == 0)  # noqa: B023
    assert all((m == made[0]).all() for m in made)
    if CACHED:
        assert list(tmp_path.glob('pipelines-*.bin'))


def wait(done, seconds=120):
    end = time.monotonic() + seconds
    while not (is_done := done()) and time.monotonic() < end:
        time.sleep(0.002)
    return is_done


@one_step
def test_playing_begins_before_all_levels_are_ready(opened, tmp_path):
    """The level that is asked for comes first, faster ones follow, and what the frames look like does not depend on that"""
    a, b = pictures(2, 128, 128)
    video, frames = Video(128, 128, 8, 0, 0, 1), (rgb(a, 1), rgb(b, 2))
    with opened(video) as network:
        levels = range(network.levels())
        expected = [np.stack(network.interpolate(*frames, 0.5, level)) for level in levels]
    for file in tmp_path.iterdir():
        file.unlink()
    with opened(video, realtime=True) as network:
        assert all(network.level_milliseconds(level) == 0 for level in levels)
        order = []

        def note():
            order.extend(level for level in levels if network.level_milliseconds(level) and level not in order)
            return len(order) == len(levels)

        assert network.pick_level(1e9, 1) == -1
        assert wait(note)
        assert order[0] == 1 and network.ready(0)  # a faster one follows by itself
        for level in levels:
            np.testing.assert_array_equal(np.stack(network.interpolate(*frames, 0.5, level)), expected[level])
    with opened(video, realtime=True) as network:  # nobody has asked for the better one: it takes no memory
        assert wait(lambda: network.pick_level(1e9, 0) == 0)
        time.sleep(0.5)
        assert network.level_milliseconds(1) == 0
        assert network.pick_level(1e9, 1, stays=True) == 0  # the one in use goes on until this one is ready
        assert wait(lambda: network.pick_level(1e-6, 1, stays=True) == 1)  # too slow, and it stays
        assert network.pick_level(1e-6, 1) == 0
    with opened(video, realtime=True) as network:  # at once, whether it is ready or not
        np.testing.assert_array_equal(np.stack(network.interpolate(*frames, 0.5, 1)), expected[1])
        assert wait(lambda: network.pick_level(1e-6, 1) == 0)  # all are too slow: the fastest one


@pytest.mark.skipif(BACKEND == 'cuda', reason='its kernels are compiled already')
@of_vulkan
def test_kernels_are_counted_while_they_are_compiled(opened):
    with opened(Video(128, 128, 8, 0, 0, 1), realtime=True) as network:
        level, seen = network.levels() - 1, []
        assert network.level_kernels(level) == (0, 0)

        def ready():
            seen.append(network.level_kernels(level))
            return network.ready(level)

        assert wait(ready)
        done, needed = zip(*(counts for counts in seen if counts[1]), strict=True)
        assert done[-1] == needed[-1] > 5 and len(set(needed)) == 1
        assert list(done) == sorted(done)


@of_vulkan
def test_closing_does_not_wait_for_the_compiler(engine, model, tmp_path):
    """Nor does a program that ends then crash: the driver may still work on a kernel. What is compiled by then is not lost"""
    script = f"""
import sys, time
sys.path.insert(0, {str(ROOT / 'python')!r})
from rife.library import Library, Video
library = Library({str(built('rife' if GPU else 'rife_emulated'))!r}, {BACKEND!r})
gpu = library.gpu({GPU!r}) if {GPU!r} else 0
for wait in (0, 0.05, 0.3, 1):
    network = library.open({str(model)!r}, Video(640, 360, 8, 1, 1), gpu=gpu, realtime=True, cache={str(tmp_path)!r})
    network.ready(network.levels() - 1)
    time.sleep(wait)
    begin = time.monotonic()
    network.close()
    print(time.monotonic() - begin)
"""
    done = subprocess.run([sys.executable, '-c', script], capture_output=True, text=True, timeout=200)
    assert done.returncode == 0, done.stderr
    assert all(float(seconds) < 0.5 for seconds in done.stdout.split()), done.stdout
    assert not CACHED or [file.suffix for file in tmp_path.iterdir()] == ['.bin']


@of_vulkan
def test_the_cache_after_an_update_of_the_driver(opened, tmp_path):
    """The driver ignores what another version of it wrote, and what it compiles now takes its place"""
    video = Video(128, 128, 8, 0, 0, 1)
    with opened(video) as network:
        network.interpolate(*(rgb(p, i) for i, p in enumerate(pictures(2, 128, 128))))
    sizes = {file: file.stat().st_size for file in tmp_path.iterdir()}
    assert len(sizes) == (1 if CACHED else 0)
    for file, size in sizes.items():
        file.write_bytes(bytes(4 * size))
    with opened(video) as network:
        network.interpolate(*(rgb(p, i) for i, p in enumerate(pictures(2, 128, 128))))
    assert all(0.5 * size < file.stat().st_size < 2 * size for file, size in sizes.items())


@of_vulkan
def test_two_programs_with_one_cache(opened, tmp_path):
    """Each adds its kernels to those of the other"""
    a, b = pictures(2, 128, 128)
    frames, video = (rgb(a, 1), rgb(b, 2)), Video(128, 128, 8, 0, 0, 1)
    with opened(video) as first, opened(video) as second:
        for network, level in ((first, 0), (second, first.levels() - 1)):
            network.interpolate(*frames, 0.5, level)
            network.close()
            sizes = [file.stat().st_size for file in tmp_path.iterdir()]
            if network is first:
                small = sizes
    assert not CACHED or len(sizes) == len(small) == 1 and sizes[0] > small[0]


def matrix_steps_on_integers(gpu):
    """Their shapes, as the driver names them"""
    said = subprocess.run(
        [built('rife', program=True), 'device.describe', f'device={gpu}'],
        capture_output=True,
        text=True,
        check=True,
    )
    return next(f['value'] for f in json.loads(said.stdout)['features'] if f['id'] == 'matrix_int8').split(', ')


@pytest.mark.parametrize('engine', [None] if GPU else ['16', '16 fp32'], indirect=True)
@pytest.mark.parametrize('h, w, lines', [(256, 384, 0), (513, 300, 256)])
def test_int8(engine, tmp_path, h, w, lines):
    """Against the same network in exact integers. Means that lie near a half fall to one side or the other, so the frames are not equal: as close to each other as the
    integer network is to the one in fp32. The weights in 8 bit are others than those in fp16, as after a training with rounding"""
    a, b = pictures(2, h, w)
    other = untrained(tmp_path / 'other.gguf', seed=1)
    write_codes(other, tmp_path / 'codes.gguf', *(torch.from_numpy(x[None, 1:2, :256, :256]) / 255 for x in (a, b)))
    path = untrained(tmp_path / 'both.gguf', int8=tmp_path / 'codes.gguf')
    options = dict(gpu=engine.gpu(GPU) if GPU else 0, cache=tmp_path, network_height=lines, off=ALL_PARTS)
    exact = Integers(path)
    refused = (
        'need the backend vulkan'
        if BACKEND != 'vulkan'
        else 'needs the matrix step 16 x 16 x 16 on fp16 and on 8-bit integers'
        if GPU and '16x16x16' not in matrix_steps_on_integers(engine.gpu(GPU))
        else ''
    )
    if refused:
        with pytest.raises(Error, match=refused):
            engine.open(path, Video(w, h, 8, 0, 0, 1), arithmetic='int8', **options)
        return
    with engine.open(path, Video(w, h, 8, 0, 0, 1), arithmetic='int8', **options) as network:
        for level in range(network.levels()):
            for t in (0.5, 0.4):
                made = network.interpolate(rgb(a, 1), rgb(b, 2), t, level)
                planes = (torch.from_numpy(x) / 255 for x in (a, b))
                expected = exact.planes(*planes, t, level, lines, rgb=True, off=ALL_PARTS)
                assert psnr(made, expected, 255) > 45, (level, t)


@one_step
@pytest.mark.parametrize('bits, order, half, given', [(8, 0, 1, 0), (10, 0, 0, 0), (8, 0, 0, 2), (8, 3, 0, 0), (16, 2, 0, 0), (32, 1, 0, 0)])  # fmt: skip
@pytest.mark.parametrize('ahead', [1, 6])
def test_frames_that_are_given_ahead(opened, bits, order, half, given, ahead):
    """Each from the same memory, which the next one overwrites, and several of them ahead of the first call, which are more than the GPU holds: the same pictures as from frames that
    each call is given"""
    h, w, most = 128, 256, {32: 1}.get(bits, 2**bits - 1)
    video = Video(w // (given or 1), h // (given or 1), bits, half, half, int(not half), *(w, h) if given else (0, 0), order=order)  # fmt: skip
    sources = []
    for p in pictures(8, h, w):
        planes = [x.astype(float) / 255 for x in p]
        if order:
            planes = [np.stack([*planes, planes[0]][: 3 if order in (1, 3) else 4], -1)]
        planes = [x[::2, ::2] if half and i else x for i, x in enumerate(planes)]
        sources.append(
            [np.ascontiguousarray((x * most).round() if bits < 32 else x).astype(video.dtype) for x in planes]
        )
    memory = [np.empty_like(x) for x in sources[0]]
    with opened(video) as network:
        plain = lambda i: frame(sources[i], 100 + i, video.rgb)
        there = lambda i: prepared(i, video.rgb)
        calls = [(i, t) for i in range(7) for t in (0.3, 0.6)]
        expected = [network.interpolate(plain(i), plain(i + 1), t, 0) for i, t in calls]
        passed, change = network.passed(plain(0)), network.compare(plain(0), plain(1))
        given_until = 0
        for (i, t), planes in zip(calls, expected, strict=True):
            while given_until <= min(i + ahead, 7):
                for to, x in zip(memory, sources[given_until], strict=True):
                    to[:] = x
                network.prepare(frame(memory, given_until, video.rgb), 0)
                for x in memory:
                    x[:] = 0
                given_until += 1
            if (i, t) == (0, 0.3):
                np.testing.assert_array_equal(network.passed(there(0))[0], passed[0])
                assert network.compare(there(0), there(1)).cut == change.cut
            made = network.interpolate(there(i), there(i + 1), t, 0)
            for x, y in zip(made, planes, strict=True):
                np.testing.assert_array_equal(x, y)
            if t == 0.6:
                network.release(i)


@one_step
def test_frames_that_are_given_ahead_in_any_order(opened):
    """From several threads, with a gap, for another level than the one they are used with, and some that nobody uses"""
    sources = pictures(6, 128, 256)
    with opened(Video(256, 128, 8, 0, 0, 1)) as network:
        best = network.levels() - 1
        expected = [
            network.interpolate(rgb(sources[i], 100 + 10 * i), rgb(sources[i + 1], 101 + 10 * i), 0.4, 0)
            for i in range(5)
        ]
        numbers = itertools.count(1000)

        def compute(n):
            i, a, b, unused = n % 5, next(numbers), next(numbers), next(numbers)
            network.prepare(rgb(sources[i], a), best if n % 3 else 0)
            network.prepare(rgb(sources[0], unused), 0)
            network.prepare(rgb(sources[i + 1], b), 0)
            made = network.interpolate(prepared(a, 1), prepared(b, 1), 0.4, 0)
            for x in (a, b, unused):
                network.release(x)
            return all((x == y).all() for x, y in zip(made, expected[i], strict=True))

        for gap in (0, 0.4):
            network.set_gap(gap)
            with ThreadPoolExecutor(6) as threads:
                assert all(threads.map(compute, range(30)))


@one_step
def test_frames_that_were_not_given_ahead(opened, engine):
    """Are refused, and what is there stays as it is"""
    a, b = pictures(2, 128, 256)
    with opened(Video(256, 128, 8, 0, 0, 1)) as network:
        expected = network.interpolate(rgb(a, 11), rgb(b, 12), 0.4, 0)
        network.release(7)
        network.prepare(rgb(a, 1), 0)
        for call in (lambda: network.interpolate(prepared(1, 1), prepared(2, 1), 0.4, 0), lambda: network.prepare(rgb(b, 1), 0)):  # fmt: skip
            with pytest.raises(Error, match='not prepared|prepared already'):
                call()
        np.testing.assert_array_equal(network.interpolate(prepared(1, 1), rgb(b, 2), 0.4, 0), expected)
        network.release(1)
        with pytest.raises(Error, match='not prepared'):
            network.interpolate(prepared(1, 1), rgb(b, 2), 0.4, 0)
