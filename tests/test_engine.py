"""The network against PyTorch, through the C interface. Mesa's Vulkan for the CPU runs the kernels here, with the matrix step written out; so every shape
of the step that GPUs have is tested without one. `cpu` is the engine for computers without a GPU. A real GPU: RIFE_GPU=<UUID as nvidia-smi shows it>, and RIFE_BACKEND=cuda for its other engine, on a Mac RIFE_BACKEND=vulkan."""

import itertools
import json
import os
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager

import check
import gguf
import numpy as np
import pytest
import reference
import sampler
import torch
from cases import (
    AVERAGED,
    CALLS,
    CASES,
    LUMA_ONLY,
    WIDTHS,
    check_width,
    compare,
    pictures,
    psnr,
    untrained,
    width_frames,
    width_model,
)
from codes import write_codes
from conftest import ABOUT, BACKEND, GPU, LAVAPIPE, ROOT, built, random_state
from convert import checked, layers, write
from reference import ALL_PARTS, CORRECTION, LOCAL_CORRECTION, SHARED_RUN, SPARSE_MOTION, Integers, Reference
from rife.library import PROCESSOR, Error, Library, Video, frame, prepared

pytestmark = pytest.mark.engine
CACHED = GPU and BACKEND == 'vulkan'  # Mesa's for the CPU keeps nothing, and CUDA compiles nothing

LACKS = os.environ.get('RIFE_LACKS')
PLAIN = 'plain', 'plain fp32', 'plain registers', 'plain texels', 'no fp16'

# For what does not depend on the shape of the matrix step
one_step = pytest.mark.parametrize('engine', [None] if GPU else ['16', 'cpu'], indirect=True)
of_vulkan = pytest.mark.parametrize('engine', [None if GPU else '16'], indirect=True)  # and not for the processor


@pytest.fixture(
    scope='module',
    params=[None] if GPU else [*('16', '16 fp32', '16 rows', '16 columns', '64'), *PLAIN, 'cpu'],
)
def engine(request, tmp_path_factory):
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
        library = built(('rife_faulty' if LACKS else 'rife') if GPU else 'rife_emulated')
        if not GPU:  # a library asks once what the GPU is: a copy for each of these
            library = shutil.copy(library, tmp_path_factory.mktemp('library'))
        yield Library(library, BACKEND)


class OnProcessor(Library):
    """The library whose GPU 0 is the processor"""

    def open(self, model, video, gpu=0, off=0, exact=True, **options):
        """exact: without the one part that it has beside those of the reference"""
        return super().open(model, video, gpu=PROCESSOR, off=off | (SPARSE_MOTION if exact else 0), **options)


@pytest.fixture(scope='module')
def model(tmp_path_factory):
    return untrained(tmp_path_factory.mktemp('model') / 'net.gguf')


def rgb(planes, id):
    return frame(list(planes), id)


@pytest.fixture
def opened(engine, model, tmp_path):
    def open(video, **options):
        return engine.open(model, video, gpu=engine.gpu(GPU) if GPU else 0, cache=tmp_path, **options)

    return open


@pytest.mark.parametrize('case', CASES)
def test_every_case(request, engine, tmp_path, case):
    """Also in the browser: cases.py"""

    def make(model, case, films, parts_off):
        a, b = (frame(p, i, full_range=not case.yuv, chroma_location=1) for i, p in enumerate(films))
        video = Video(case.w, case.h, 8, case.yuv, case.yuv, not case.yuv)
        options = {'network_height': case.lines, 'gpu': engine.gpu(GPU) if GPU else 0, 'cache': tmp_path}
        for off in parts_off:
            with engine.open(model, video, off=off, **options) as network:
                yield [network.interpolate(a, b, t, level) for level, t in CALLS]

    compare(request, 'processor' if isinstance(engine, OnProcessor) else BACKEND, case, make)


