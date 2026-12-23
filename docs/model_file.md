# Model file

`rife-<name>.gguf`: [GGUF](https://github.com/ggml-org/ggml/blob/master/docs/gguf.md) version 3, little endian. `tools/convert.py` writes it, `src/core/model.cpp` reads and checks it; `gguf-dump` shows it.

| key | type | |
|---|---|---|
| `general.architecture` | string | `rife` |
| `general.name`, `general.description`, `general.license` | string | for people |
| `rife.version` | uint32 | of this format: 1. A file with another number is refused |
| `rife.date` | string | of the weights, `2026-12-22` |
| `rife.unfinished` | uint32 | 1: weights that are still in training |
| `rife.output_filter` | string | how the output samples the two frames: `bspline9` (cubic B-spline through the pixels, their prefilter cut to 9 taps), `catmull_rom` or `bilinear` |
| `rife.block.scale` | [uint32] | per block: it works on a grid of 1 / scale |
| `rife.block.entry`, `rife.block.width` | [uint32] | per block: channels after its first convolution and from the second one on |
| `rife.block.resconvs` | [uint32] | per block: number of ResConvs |
| `rife.dilation` | [uint32] | of all ResConvs, block after block |
| `rife.level.frame` | [uint32] | the speeds of the model, one entry each. A speed belongs to frames with at most this many lines (on the shorter side; 0: any). A video uses the entries with the smallest number that it fits into, fastest first |
| `rife.level.lines`, `rife.level.block` | [uint32] | of a speed: most lines of the network's picture (on its shorter side; 0: all; width and height are rounded up to multiples of 4 times the largest scale) and the last block that runs |
| `rife.check` | [uint32] | may be missing: the picture at time 0.4 between two made-up frames of 640 x 360 pixels (`src/core/check.h`, `tools/check.py`) at the best level, computed with PyTorch: every 37th sample of its planes Y, U and V, four of 8 bits in a number. `device.benchmark` tells a GPU that computes wrongly by it |
| `rife.check_parts` | uint32 | sum of the parts of the engine (`rife_part` in `include/rife.h`) that this picture was computed with; a GPU is checked with the same ones |
| `rife.level.offline` | [uint32] | of a speed: 1 if it is only for files, because in playback the one before it looks the same for less work |

Tensors are fp16, `[outputs, inputs, height, width]`, transposed convolutions `[inputs, outputs, 4, 4]` as in PyTorch, each with `.weight` and `.bias`. The set must be complete, without further ones.

| name | |
|---|---|
| `encoder.0` to `encoder.3` | 3x3 with stride 2, 3x3, 3x3, transposed: 4 features per pixel |
| `block.K.entry.0`, `block.K.entry.1` | 3x3 with stride 2 each |
| `block.K.res.J` | 3x3; the training weight `beta` is multiplied into filter and bias: `leaky_relu(conv(x) + x)` |
| `block.K.last` | transposed, 4 x 13 channels: for 2 x 2 pixels the flow (4), mask (1) and channels for the next block (8) |

How these are put together is written down in `tests/reference.py`, 100 lines of PyTorch that read the same file.
