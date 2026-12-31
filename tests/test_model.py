import argparse
import importlib.util
import os
import struct
import sys

import gguf
import numpy as np
import pytest
import torch
from conftest import ABOUT, random_state
from convert import layers, level_of, write
from reference import ALL_PARTS, Reference
from rife.library import Video

VIDEO = Video(64, 48, 8, 1, 1)


def test_opens_a_converted_model(library, small_model):
    with library.open(small_model, VIDEO) as network:
        assert network.levels() == 2


def test_the_whole_picture_is_already_a_level(library, tmp_path):
    path = tmp_path / 'm.gguf'
    levels = [(0, 360, 0), (0, 720, 1), (0, 0, 1)]
    write(path, layers(random_state((32, 16), 2)), 'levels', [4, 2], levels=levels, **ABOUT)
    with library.open(path, Video(1280, 720, 8, 1, 1)) as network:
        assert [network.level_name(i) for i in range(network.levels())] == ['360-1', '720-2']
        assert network.find_level('full-2').level == network.find_level('720-2').level == 1


def test_opens_a_network_with_only_luma_at_full_resolution(library, tmp_path):
    """The converter reads the structure from the weights, the library from the file"""
    path = tmp_path / 'm.gguf'
    state = random_state((32, 16), 2, feature_stride=2, image_stem=True, output_stride=4)
    state = {k: v for k, v in state.items() if not k.startswith('module.block1.convblock.1')}
    write(path, layers(state), 'luma only', [4, 1], **ABOUT)
    with library.open(path, VIDEO) as network:
        assert network.levels() == 1
    value = lambda key: gguf.GGUFReader(path).fields[key].contents()
    assert value('rife.feature_stride') == 2 and value('rife.block.resconvs') == [2, 1]
    assert value('rife.block.image_stem') == [0, 1] and value('rife.block.output_stride') == [1, 4]


def test_inputs_from_averages_need_a_program_that_knows_them(library, tmp_path):
    """Nothing in the weights shows them, so the version of the file keeps older programs from computing something else"""
    path = tmp_path / 'm.gguf'
    for area_inputs, version in ((False, 1), (True, 2)):
        write(path, layers(random_state((32, 16), 2)), 'averages', [4, 2], area_inputs=area_inputs, **ABOUT)
        assert gguf.GGUFReader(path).fields['rife.version'].contents() == version
        with library.open(path, VIDEO) as network:
            assert network.levels() == 1


@pytest.mark.parametrize(
    'key, value, message',
    [
        ('rife.version', 3, 'another version of rife.cpp'),
        ('rife.area_inputs', 2, 'rife.area_inputs is 2'),
        ('rife.feature_stride', 3, 'rife.feature_stride is 3'),
        ('rife.block.output_stride', [1, 2], 'block 1 has impossible numbers'),
        ('rife.block.image_stem', [0], 'different lengths'),
        ('rife.feature_stride', 1, 'encoder.3.weight is 4 x 16 x 3 x 3, the network needs 16 x 4 x 4 x 4'),
    ],
)
def test_refuses_an_impossible_structure(library, tmp_path, monkeypatch, key, value, message):
    add, add_uint32 = gguf.GGUFWriter.add_key_value, gguf.GGUFWriter.add_uint32
    monkeypatch.setattr(gguf.GGUFWriter, 'add_key_value', lambda f, k, v, *a: add(f, k, value if k == key else v, *a))
    monkeypatch.setattr(gguf.GGUFWriter, 'add_uint32', lambda f, k, v: add_uint32(f, k, value if k == key else v))
    state = random_state((32, 16), 2, feature_stride=2, image_stem=True, output_stride=4)
    write(tmp_path / 'm.gguf', layers(state), 'wrong', [4, 1], area_inputs=True, **ABOUT)
    with pytest.raises(RuntimeError, match=message):
        library.open(tmp_path / 'm.gguf', VIDEO)


def test_reads_how_wide_the_filter_of_the_reduced_picture_is(library, tmp_path):
    path = tmp_path / 'm.gguf'
    for width, message in ((None, None), (1.2, None), (0.5, 'rife.reduction_width is 0.5'), (float('nan'), 'is nan')):
        options = {} if width is None else {'reduction_width': width}
        write(path, layers(random_state((32, 16), 2)), 'width', [4, 2], **options, **ABOUT)
        assert ('rife.reduction_width' in gguf.GGUFReader(path).fields) == (width is not None)
        if message:
            with pytest.raises(RuntimeError, match=message):
                library.open(path, VIDEO)
        else:
            library.open(path, VIDEO).close()


def test_weights_for_rgb_stay_so_unless_they_are_folded(library, tmp_path):
    path, state = tmp_path / 'm.gguf', random_state((32, 16), 2, colours=3)
    for fold, inputs in ((False, [3, 15, 28]), (True, [1, 11, 24])):
        write(path, layers(state, fold), 'colours', [4, 2], **ABOUT)
        # Never kept in a variable: Windows does not let a file be written that is still read
        assert ('rife.input' in gguf.GGUFReader(path).fields) != fold  # missing: luma, as in every file before
        shapes = {t.name: t.shape.tolist()[::-1] for t in gguf.GGUFReader(path).tensors}
        assert [shapes[f'{n}.weight'][1] for n in ('encoder.0', 'block.0.entry.0', 'block.1.entry.0')] == inputs
        library.open(path, VIDEO).close()
    write(path, layers(random_state((32, 16), 2, feature_stride=2, colours=3)), 'other', [4, 2], **ABOUT)
    with pytest.raises(RuntimeError, match='networks for RGB only with'):
        library.open(path, VIDEO)