@pytest.mark.parametrize('engine', [None] if GPU else ['16', '16 fp32', 'cpu'], indirect=True)
@pytest.mark.parametrize('bits', [8, 10])
@pytest.mark.parametrize('format', ['rgb', '444', '420'])
def test_every_case_of_width(engine, tmp_path, bits, format):
    """A row of coefficients can end in the middle of a four-texel store."""
    model = width_model(tmp_path / 'width.gguf')
    net = Reference(model)
    sub, rgb = format == '420', format == 'rgb'
    for w in WIDTHS:
        films = width_frames(w, bits, sub)
        video = Video(w, 16, bits, sub, sub, rgb)
        with engine.open(model, video, gpu=engine.gpu(GPU) if GPU else 0, cache=tmp_path, off=ALL_PARTS) as network:
            made = network.interpolate(*(frame(f, i, full_range=True) for i, f in enumerate(films)), 0.5, 0)
        check_width(net, films, made, bits, rgb)


@pytest.mark.parametrize('colours, size', [(1, None), (3, None), (3, (128, 256)), (3, (192, 256))])
@pytest.mark.parametrize('engine', [None] if GPU else ['16 rows', '16 columns'], indirect=True)
def test_every_case_of_large_layers(engine, tmp_path, colours, size):
    """Without dilation, and large enough for the kernels that share what they read in group memory (conv_shared.slang, conv.cu): the smaller pictures of the
    other tests do not reach them, nor does a first block at 1 / 16. The emulated device counts as a small GPU,
    whose middling layers have the shapes for few tiles with the two small sizes. In RGB the second block is at 1 / 4: only a map that large has its input and
    first convolution in one kernel on every GPU (conv_shared.slang with CELLS, rgb_cells_4 of conv.cu)"""
    path = tmp_path / 'large.gguf'
    tensors = layers(random_state((192, 128, 96, 64, 24), 2, colours=colours))
    tensors['block.4.last.weight'] *= 8  # so that the flow of the full-resolution block shows in the picture
    scales = [8, 4 if colours == 3 else 8, 4, 2, 1]
    write(path, tensors, 'large', scales, None, 'bspline9', [(0, 3), (0, 4)], **ABOUT)
    h, w = size or ((1080, 1920) if GPU else (360, 640))
    a, b = pictures(2, h, w, grain=0.05)
    options = {'gpu': engine.gpu(GPU) if GPU else 0, 'cache': tmp_path, 'off': ALL_PARTS}
    with engine.open(path, Video(w, h, 8, 0, 0, 1), **options) as network:
        for level in (0, 1):
            made = network.interpolate(rgb(a, 1), rgb(b, 2), 0.5, level)
            expected = Reference(path).planes(
                *(torch.from_numpy(x) / 255 for x in (a, b)), 0.5, level, rgb=True, off=ALL_PARTS
            )
            assert psnr(made, expected, 255) > 55, level


@pytest.mark.parametrize('widths', [(48, 80), (40, 88), (56, 20), (72, 8)])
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


@pytest.mark.skipif(bool(GPU), reason='only the processor does so')
@pytest.mark.parametrize('engine', ['cpu'], indirect=True)
def test_motion_between_every_second_pixel(engine, tmp_path):
    """The one approximation of the processor, SPARSE_MOTION: at another time than that of the run the motion is linear between places two pixels apart. Close to the reference where
    motion is smooth, as here; and without it the pictures are others, so the option is there"""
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


def cut_everywhere(cache, library, kernels, cut, version):
    """The file of `rife_tune` as if this cut were the fastest for every layer"""
    gpu = library.describe_gpu(library.gpu(GPU) if GPU else 0).contents
    lines = ['\t'.join(('blocks', gpu.driver.decode(), version, kernels))]
    layers = itertools.product(
        ('lrelu', 'res', 'last', 'flow'),
        (16, 24, 48, 64, 96, 128, 192),
        (5, 16, 24, 48, 64, 96, 128, 192, 13 * 4, 20, 13, 16),
        (4, 9),
    )
    for (mode, inputs, outputs, taps), step in itertools.product(set(layers), range(30)):
        lines.append('\t'.join(map(str, ('cut', f'{mode} {inputs} {outputs} {taps}', round(8 * 1.4**step), *cut))))
    (cache / f'tuned-{gpu.id.decode()}.txt').write_text('\n'.join(lines) + '\n')


