# Model file

`rife-<name>-<date>.gguf`; the date is that of the weights and no part of the model's name: [GGUF](https://github.com/ggml-org/ggml/blob/master/docs/gguf.md) version 3, little endian. `tools/convert.py` writes it, `src/core/model.cpp` reads and checks it; `gguf-dump` shows it.

| key | type | |
|---|---|---|
| `general.architecture` | string | `rife` |
| `general.name`, `general.description`, `general.license` | string | for people |
| `rife.version` | uint32 | of this format: 1, or 2 for a file with `rife.area_inputs` 1, which programs before 0.2 would compute wrongly. A file with another number is refused |
| `rife.date` | string | of the weights, `2026-12-22` |
| `rife.unfinished` | uint32 | 1: weights that are still in training |
| `rife.input` | string | what the network sees of a frame: `luma`, or `rgb` as the original RIFE. May be missing: `luma`. See "Colours" below |
| `rife.output_filter` | string | how the output samples the two frames: `bspline9` (cubic B-spline through the pixels, their prefilter cut to 9 taps), `catmull_rom` or `bilinear` |
| `rife.block.scale` | [uint32] | per block: it works on a grid of 1 / scale |
| `rife.block.entry`, `rife.block.width` | [uint32] | per block: channels after its first convolution and from the second one on |
| `rife.block.resconvs` | [uint32] | per block: number of ResConvs |
| `rife.dilation` | [uint32] | of all ResConvs, block after block |
| `rife.feature_stride` | uint32 | 2: the features of a picture have half its width and height. May be missing: 1 |
| `rife.area_inputs` | uint32 | 1: of pictures and features, a block above full resolution reads means over the pixels of its grid, made once per picture and warped on that grid, and the flow is enlarged from the grid of one block to that of the next. 0: both are warped at full resolution, and the block reads the middle 2 x 2 pixels of each of its own. The weights do not show which. May be missing: 0. The kernels want up to four such grids, each twice as fine as the one before |
| `rife.reduction_width` | float32 | 1 to 4: where the frame is larger than the network's picture, the triangle filter that makes one from the other is so many times as wide as two pixels of the picture. May be missing: 1. Programs that do not know it refuse the file |
| `rife.block.image_stem` | [uint32] | per block, 1: its first convolution reads only the two pictures on the whole grid, and everything else at every second place of both directions. May be missing: 0. The kernels want it for a block at full resolution only, like the next one |
| `rife.block.output_stride` | [uint32] | per block, 4: what it returns comes on the grid of its ResConvs and is enlarged from there. May be missing: 1 |
| `rife.level.frame` | [uint32] | the levels of the model ([levels.md](levels.md)), one entry each. A level belongs to frames with at most this many lines (on the shorter side; 0: any). A video uses the entries with the smallest number that it fits into, fastest first |
| `rife.level.lines`, `rife.level.block` | [uint32] | of a level: most lines of the network's picture (on its shorter side; 0: all; width and height are rounded up to multiples of 4 times the largest scale) and the last block that runs |
| `rife.check` | [uint32] | may be missing: the picture at time 0.4 between two made-up frames of 640 x 360 pixels (`src/core/check.h`, `tools/check.py`) at the best level, computed with PyTorch: every 37th sample of its planes Y, U and V, four of 8 bits in a number. The library tells a GPU that computes wrongly by it ([vulkan.md](vulkan.md)) |
| `rife.check_levels` | [uint32] | additional pictures packed as in `rife.check`, in file order across all frame groups. Keep the first occurrence of each pair (lines capped at 360, last block), treating full height as 360. Skip the pair already in `rife.check`. Absent in older files and when there is only one pair |
| `rife.check_parts` | uint32 | sum of the parts of the engine (`rife_part` in `include/rife.h`) that this picture was computed with; a GPU is checked with the same ones |
| `rife.check_stages` | [uint32] | the right values, fp32, of the maps on the way to the picture of `rife.check`: at 48 places each (`Check::place`) the network's picture, the features of the first frame, what every block adds to the flow (4) and its mask, and the correction. Only read when that picture is wrong, to say from which map on. May be missing |

Tensors are fp16, `[outputs, inputs, height, width]`, transposed convolutions `[inputs, outputs, 4, 4]` as in PyTorch, each with `.weight` and `.bias`. The set must be complete, without further ones but those of the next section.