def broken(path, tmp_path, change):
    data = bytearray(path.read_bytes())
    out = tmp_path / 'broken.gguf'
    out.write_bytes(change(data))
    return out


@pytest.mark.parametrize(
    'change, message',
    [
        (lambda d: d[: len(d) // 2], 'cut off'),
        (lambda d: d.replace(b'encoder.1.bias\x01', b'encoder.1.bias\x09'), 'number of dimensions'),
        (
            lambda d: d.replace(
                struct.pack('<14sIQ', b'encoder.1.bias', 1, 16), struct.pack('<14sIQ', b'encoder.1.bias', 1, 2**32 + 16)
            ),
            'dimension too large',
        ),
        (lambda d: b'', 'not a GGUF file'),
        (lambda d: d.replace(b'rife.output_filter', b'rife.output_fi1ter'), 'no rife.output_filter'),
        (lambda d: d.replace(b'encoder.1.bias', b'encoder.7.bias'), 'no place for the tensor encoder.7.bias'),
        (lambda d: d.replace(b'catmull_rom', b'catmull_rum'), 'unknown output filter catmull_rum'),
    ],
)
def test_refuses_a_broken_file(library, small_model, tmp_path, change, message):
    with pytest.raises(RuntimeError, match=message):
        library.open(broken(small_model, tmp_path, change), VIDEO)


def test_refuses_weights_that_do_not_fit_the_description(library, tmp_path):
    tensors = layers(random_state((32, 16), 2))
    tensors['block.1.res.0.weight'] = tensors['block.1.res.0.weight'][:, :-1]
    write(tmp_path / 'm.gguf', tensors, 'wrong', [4, 2], **ABOUT)
    with pytest.raises(
        RuntimeError, match='block.1.res.0.weight is 16 x 15 x 3 x 3, the network needs 16 x 16 x 3 x 3'
    ):
        library.open(tmp_path / 'm.gguf', VIDEO)


def test_holds_every_released_weight(release, tmp_path):
    """Values that went through fp16 and `beta` once, read back from the file."""
    state = torch.load(release / 'flownet.pkl', map_location='cpu', weights_only=True)
    path = tmp_path / 'm.gguf'
    write(path, layers(state), 'release', [32, 16, 8, 4, 1], **ABOUT)
    read = {t.name: t.data.reshape(t.shape.tolist()[::-1]) for t in gguf.GGUFReader(path).tensors}
    used = [k for k in state if not k.startswith(('module.teacher', 'module.caltime')) and not k.endswith('beta')]
    assert len(read) == len(used)
    np.testing.assert_array_equal(read['block.2.last.weight'], state['module.block2.lastconv.0.weight'].half().numpy())
    w, beta = (state[f'module.block4.convblock.3.{n}'] for n in ('conv.weight', 'beta'))
    np.testing.assert_array_equal(read['block.4.res.3.weight'], (w * beta.view(-1, 1, 1, 1)).half().numpy())


def test_reference_equals_the_release(release, tmp_path, monkeypatch):
    """The network that the kernels are checked against is the published one; folded to luma, it still is for grey pictures"""
    clone = os.environ.get('PRACTICAL_RIFE') or pytest.skip('PRACTICAL_RIFE is not set')
    monkeypatch.setitem(sys.modules, 'model', type(sys)('model'))
    for name, file in (('model.warplayer', f'{clone}/model/warplayer.py'), ('ifnet', release / 'IFNet_HDv3.py')):
        spec = importlib.util.spec_from_file_location(name, file)
        module = importlib.util.module_from_spec(spec)
        monkeypatch.setitem(sys.modules, name, module)
        spec.loader.exec_module(module)
        module.device = torch.device('cpu')

    state = torch.load(release / 'flownet.pkl', map_location='cpu', weights_only=True)
    net = module.IFNet()
    used = {k: v for k, v in state.items() if not k.startswith(('module.teacher', 'module.caltime'))}
    net.load_state_dict({k.removeprefix('module.'): v for k, v in used.items()})
    g = torch.Generator().manual_seed(0)
    path = tmp_path / 'm.gguf'
    for fold in (False, True):
        write(path, layers(state, fold), 'release', [32, 16, 8, 4, 1], output_filter='bilinear', **ABOUT)
        small = torch.rand(1, 1 if fold else 3, 17, 25, generator=g)
        base = torch.nn.functional.interpolate(small, size=(128, 256), mode='bicubic').clamp(0, 1).expand(1, 3, -1, -1)
        a, b = base, base.roll((3, 5), (2, 3))
        with torch.inference_mode():
            expected = net(torch.cat((a, b), 1), 0.4, [32, 16, 8, 4, 1])[2][-1]
        difference = (Reference(path)(a, b, 0.4, off=ALL_PARTS) - expected).abs().max().item()
        assert difference < 2e-3  # half a step of 8 bits; fp16 weights and beta folded into them


def test_levels_are_given_with_the_number_of_blocks():
    assert [level_of(name) for name in ('480-4', 'full-5')] == [(480, 3), (0, 4)]
    with pytest.raises(argparse.ArgumentTypeError, match='all/4 is now written full-5'):
        level_of('all/4')