@pytest.mark.skipif(bool(GPU), reason='a GPU has its own kind')
@pytest.mark.parametrize('engine', ['plain', '64'], indirect=True)
def test_maps_of_encoder_and_last_block_are_chosen_separately(engine, opened, tmp_path):
    """Two exits share the encoder. Changing the last block must leave the first exit alone."""
    a, b = pictures(2, 128, 256, grain=0.2)
    gpu = engine.describe_gpu(0).contents

    with opened(Video(256, 128, 8, 0, 0, 1)) as network:
        kernels = network.kernels()

    def made(encoder, last):
        lines = ['\t'.join(('blocks', gpu.driver.decode(), engine.version(), kernels))]
        for layer, kind in [('encoder maps', encoder), ('full maps', last)]:
            lines.append(f'cut\t{layer}\t32768\t{kind}\t0\t0')
        (tmp_path / f'tuned-{gpu.id.decode()}.txt').write_text('\n'.join(lines) + '\n')
        with opened(Video(256, 128, 8, 0, 0, 1)) as network:
            return [network.interpolate(rgb(a, 1), rgb(b, 2), level=i) for i in (0, 1)]

    buffers, mixed, images = made(1, 1), made(1, 2), made(2, 2)
    assert np.array_equal(buffers[0], mixed[0])
    assert not np.array_equal(buffers[1], mixed[1])
    assert not np.array_equal(mixed[0], images[0])
    for i in (0, 1):
        assert psnr(buffers[i], [torch.from_numpy(u) / 255 for u in images[i]], 255) > 55


@of_vulkan
def test_invalid_output_cut(engine, opened, tmp_path):
    """A row step of ten makes adjacent eight-row workgroups write the same pixels."""
    video = Video(256, 128, 8, 0, 0, 1)
    a, b = pictures(2, 128, 256)
    gpu = engine.describe_gpu(engine.gpu(GPU) if GPU else 0).contents
    with opened(video) as network:
        usual = network.interpolate(rgb(a, 1), rgb(b, 2))
        header = '\t'.join(('blocks', gpu.driver.decode(), engine.version(), network.kernels()))
    (tmp_path / f'tuned-{gpu.id.decode()}.txt').write_text(header + '\ncut\toutput rows\t32768\t10\t0\t0\n')
    with opened(video) as network:
        assert np.array_equal(network.interpolate(rgb(a, 1), rgb(b, 2)), usual)


def test_every_cut_computes_the_same(engine, opened, tmp_path):
    if isinstance(engine, OnProcessor):
        pytest.skip('the processor has no cuts')
    a, b = pictures(2, 128, 256, grain=0.2)

    def made():
        with opened(Video(256, 128, 8, 0, 0, 1)) as network:
            return network.kernels(), network.interpolate(rgb(a, 1), rgb(b, 2))

    kernels, usual = made()
    if BACKEND == 'metal':
        cuts = [(4, 1, 4), (2, 8, 2)]
    elif kernels.startswith('plain'):
        cuts = [(8, 32, 0), (32, 1, 0)]
        if os.environ.get('RIFE_STEP') in ('plain', 'plain fp32'):
            cuts.append((0, 0, 1))
    else:
        cuts = [(1, 0, 0)] if '64x64' in kernels else [(1, 8, 1), (2, 3, 2)]
        cuts = cuts[:1] if BACKEND == 'cuda' else cuts  # nobody has compiled the other one for it
    used = None
    for cut in cuts:
        cut_everywhere(tmp_path, engine, kernels, cut, engine.version())
        _, planes = made()
        if not np.array_equal(planes, usual):
            used = cut
        assert psnr(planes, [torch.from_numpy(u) / 255 for u in usual], 255) > 58, cut
    assert used  # sums in another order round differently
    cut_everywhere(tmp_path, engine, kernels, used, '0.2.3')
    assert np.array_equal(made()[1], usual)


