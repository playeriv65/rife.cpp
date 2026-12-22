# GPU and Hexagon DSP together (Snapdragon)

An Android build with `-DRIFE_HEXAGON_SDK=<Hexagon SDK 6.6 with its tools>` computes the network's convolutions on the compute DSP and samples on the GPU: luma picture, inputs of the blocks, output
frame. The library then uses it on every device that has this DSP and the GPU engine alone on all others (`Hexagon::present`); without the option nothing of this is compiled. `librife_dsp_skel.so` from
the build directory goes into the folder of the library, an app also needs `<uses-native-library android:name="libcdsprpc.so" android:required="false"/>`. Code: `src/engine/vulkan/hexagon`, the program for the DSP in `dsp/`. Written for and measured on the OnePlus 15 (SM8850, Hexagon v81, Adreno 840);
the DSP library runs in an unsigned process, no root. First version, probes and the attempt to do everything on the DSP: repository RIFE, branch `task/hexagon`, docs/hexagon.md.

## Which devices

The DSP program is built for Hexagon v81 and needs 8 MB of on-chip memory. It compiles for v73, v75 and v79 as well, which has not been run on such a device; a build for them would need one program per
generation, as llama.cpp has.

| Hexagon | chips, on-chip memory [1] | fp16 matrix unit for a process without root | here |
|---|---|---|---|
| v81 | Snapdragon 8 Elite Gen 5 (SM8850) and 8 Gen 5 (SM8845), 8 MB; X2 Elite (SC8480XP), 8 MB | llama.cpp [2]; measured here on SM8850 | used |
| v79 | 8 Elite (SM8750), 8 MB | llama.cpp [2], with a log of a phone [3]; MNN [4] | compiles, not run |
| v75 | 8 Gen 3 (SM8650), 8 MB | llama.cpp [2], MNN [4] | compiles, not run |
| v73 | 8 Gen 2 (SM8550), 8 MB; X Elite (SC8380XP), 8 MB | llama.cpp [2], MNN [4]: "8 Gen 2 or higher" | compiles, not run |
| v73 | 8s Gen 3 (SM8635), 7+ Gen 3 (SM7675), 4 MB | the same; MNN warns that some mid-range chips lack it [4] | memory too small |
| v69, v68 | 8 Gen 1 and 8+ Gen 1 (SM8450, SM8475), 888 (SM8350) | neither supports them | no |

Phones with a chip of another maker have no such DSP. The GPU of the older chips has not been tried with the kernels that are left for it either.

[1] ExecuTorch, backends/qualcomm/serialization/qc_schema.py (generation and memory per chip); names of the chips: Wikipedia, List of Qualcomm Snapdragon systems on chips.
[2] llama.cpp a811ccc, ggml/src/ggml-hexagon: `CMakeLists.txt` builds v73, v75, v79, v81; `ggml-hexagon.cpp` turns on unsigned processes (`DSPRPC_CONTROL_UNSIGNED_MODULE`); `htp/hmx-utils.h` multiplies fp16 tiles.
[3] llama.cpp a811ccc, docs/backend/snapdragon/README.md.
[4] MNN b94c7d2, source/backend/hexagon: `README.md` builds v73, v75, v79; `htp-ops-lib/README.md` on fp16; `htp-ops-lib/src/host/session.c` has the unsigned process as an option.

## Playback

`bench --play 30` or `24`: a video with that many frames per second at 60, `rife-4.25.lite-exits`, everything between two frames computed when the later one is there. Milliseconds per source frame
(one new frame with one output frame, or 1.5 and 2 at 24), of which there are 33.3 or 41.7:

| 4K, network 1080 lines | 30 to 60: GPU and DSP | GPU alone | 24 to 60: GPU and DSP | GPU alone |
|---|---:|---:|---:|---:|
| block 4 | 10.9 | 18.6 | 19.4 | 34.6 |
| block 3 | 6.9 | 9.5 | 11.6 | 16.6 |

4K, 24 to 60, block 4, for 300 s: 19.4 ms to the end, no late frame, GPU 60 C, DSP 58 C, shell 38 C. The GPU alone took 32 ms for 100 s, then its clock fell (104 C); from 150 s on frames came late, at 180 s
one took 176 ms.

- The output frame has the same distance to PyTorch as that of the GPU alone (luma 61-67 dB).

### Power

`bench/energy.sh` on the battery, black screen, above the 0.5 W that the phone takes with the black screen alone; two passes in opposite order, which differ by 3%. 1080p, 30 to 60, block 4, voltage level of
the DSP:

| | 0 (highest) | 4 (nominal) | 2 (SVS) | 1 | GPU alone (3778e8c) |
|---|---:|---:|---:|---:|---:|
| W | 4.45 | 3.42 | **2.96** | 3.18 | 6.21 |
| ms per source frame | 9.8 | 10.5 | 11.7 | 14.8 | 20.3 |

At level 2: block 4 at 24 to 60 4.33 W, block 3 1.55 W at 30 and 1.92 W at 24.

- So level 2 is the default. Switching off the units between two frames costs 0.7 ms (clock votes) or 2.1 ms (matrix
  unit, whose memory is then empty) per frame and made the chip no cooler.

## How it works

- One submission per output frame. The GPU writes a word with `vkCmdFillBuffer` when an input is there, the DSP polls it; the DSP writes a word when its output is there, a thread of the host sleeps
  on it (WFE) and sets the `VkEvent` that the submission waits for. 3.5 us for the way there and back. A second submission would cost 0.3 ms.
- The seam in the engine: `HexagonNetwork` overrides `features`, `coarse_block` and `full_resolution_block` of `Network`; what follows the blocks (correction of the flow, output) is the
  engine's; `Vulkan::share` puts everything that `Vulkan::images` makes into memory
  that the DSP sees; a `Launch` may wait for events and write a word; `Network::meanwhile` runs the DSP after the submission. All maps between blocks are the engine's own images.
- The full-resolution block works in strips: the GPU writes its input 45 rows at a time while the DSP computes behind it. The other maps are handed over whole.

## Convolutions on the matrix unit (HMX)

12.5 T fp16 multiply-adds per second at 1786 MHz (the GPU has 3.6); 2.5 ns per product of 32 pixels x 32 x 32 channels, 7 ns more per output tile; 8 MB of on-chip memory; DMA 80 GB/s.

- **Layout.** A row of a feature map is cut into 32 segments; a tile holds the same pixel of every segment, 32 channels each. So the neighbours of a tile's pixels are the tiles next to it: all taps of a
  3x3 filter are aligned tiles, the three of a row lie behind each other and are one product. Only at the segments' ends a lane has to move by one; HVX writes these columns next to the row.
- Layers with 16 channels fill half a tile: two neighbouring pixels are one of 32 channels. Stored shifted by a pixel, a 3x3 filter needs 6 products instead of 9. The first layer has 7 filters for the 7
  positions of its window in a tile of 32 columns. The residual of a ResConv is a 1 on the filter's diagonal. `filters.h`; `tests/test_hexagon_filters.py` checks them without a phone.
- Encoder, full-resolution block and coarse blocks with 48 rows or more advance all layers together, a few rows apart, so a map needs the memory of 9 to 16 rows. The filters stream through 2.5 MB in the
  order of the layers.
- One thread drives HMX, eight run HVX (bias, leaky ReLU, layout), three DMA. Each has its own list, made once at load; a row has flags that say what is done, there are no barriers.
- What cost the most time until it was found: scalar code between two products counts in full; the load that confirms a finished row stops the thread for 0.2 us, so it is done every 8 rows; HVX
  work listed too early makes all threads sit in front of a row that is not there yet; HVX loops over two maps need four vectors from load to store by hand, else the compiler fills no latency.

Limits: the picture must be 512 to 2048 columns wide with its padding for a full-resolution block, and everything must fit the on-chip memory; else the network is refused at load.

## Where the instructions are documented

Qualcomm's HMX manual is not used: its terms exclude this use. Everything comes from code with an open license or from measurements.

| use | source |
|---|---|
| all HMX instructions and their syntax | LLVM, clang/lib/Headers/hmx_hexagon_protos.h (Apache-2.0) |
| tile layout of maps and filters, `:deep` products over several tiles, scale table with `mxmem2`, `mxmem(...):after.hf = acc` | ggml, src/ggml-hexagon/htp/hmx-utils.h (MIT) |
| the store without `:retain` clears the sums | the two forms in LLVM's header; the results stay right |
| after a pause clear twice and load the scales twice | MNN, im2col_convolution_fp16.cc (Apache-2.0) |
| `syncht` between HVX stores and an HMX read or a DMA transfer | MNN, `hmx_store_fence`; without it before DMA rows went wrong |
| descriptor of a 2D DMA transfer, `dmstart`, `dmlink`, `dmpoll` | ggml, dma-queue.h |
| a load of the last tile returns when HMX has written all rows before it; HMX without power loses the on-chip memory; rates | own probes |

HVX traps: a difference near zero that stays in the qf16 format becomes garbage two operations later, so every result goes back to fp16; `-fno-strict-aliasing`, because vectors and scalars share memory;
a dma-buf is imported without a dedicated allocation (with one the driver refuses it).