| name | |
|---|---|
| `encoder.0` to `encoder.3` | 3x3 with stride 2, 3x3, 3x3, transposed: 4 features per pixel. With `rife.feature_stride` 2 the last one is 3x3 |
| `block.K.entry.0`, `block.K.entry.1` | 3x3 with stride 2 each. The first one reads luma or red, green and blue of the first picture, the same of the second, the features of both, the time, and from block 1 on the mask, 8 channels and the flow of the block before. With `rife.block.image_stem` the first one has 2 inputs |
| `block.K.maps.weight` | only with `rife.block.image_stem`: 1x1, without a bias, for the other 22 inputs; added before the leaky ReLU |
| `block.K.res.J` | 3x3; the training weight `beta` is multiplied into filter and bias: `leaky_relu(conv(x) + x)` |
| `block.K.last` | transposed, 4 x 13 channels: for 2 x 2 pixels the flow (4), mask (1) and channels for the next block (8). With `rife.block.output_stride` 4 it is 3x3 with 13 channels |

## Colours

With `rife.input` "rgb" the network computes what the PyTorch code of its author computes from the same weights, if all parts of the engine are off and the output filter is `bilinear`:

- `encoder.0` has 3 inputs, `block.K.entry.0` 15 in the first block and 28 in the others.
- Frames in Y, U and V become RGB by the matrix of BT.709, with the range and the place of the colours that the caller names (`rife_frame`), and are cut off at 0 and 1. The interface has no field for another matrix; who needs one gives RGB.
- A frame keeps its shape: it lies in the upper left of the network's picture, smaller if the level has fewer lines, and the rest is black, as the original fills it up to multiples of 128. For luma the frame is stretched to them.
- One difference is left on purpose: where the optical flow leaves the picture at the right or below, the output repeats the border pixel, and the original reads its black padding there. Frames that are padded by the caller give that too.
- Not together with `rife.feature_stride` 2, `rife.area_inputs`, `rife.block.image_stem` or 8 bits. Every engine has the kernels.

RIFE 4.25 lite against the PyTorch code of its author with fp32, 10 pairs of animation (960x540) and 10 of camera films, 2026-12-29, difference in steps of 255:

| | animation, mean | camera, mean | largest |
|---|---:|---:|---:|
| Vulkan, fp16, Quadro RTX 6000 | 0.010 | 0.031 | 140, at the right and lower edge; 13 elsewhere |
| CUDA, the same card | 0.010 | 0.031 | 140; 12 |
| processor | 0.010 | 0.019 | 140; 16 |
| WebGPU, Chrome on the same card, against Vulkan: 4 pairs of films, 1080p | | 0.034 | |
| the author's code with fp16 | 0.174 | 0.909 | 98 |
| the same weights folded to luma, Vulkan | 0.771 | 1.404 | 236 |

At 1080p a new frame and its output take 2.65 ms of the GPU on that card with Vulkan, folded to luma 2.33; on an Adreno 840 18.4 and 16.4 ms.

`tools/convert.py` writes it for weights that see RGB, and with `--luma` a file for luma: the filters of the three colours added up. That network is faster and gives the same picture for grey frames, another one for colours.

## In 8 bit

A file may hold the same network in 8 bit too (`rife.int8` 1), for the option `arithmetic` "int8"; not one with other values than 1, 0, 0 and 1 in `rife.feature_stride`, `rife.area_inputs`, `rife.block.image_stem` and `rife.block.output_stride`. Maps between the layers then hold codes. The tensors, all with `int8.` in front:

| name | type | |
|---|---|---|
| `NAME.weight` | int8; int16 for `block.K.entry.0` and `block.K.last` | |
| `NAME.bias` | int32 | |
| `NAME.factor`, `NAME.shift` | int16, int8 | per output channel: code = (sum * factor + (1 << shift - 1)) >> shift; a negative sum in front of a leaky ReLU takes a fifth of the factor. Where the filter or the map that it reads has 16 bits, the sum is first shifted right by 8 bits, rounded |
| `NAME.residual` | int16 | of ResConvs: the sum also gets residual * code of the same channel in the input |
| `MAP.step` | fp32 | per channel: value of code 1. Maps: `picture`, `encoder.0` to `encoder.2`, `features`, `block.K.input`, `block.K.entry.0`, `block.K.entry.1`, `block.K.res.J`, `block.K.level` |

Codes go to +-127, those of luma from 0 to 255. Up to +-32767: all maps of blocks 0 and 1, `block.2.entry.0`, `block.3.entry.0`, of every block the last `res` and flow and mask of its level, and the flow that it reads.
`Integers` in `tests/reference.py` computes this exactly. The kernels are those of `conv8.slang`, for the matrix step 16 x 16 x 16 on fp16 and on 8-bit integers.

How these are put together is written down in `tests/reference.py`, 100 lines of PyTorch that read the same file.