@pytest.fixture(scope='module', params=[LUMA_ONLY, AVERAGED], ids=['points', 'averages'])
def luma_only(tmp_path_factory, request):
    """Of what the network reads only the luma has full resolution"""
    return untrained(tmp_path_factory.mktemp('model') / 'luma_only.gguf', structure=request.param)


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
    for width in 1, 1.2:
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
@pytest.mark.parametrize('bits, full_range, chroma_location', [(8, 0, 0), (10, 1, 5)])
def test_colours_of_a_video_for_a_network_that_sees_rgb(
    engine, tmp_path, monkeypatch, bits, full_range, chroma_location
):
    """BT.709. Grain, and weights that take the picture into the flow: with another range, matrix or place of the colours the output is another one"""
    if GPU:
        monkeypatch.setattr(reference, 'sample', sampler.sample)
        monkeypatch.setattr(reference, 'warp', sampler.warp)
    h, w = 120, 250
    path = tmp_path / 'net.gguf'
    tensors = layers(random_state((32, 16), 2, colours=3))
    for k in range(2):
        tensors[f'block.{k}.last.weight'] *= 10
    write(path, tensors, 'colours', [8, 4], None, 'bilinear', [(0, 1)], **ABOUT)
    most = 2**bits - 1
    frames = [
        [
            np.ascontiguousarray(p[:: 2 if i else 1, :: 2 if i else 1].astype(np.uint16 if bits > 8 else np.uint8))
            << bits - 8
            for i, p in enumerate(planes)
        ]
        for planes in pictures(2, h, w, 0.3)
    ]
    options = {'gpu': engine.gpu(GPU) if GPU else 0, 'cache': tmp_path, 'off': ALL_PARTS}
    with engine.open(path, Video(w, h, bits, 1, 1), **options) as network:
        given = [frame(p, i, full_range=full_range, chroma_location=chroma_location) for i, p in enumerate(frames)]
        made = network.interpolate(*given, 0.5, 0)
    tried, colours = {}, Reference.colours
    for full, location in ((full_range, chroma_location), (1 - full_range, chroma_location), (full_range, 3)):
        planes = ([torch.from_numpy(p.astype(np.float32)) / most for p in f] for f in frames)
        read = {'bits': bits, 'full_range': bool(full), 'off': ALL_PARTS}
        # the output takes the place of the samples too: only the network's is changed
        with monkeypatch.context() as patch:
            patch.setattr(Reference, 'colours', staticmethod(lambda p, f, b, _, at=location: colours(p, f, b, at)))
            expected = Reference(path).planes(*planes, 0.5, 0, chroma_location=chroma_location, **read)
        tried[full, location] = psnr(made, expected, most)
    right = tried.pop((full_range, chroma_location))
    assert right > 50 and max(tried.values()) < right - 3, (right, tried)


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
    for step in PLAIN:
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


@contextmanager
def plain_control(path, video, tmp_path, registers=False):
    """Measure the replacement kernels before injecting a fault. A library enumerates its kernels just once."""
    cache = tmp_path / 'control'
    with pytest.MonkeyPatch.context() as patch:
        patch.setenv('RIFE_STEP', 'plain registers' if registers else 'plain')
        patch.setenv('RIFE_LACKS', 'shaderFloat16' if registers else 'VK_KHR_cooperative_matrix')
        library = Library(shutil.copy(built('rife_faulty' if GPU else 'rife_emulated'), tmp_path))
        gpu = library.gpu(GPU) if GPU else 0
        with library.open(path, video, gpu=gpu, cache=cache) as network:
            assert network.kernels() == ('plain fp32' if registers else 'plain')
            yield network, library.checks(gpu, cache)[0][3]


