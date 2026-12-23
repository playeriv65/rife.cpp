# RIFE in the browser

The network on WebGPU: a TypeScript library without dependencies, a page that plays a local video with new frames, and an extension for videos on other pages. Nothing is published yet.

|                 |                                                                                                                                                |
| --------------- | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| `src/rife.ts`   | the network on a device, for one size of video: `Rife.open`, `prepare(level)`, `take(frame)`, `interpolate(a, b, t, level)`, `measure`, `pick` |
| `src/player.ts` | `play({ video, canvas, model, plan })`: a `<video>` with new frames on a canvas over it, its sound held back by as much                        |
| `src/device.ts` | `describe(adapter)`, `rates(adapter)`: for the page "This device" of RIFE Kit, with the names of `device.describe` and `device.rates`          |
| `src/timing.ts` | which frame is shown when; knows no browser                                                                                                    |
| `demo/`         | the page: choose a video and a model file                                                                                                      |
| `extension/`    | Manifest V3. A click on its button puts a canvas over the largest video of the page                                                            |

**One plan, one set of kernels.** `src/engine/webgpu/plan.cpp` compiles `network.cpp`, `weights.cpp` and the model file reader of the Vulkan engine to WebAssembly (130 KB), with a class `Vulkan` that only writes down
which buffers, images and launches it is asked for; `src/plan.ts` reads that list and `src/rife.ts` makes WebGPU objects of it. The kernels are those of `src/engine/shaders`, translated to WGSL by Slang when this
folder is built. What a launch reads, its tiling and the choice of the level are therefore decided in one place for both APIs.

## Build

Node 22, Slang (version in `cmake/shaders.cmake`), the Vulkan headers and Emscripten 4 or later; their places come from the environment or `.env` (`.env.example`).

```
cd web && npm ci && npm run build && npm test
node extension/build.mjs FOLDER MODEL.gguf     # then "Load unpacked" in chrome://extensions
node -e "import('./tools/serve.mjs').then((m) => m.serve(8000, '.'))"     # http://localhost:8000/demo/index.html
```

`uv run pytest -m engine tests/test_web.py` compares the frames of a browser with PyTorch. `RIFE_CHROME` names the browser; without `RIFE_CHROME_FLAGS` WebGPU runs on the processor. `tests/extension.mjs MODEL VIDEO` clicks the
extension's button on five kinds of pages; it needs a GPU.

## What a browser needs

`texture-formats-tier1` or `float32-filterable`; `shader-f16` is used where it exists. Without it the kernels compute in fp32 and still store pairs of 16-bit values, so the traffic stays the same. Chrome gives it on
NVIDIA under Linux from driver 615.71 on (older ones: `--enable-dawn-features=vulkan_enable_f16_on_nvidia`), and has switched it off on AMD under Windows in its main branch until AMD's compiler is repaired (Dawn d13cac883).

A video can be read if the page may read it itself: not when it comes from another site without CORS, and not when it is protected (DRM). The extension says so on its button and leaves it alone.

## Speed

Quadro RTX 6000 (driver 550.120, Linux, Chrome 159), 1080p, model with half-size features, ms of the GPU for one new frame and one output, mean / P99, 300 frames, 2026-12-23. f16 was forced with the flag above. Vulkan: `bench` on the same card.

| level              | Chrome, f16 | Chrome, fp32 | Vulkan, plain kernels | Vulkan, matrix units |
| ------------------ | ----------- | ------------ | --------------------- | -------------------- |
| 480 lines, block 3 | 0.92 / 0.92 | 1.13 / 1.14  | 0.75 / 0.75           | 0.67 / 0.67          |
| 720 lines, block 3 | 1.24 / 1.25 | 1.53 / 1.54  | 1.05 / 1.07           | 0.87 / 0.88          |
| 720 lines, block 4 | 1.69 / 1.70 | 2.36 / 2.37  | 1.47 / 1.49           | 1.39 / 1.40          |

The memory reads 645 GB/s in Chrome and 639 in Vulkan, plain arithmetic does 15.3 and 15.6 TFLOPS in fp32: the browser takes nothing away there. What did cost time, and what did not:

- WebGPU lets no launches run side by side that write the same buffer. The output frame in 34 strips waited 34 times; whole planes took 480 lines from 1.03 to 0.92 ms (`Device::in_order`).
- Without the checks of bounds (`disable_robustness`): 1 to 4% less.
- Filters stored in fp32, to save their conversion: 5% slower.
- Asking a texture for its size at every sample: 2%; the sizes are constants of the pipelines now.

Shares of what this card reaches (`bench/budget.py`, 6 MB of cache; 75, 93 and 132 MB per new frame at the three levels): memory 12 to 13% with f16 and 9 to 10% with fp32, arithmetic 37, 59 and 87% with f16 and 29, 45 and
59% with fp32. Block 4 is held up by arithmetic, not by the memory.

## Traps

- Slang writes images of one and two 16-bit values as `rgba32float`. The sources call them `r32f` and `rg32f`, `texels()` in `rife.ts` puts the real format in.
- NVIDIA's compiler (550.120, 595.58) gets sums in arrays wrong in nested loops of WGSL: loops are unrolled by Slang.
- Times are only comparable with a busy GPU: with two frames on their way instead of six the Quadro lowered its clock, and the same work took 1.6 or 3.9 ms. Frames for measurements lie on the GPU, an upload takes longer than the network.
- Chrome draws a whole page 30 times a second while it shows a video with 30 frames per second. Under a canvas the video does not count.
- `requestVideoFrameCallback` hands a frame over about one picture of the screen before it is due.
- Chrome without a window shows no WebGPU canvas on Linux and reads none back. `tests/page.js` copies the texture on the GPU.