@pytest.mark.parametrize('engine', [None] if GPU else ['16', 'plain registers'], indirect=True)
def test_wrong_kernels_are_not_used(engine, unchecked, tmp_path, monkeypatch):
    """The film uses the next working kernels, and the note says which part of the network was wrong."""
    if GPU and (BACKEND != 'vulkan' or not engine.describe_gpu(engine.gpu(GPU)).contents.kernels.startswith(b'matrix')):
        pytest.skip('has no such kernels')
    path, _ = unchecked
    faulty = Library(built('rife_faulty')) if GPU else engine
    gpu, cache = faulty.gpu(GPU) if GPU else 0, tmp_path / 'cache'
    video = Video(256, 128, 8, 0, 0, 1)
    a, b = pictures(2, 128, 256)
    registers = not GPU and os.environ['RIFE_STEP'] == 'plain registers'
    replacement = 'plain fp32' if registers else 'plain'
    first = 'features' if registers else 'block.1'
    frames = rgb(a, 1), rgb(b, 2)
    reference = Reference(path)
    with plain_control(path, video, tmp_path, registers) as (control, check_db):
        expected = [
            reference.planes(*(torch.from_numpy(x) / 255 for x in (a, b)), 0.5, level, rgb=True)
            for level in range(control.levels())
        ]
        scores = [psnr(control.interpolate(*frames, 0.5, level), right, 255) for level, right in enumerate(expected)]
    monkeypatch.setenv('RIFE_FAULT', 'encoder.1' if registers else 'block.1')
    with faulty.open(path, video, gpu=gpu, cache=cache) as network:
        assert network.kernels() == replacement
        for level, score in enumerate(scores):
            made = network.interpolate(*frames, 0.5, level)
            assert psnr(made, expected[level], 255) >= score - 1, level
    wrong, right = faulty.checks(gpu, cache)
    assert wrong[1].startswith('plain' if registers else 'matrix')
    assert wrong[2] == 'wrong' and wrong[4].startswith(f'wrong from {first} on: ')
    assert right[1:3] == (replacement, 'right') and right[3] >= check_db - 1


@pytest.mark.skipif(not LAVAPIPE, reason="needs Mesa's Vulkan for the CPU")
@pytest.mark.parametrize('npu_wait', ['event', 'semaphore'])
def test_takeover_after_every_launch(unchecked, tmp_path, monkeypatch, npu_wait):
    """Submit every prefix of a frame on Mesa. The retry and the next frame must use and report the checked replacement.
    Takes over 5 s because losing the DSP opens a new Vulkan device each time."""
    monkeypatch.setenv('RIFE_STEP', '16')
    path, _ = unchecked
    video = Video(128, 64, 8, 0, 0, 1)
    planes = pictures(4, 64, 128)
    frames = [rgb(p, i) for i, p in enumerate(planes)]
    expected = [
        Reference(path).planes(*(torch.from_numpy(x) / 255 for x in planes[i : i + 2]), 0.4, rgb=True, shared=False)
        for i in (1, 2)
    ]
    with plain_control(path, video, tmp_path) as (control, _):
        scores = [
            psnr(control.interpolate(*frames[i : i + 2], 0.4, outputs=1), right, 255)
            for i, right in enumerate(expected, 1)
        ]
    monkeypatch.setenv('RIFE_DSP_ENDS', '-1')
    (tmp_path / 'faulty').mkdir()
    library = Library(shutil.copy(built('rife_emulated'), tmp_path / 'faulty'))
    monkeypatch.setenv('RIFE_FAULT', 'block.1')  # the GPU alone fails its first check
    checked_cache = tmp_path / 'checked'
    for launch in range(256):
        cache = tmp_path / str(launch)
        if launch:
            shutil.copytree(checked_cache, cache)
        monkeypatch.setenv('RIFE_DSP_ENDS', '-1')
        with library.open(path, video, cache=cache, npu_wait=npu_wait) as network:
            assert ' + ' in network.kernels()
            network.interpolate(*frames[:2], 0.4, outputs=1)
            monkeypatch.setenv('RIFE_DSP_ENDS', str(launch))
            retry = network.interpolate(*frames[1:3], 0.4, outputs=1)
            if ' + ' in network.kernels():
                assert launch > 0
                return
            following = network.interpolate(*frames[2:], 0.4, outputs=1)
            for made, right, score in zip((retry, following), expected, scores, strict=True):
                assert psnr(made, right, 255) >= score - 1, launch
            assert network.kernels() == 'plain'
        if not launch:  # remember both checks without accumulating losses that disable the DSP
            monkeypatch.setenv('RIFE_DSP_ENDS', '-1')
            with library.open(path, video, cache=cache, npu_wait=npu_wait):
                shutil.copytree(cache, checked_cache)
    pytest.fail('the emulated DSP never finished the frame')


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
    assert r.stdout.startswith('{"commit": "'), 'nobody could say later which engine was timed'
    assert (r.returncode, 'wrong' in r.stderr) == (int(wrong), wrong), r.stdout + r.stderr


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
def test_ends_of_an_interval(opened):
    pictures_ = pictures(2, 64, 128)
    frames = [rgb(p, i) for i, p in enumerate(pictures_)]
    with opened(Video(128, 64, 8, 0, 0, 1), output_filter='bilinear') as network:
        for i in (0, 1):
            for outputs in (1, 0):
                np.testing.assert_array_equal(network.interpolate(*frames, i, outputs=outputs), pictures_[i])
            near = np.nextafter(np.float32(i), np.float32(1 - i))
            assert np.abs(np.stack(network.interpolate(*frames, near)).astype(int) - pictures_[i]).max() <= 1


@one_step
def test_misaligned_rows(opened):
    h, w = 64, 129
    data = np.zeros((h, w, 3), np.float32)
    bad = np.ndarray(data.shape, data.dtype, buffer=bytearray(data.nbytes + 1), offset=1)
    with opened(Video(w, h, 32, 0, 0, 1, order=1)) as network:
        with pytest.raises(Error, match='align'):
            network.passed(frame([bad]))
        with pytest.raises(Error, match='align'):
            network.interpolate(frame([data]), frame([data], 1), out=[bad])
        for stride in (data.strides[0] - 4, data.strides[0] + 1, -sys.maxsize - 1):
            f = frame([data])
            f.stride[0] = stride
            with pytest.raises(Error, match='stride|align'):
                network.prepare(f, 0)


@one_step
def test_a_single_output_has_a_run_of_its_own(opened, model):
    """50 to 60 frames per second: one output between two frames. The caller says so, or how many there are; what came before says nothing"""
    frames = pictures(3, 128, 256)
    with opened(Video(256, 128, 8, 0, 0, 1)) as network:
        for i, t, outputs in ((0, 0.8, 1), (1, 0.6, 2), (1, 0.8, 0), (1, 0.6, 1)):
            made = network.interpolate(rgb(frames[i], i), rgb(frames[i + 1], i + 1), t, outputs=outputs)
            sources = (torch.from_numpy(x) / 255 for x in frames[i : i + 2])
            assert psnr(made, Reference(model).planes(*sources, t, rgb=True, shared=outputs != 1), 255) > 55


@one_step
@pytest.mark.parametrize(
    'h, w, bits, size', [(128, 256, 8, None), (720, 1000, 8, None), (396, 700, 10, None), (720, 1000, 8, (333, 240))]
)
def test_cuts_are_found_on_the_gpu_too(engine, opened, h, w, bits, size):
    """By the same measure, also of frames that are larger than those that come back"""
    a, b, _, _, c = (
        np.stack([x[0].astype(np.uint16 if bits > 8 else np.uint8) << (bits - 8)] * 3) for x in pictures(5, h, w)
    )
    cut = c[:, ::-1, ::-1].copy()
    video = Video(*size, bits, 0, 0, 0, w, h) if size else Video(w, h, bits, 0, 0)
    with opened(video) as network:
        network.interpolate(rgb(a, 0), rgb(b, 1))
        for i, (x, y) in enumerate([(a, b), (b, c), (c, cut), (cut, cut)]):
            there, here = network.compare(rgb(x, i), rgb(y, i + 1)), engine.compare(video, rgb(x, i), rgb(y, i + 1))
            assert abs(there.cut - here.cut) < 0.01
            assert abs(there.brightest - here.brightest) < (
                0.3 if size else 0.1
            )  # pixels made smaller are rounded there


@one_step
def test_opens_and_closes_again_and_again(opened, tmp_path):
    a, b = pictures(2, 128, 128)
    made = []
    modes = list(itertools.product(('event', 'semaphore'), (True, False)))
    for npu_wait, realtime in modes * (5 if GPU else 1):  # a driver may give up after 16 times
        with opened(Video(128, 128, 8, 0, 0, 1), realtime=realtime, npu_wait=npu_wait) as network:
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


@pytest.mark.skipif(bool(GPU), reason='for the matrix step 64 x 64 x 16')
@pytest.mark.parametrize('engine', ['64'], indirect=True)
def test_a_first_start_compiles_few_kernels(opened):
    """Adreno's compiler takes half a second for each one with matrix steps. More of them than here: is one there twice, with other values of a constant that it
    does not read?"""
    planes = pictures(2, 384, 512)
    with opened(Video(512, 384, 8, 0, 0, 1)) as network:
        network.interpolate(rgb(planes[0], 1), rgb(planes[1], 2), 0.5, 0)
        assert 0 < network.level_kernels(0)[1] <= 24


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


through_a_layer = pytest.mark.skipif(
    sys.platform != 'darwin' or BACKEND != 'vulkan', reason='for Vulkan over Metal: RIFE_BACKEND=vulkan on a Mac'
)


@through_a_layer
@one_step
def test_a_layer_has_a_time_for_every_frame(opened):
    """MoltenVK may give both ends of a submission the same one"""
    a, b = pictures(2, 128, 128)
    with opened(Video(128, 128, 8, 0, 0, 1)) as network:
        network.interpolate(rgb(a, 1), rgb(b, 2), 0.5, 1)
        assert network.milliseconds > 0


@through_a_layer
def test_images_with_a_memory_of_their_own_are_refused(model, tmp_path):
    """MoltenVK without heaps, and maps where the processor does not see them: pictures were wrong, and nothing said so"""
    script = f"""
import sys
sys.path.insert(0, {str(ROOT / 'python')!r})
from rife.library import Error, Library, Video
try:
    Library({str(built('rife_faulty'))!r}, 'vulkan').open({str(model)!r}, Video(128, 128, 8, 0, 0, 1), cache={str(tmp_path)!r})
except Error as e:
    print(e)
"""
    environment = os.environ | {'MVK_CONFIG_USE_MTLHEAP': '0', 'RIFE_LACKS': 'visible memory'}
    done = subprocess.run([sys.executable, '-c', script], capture_output=True, text=True, env=environment)
    assert 'does not show what is in the buffer' in done.stdout, done.stderr


def matrix_steps_on_integers(gpu):
    """Their shapes, as the driver names them"""
    said = subprocess.run(
        [built('rife', program=True), 'device.describe', f'device={gpu}'],
        capture_output=True,
        text=True,
        check=True,
    )
    return next(f['value'] for f in json.loads(said.stdout)['features'] if f['id'] == 'matrix_int8').split(', ')


@pytest.mark.parametrize('engine', [None] if GPU else ['16', '16 rows'], indirect=True)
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
@pytest.mark.parametrize('bits, order, half, given', [(8, 0, 1, 0), (10, 0, 1, 1), (8, 3, 0, 0), (32, 1, 0, 1)])
def test_a_new_frame_depends_only_on_its_arguments(opened, bits, order, half, given):
    """And on what its two frames were when they were given: not on the calls before or beside it, nor on where the engine has the frames by then"""
    h, w, most = 128, 256, {32: 1}.get(bits, 2**bits - 1)
    size = (w * 2 // 3, h * 2 // 3) if given else (w, h)
    video = Video(*size, bits, half, half, int(not half), *(w, h) if given else (0, 0), order=order)
    film = []
    for p in pictures(6, h, w):
        planes = [x[::2, ::2] / 255 if half and i else x / 255 for i, x in enumerate(p)]
        planes = [np.stack(planes, -1)] if order else planes
        film.append([np.ascontiguousarray((x * most).round() if bits < 32 else x).astype(video.dtype) for x in planes])
    told = lambda i, id: frame(film[i], id, full_range=1, chroma_location=1)
    calls = [(i, i + 1, t) for i in range(5) for t in ((0.4, 0.8) if i % 2 else (0.2, 0.6))] + [
        (0, 5, 0.3),
        (4, 1, 0.7),
    ]

    def ahead(network, i, id, level):
        memory = [x.copy() for x in film[i]]
        network.prepare(frame(memory, id, full_range=1, chroma_location=1), level)
        for x in memory:  # it is free for the next frame
            x[:] = 0

    def same(network, asked, level, threads=1, by=prepared):
        with ThreadPoolExecutor(threads) as pool:
            made = list(pool.map(lambda c: network.interpolate(by(c[0]), by(c[1]), c[2], level), asked))
        return [c for c, m in zip(asked, made, strict=True) if any((x != y).any() for x, y in zip(m, right[level][c], strict=True))]  # fmt: skip

    with opened(video) as network:
        right = [
            {c: network.interpolate(told(c[0], n), told(c[1], n + 1), c[2], level) for n, c in zip(itertools.count(100 * (level + 1), 2), calls)}
            for level in range(network.levels())
        ]  # fmt: skip
        assert len({b''.join(x.tobytes() for x in made) for made in right[0].values()}) == len(calls)
        passed, change = network.passed(told(0, 90)), network.compare(told(0, 90), told(1, 91))
    mixed = np.random.default_rng(1)
    shuffled = lambda: [calls[i] for i in mixed.permutation(len(calls))]
    with opened(video) as network:
        assert not same(network, shuffled() + shuffled(), 1, 4, lambda i: told(i, 10 + i))
        for i in (0, 1):  # these are still on the GPU
            ahead(network, i, i, 0)
        assert not same(network, calls[:2], 0)
        for i in range(2, 6):  # more than it holds: the first ones are pushed out
            ahead(network, i, i, 1)
        ahead(network, 0, 6, 1)  # nobody uses it
        for level, gap in ((0, 0), (1, 0.4)):
            network.set_gap(gap)
            assert not same(network, shuffled() + shuffled(), level, 4)
        for x, y in zip(network.passed(prepared(0)), passed, strict=True):
            np.testing.assert_array_equal(x, y)
        there = network.compare(prepared(0), prepared(1))
        assert (there.cut, there.brightest) == (change.cut, change.brightest)
        for i in range(7):
            network.release(i)


@one_step
def test_frames_that_were_not_given_ahead(opened, engine):
    """Are refused, and what is there stays as it is"""
    a, b = pictures(2, 128, 256)
    with opened(Video(256, 128, 8, 0, 0, 1)) as network:
        expected = network.interpolate(rgb(a, 11), rgb(b, 12), 0.4, 0)
        network.release(7)
        network.prepare(rgb(a, 1), 0)
        for call in (lambda: network.interpolate(prepared(1), prepared(2), 0.4, 0), lambda: network.prepare(rgb(b, 1), 0)):  # fmt: skip
            with pytest.raises(Error, match='not prepared|prepared already'):
                call()
        np.testing.assert_array_equal(network.interpolate(prepared(1), rgb(b, 2), 0.4, 0), expected)
        network.release(1)
        with pytest.raises(Error, match='not prepared'):
            network.interpolate(prepared(1), rgb(b, 2), 0.4, 0)
