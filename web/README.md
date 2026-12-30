# RIFE in the browser

The network on WebGPU: a TypeScript library, a page that plays a local video with new frames, and an extension for videos on other pages. Nothing is published yet.

|                 |                                                                                                                                                                                                                                                                                                                                                                          |
| --------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `src/rife.ts`   | the network on a device, for one size of video: `Rife.open`, `prepare(level)`, `take(frame)`, `interpolate(a, b, t, level)`, `measure`, `find`, `pick`                                                                                                                                                                                                                   |
| `src/player.ts` | `play({ video, canvas, model, plan })`: a `<video>` with new frames on a canvas over it, the sound in time with the picture: what the page does of it; `src/drawing.ts` computes and draws, in the page or in a worker (`src/drawing_worker.ts`)                                                                                                                         |
| `src/device.ts` | `rates(adapter)`, and `src/facts.ts` `describe(adapter)`: for the page "This device" of RIFE Kit, with the names of `device.describe` and `device.rates`                                                                                                                                                                                                                 |
| `src/index.ts`  | what the package for npm offers to other programs (`npm/README.md`); `src/between.ts` is the network for two pictures of a page                                                                                                                                                                                                                                          |
| `src/cover.ts`  | `new Cover(files, told)`: new frames over the video of a page that knows nothing of them                                                                                                                                                                                                                                                                                 |
| `src/panel.ts`  | what the popup shows; `src/monitor.ts` is the performance monitor on the video, `src/words.ts` is what both say                                                                                                                                                                                                                                                          |
| `src/page.ts`   | which video of a page is meant, whether it can be read, where in the page something belongs that lies over it                                                                                                                                                                                                                                                            |
| `src/hdr.ts`    | films in HDR10 and HLG as they are: whether that can be, their frames with 10 bits, light on the canvas (see "HDR")                                                                                                                                                                                                                                                      |
| `src/sound.ts`  | the sound waits for the picture                                                                                                                                                                                                                                                                                                                                          |
| `src/timing.ts` | which frame is shown when; knows no browser                                                                                                                                                                                                                                                                                                                              |
| `src/kit.ts`    | what RIFE Kit calls (`app/lib/src/web`), with the timing of all levels; `src/store.ts` keeps the model files in the browser                                                                                                                                                                                                                                              |
| `src/choice.ts` | the level that was chosen in RIFE Kit, for the videos of other pages                                                                                                                                                                                                                                                                                                     |
| `src/tools.ts`  | new frames for a file, slow motion, what a file is, pictures for the comparison: each in a worker (`work.ts`, `convert.ts`, `film.ts`)                                                                                                                                                                                                                                   |
| `src/wait.ts`   | a pause that the page of others cannot end, which it can with every timer of its window: for all that new frames wait for in such a page                                                                                                                                                                                                                                 |
| `src/gpu.ts`    | opens a device that gives its memory back, and says whether it is lost or full                                                                                                                                                                                                                                                                                           |
| `src/record.ts` | what the extension writes down about the video of a page for a report: the name of the site, size and rate of the film, level, times, late pictures and why, errors; no address, no title. `extension/records.js` keeps the last five pages                                                                                                                              |
| `src/log.ts`    | the log of RIFE Kit in a browser, which goes along with a report: what the browser and its GPU are, what is allocated, what takes long, what fails, and what the app writes. `/kit/?log` shows it over the page, for phones without a debugger                                                                                                                           |
| `demo/`         | the page: choose a video and a model file                                                                                                                                                                                                                                                                                                                                |
| `extension/`    | Manifest V3. The popup of its button puts a canvas over the largest video of the page. Its home page is RIFE Kit                                                                                                                                                                                                                                                         |
| `webview/`      | the extension's code for the browser of RIFE Kit on Android (docs/android.md, "Browser"): `chrome.js` and `files.js` stand in for the browser and the package, `start.js` waits for a video in every frame, `wide.js` gives pages for computers their width, `native/` lets the app show the video through a hole in the page, `sites/` has the sites and what they wear |

**One plan, one set of kernels.** `src/engine/webgpu/plan.cpp` compiles `network.cpp`, `weights.cpp` and the model file reader of the Vulkan engine to WebAssembly (130 KB), with a class `Vulkan` that only writes down
which buffers, images and launches it is asked for; `src/plan.ts` reads that list and `src/rife.ts` makes WebGPU objects of it. The kernels are those of `src/engine/shaders`, translated to WGSL by Slang when this
folder is built. What a launch reads, its tiling and the choice of the level are therefore decided in one place for both APIs.

**Networks that see RGB** (`rife.input` in `docs/model_file.md`) run too. The kernels that read pictures into them are a file of their own, `rgb.js` (495 KB, 44 KB compressed; `kernels.js` has 3.4 MB, 315 KB compressed), which `Rife.open` loads for
such a model only. RIFE 4.25 lite with its original weights at 1080p, Chrome 159 on a Quadro RTX 6000, 2026-12-30: 4.38 ms of the GPU per new frame, folded to luma 4.05. RIFE Kit in a browser lists only the enhanced model.

New frames over a `<video>` whose metadata is loaded, on a `<canvas>` that lies over it:

```js
import { play } from './dist/player.js';

const model = await (await fetch('rife-4.25-lite-enhanced-20261223.gguf')).arrayBuffer();
const plan = await WebAssembly.compileStreaming(fetch('dist/plan.wasm'));
await play({ video, canvas, model, plan });
```

## Build

Node 22, Slang (version in `cmake/shaders.cmake`), the Vulkan headers and Emscripten 4 or later; their places come from the environment or `.env` (`.env.example`).

```
cd web && npm ci && npm run build && npm test
../app/tool/build_page.sh                      # the home page of the extension: Flutter, uv
node extension/build.mjs FOLDER MODEL.gguf     # then "Load unpacked" in chrome://extensions
node -e "import('./tools/serve.mjs').then((m) => m.serve(8000, '.'))"     # http://localhost:8000/demo/index.html
```

`uv run pytest -m engine tests/test_web.py` compares the frames of a browser with PyTorch, in the cases that all engines have (`tests/cases.py`). `RIFE_CHROME` names the browser; without `RIFE_CHROME_FLAGS` WebGPU runs on the processor.

`tests/extension.mjs MODEL` uses the extension's popup on pages like those of others and looks at pictures of them. It needs a GPU, ffmpeg (`RIFE_FFMPEG`) and a screen, for which Xvfb will do: `RIFE_CHROME_WINDOW=1`, and with
NVIDIA's driver the flags `--enable-features=Vulkan --use-angle=vulkan --disable-vulkan-surface`. With `RIFE_PLAYERS`, a folder with `npm install video.js@8 hls.js dplayer artplayer artplayer-plugin-danmuku plyr media-chrome`,
also pages with these players.
`node webview/build.mjs FOLDER` writes the scripts for Android's WebView, and `tests/webview.mjs FOLDER MODEL` tries them without a phone: in Chrome, in a world of their own, on pages with the strictest rules (CSP, trusted types), with video from
MediaSource and from another site. The tests `film*` are about `native/`: green lies below the page there, so a picture shows where the hole is. It needs `openssl` and `RIFE_FFMPEG`.
`tests/kit.mjs FOLDER VIDEO` uses RIFE Kit as a web page (the folder that `app/tool/build_web.sh` wrote), or as the home page of the extension (its folder), with mouse and files.
`tests/webkit.mjs FOLDER` tries the same page in Safari on a Mac, with what its compiler says to every kernel. The workflow `webkit`, started by hand, does so on GitHub's machines: run it after a change of the
kernels or of Slang, because Safari refuses WGSL that Chrome takes. What we know of that is in `tests/kernels.test.mjs`.
`tests/phone.mjs FOLDER` uses that page on what looks like a phone, with fingers, without full screen, and with a GPU that has little memory or goes away.

## The package for npm

`npm run package`, after `npm run build`, puts it together in `package/`: `tsc` compiles what `src/index.ts` and the worker lead to, with declarations; the kernels are the same ones as everywhere, in a file of their own (`npm/kernels.js` reads it) in
which every line is there once. Its version is that of `include/rife.h`. `npm pack ./package` packs it. Nobody has published it yet.

- Bundlers find the worker, `plan.wasm` and `kernels.json` by `new URL('./name', import.meta.url)`, written in just that way at the place where it is used, and the worker by `new Worker(new URL(...), { type: 'module' })`. So the kernels are in what they make once, for page and worker.
- `node tests/npm.mjs MODEL` installs it into an empty project (`tests/npm`), checks the types with TypeScript's strict rules, builds with Vite and webpack, and compares a picture with that of the engine, in Vite's server, in both builds and in a page without a
  bundler. It needs the registry of npm. With `RIFE_CHROME_WINDOW=1` it plays a video and converts a film (`frames`) too.

## Other methods beside the network

`compare` in `tools.ts` writes a video whose right half has what DIS or MEMC make of the same two frames. Both are `src/engine/vulkan/opponents.cpp` and `src/engine/shaders/opponents`,
as in the program: `plan.wasm` has the one, `opponents.js` the other in WGSL, loaded when a method is first chosen. WGSL has atomic access only to memory that is declared for it, hence `SHARED`, `ADD`, `MIN` and `READ` in `common.slang`.

## Files

`tools.ts` does what `rife video.interpolate`, `video.compare`, `video.slow_motion`, `video.probe` and `video.frames` do (docs/cli.md). [Mediabunny](https://github.com/Vanilagy/mediabunny) (MPL-2.0) reads and writes the containers; it is the only library here, stays
a file of its own as its makers publish it, and is loaded when the first file is opened.

- **Which frame is shown when** is one piece of code for both, `src/core/new_rate.h`, and so are cuts and repeated frames (`src/core/compare.h`) and which outputs share a run of the network (`src/core/intervals.h`): `plan.wasm` has them.
- **Exact codes.** The planes of a decoded frame go to the GPU as the decoder has them, and the planes of the network's output to the encoder; no canvas is in between, so there is no way through RGB. Samples of more than 8 bits are in
  images of `r16float`, which hold codes of up to 11 bits exactly: WebGPU does not filter `r16unorm`. 10 bits stay 10 bits if the browser has an encoder for them (Chrome: VP9 and AV1), and HDR keeps its marks.
- **Less exact than the program** where motion is fast: WGSL cannot ask for rounding to the nearest fp16, so NVIDIA's driver cuts off (docs/vulkan.md, "Right numbers"), and it has no matrix step.
- **Streams.** The input is read in pieces, a few frames are on their way at a time, and the output is written into the page's own files (OPFS) by a worker.
- **Kept:** sound (copied), rotation, the shape of the pixels, colour as the file names it, languages and tags. **Lost:** subtitles and chapters, which Mediabunny does not read, transparency, more
  than 10 bits, HDR metadata (mastering display, MaxCLL and MaxFALL), HDR10+ and the data of Dolby Vision, and colour of 4:2:2 and 4:4:4, which is reduced to 4:2:0. The page says so before it begins, with `not_kept` of docs/cli.md and `chapters`; `extras.ts` looks for subtitles, chapters, HDR metadata and Dolby Vision in mp4 and Matroska files, and for the last two and HDR10+ in the first picture. Dolby Vision without a compatible picture is refused (`dolby_vision_only`).
- **Colours.** RGB becomes BT.709 or BT.2020; Chrome hands out its planes G, B and R without saying so. Where a file does not say what its colours mean, Chrome takes BT.709, and the result says so. Browsers do not tell where the
  samples of colour lie: at the left is assumed, as H.264 and HEVC mean it if nothing is said.
- **Not possible:** codecs that the browser does not decode, among them HEVC without a decoder in hardware, and pictures of decoders in hardware that Chrome hands out in no known format.

`uv run pytest -m engine tests/test_web_tools.py` compares times, frames, sound and colours with `rife`. It needs a GPU: every file compiles its kernels anew.

## The extension

One way for all pages, nothing for single sites. The button opens a popup, and its switch chooses the largest video that can be seen, in all frames of the page; from then on the extension follows the page: to another video, source or size, to the next one of a
list that scrolls. If the page shows no video yet, it waits for one.

- **Place.** An element `rife-frames` lies on the video, with its position, size and styles. Behind a positioned `<video>` in the document it is the next thing to be drawn, so controls, subtitles and bullet comments of the page stay above. A
  `<video>` without a position is drawn before all that has one; then the element goes in front of the first positioned thing over the video (`place` in `src/page.ts`).
- **Full screen.** Most players put a container on full screen, and nothing changes. When the `<video>` itself is on full screen, only the browser's top layer is seen: the element becomes a popover and gets into it.
- **The browser's own controls and subtitles** are drawn inside of the video. While the mouse moves over a video with `controls` the lowest 96 pixels stay free; the text of a `<track>` is written again above our picture.
- **Frames of other sites.** `activeTab` opens the page and its frames of the same site. For a video in a frame of another site the popup names the site and asks for it alone (`optional_host_permissions`).
- **While the page is held up** by its own scripts, styles or many moving texts, the browser goes on with the `<video>`, but a canvas of the page would stand still. So the network runs in a worker and draws on the canvas from there (`OffscreenCanvas`). The page hands over every frame of the video, which costs 0.1 ms, and asks
  for no picture itself while a video plays: on a page with much on it every picture that somebody asks for is work. Frames of the time in which the page is held up are lost, because the browser tells of them in the page alone. So the picture runs further behind the film, by what the page has needed in the last 10 s and at most
  250 ms, slowly (1%) and with the sound, and comes back when the page is quiet (`Slack` in `src/timing.ts`). Where the sound cannot follow, it stays where it is. When frames run out all the same, the canvas becomes transparent after 64 ms and the original is seen.
- **Without a worker:** an extension may start none on a page whose rules for scripts forbid it, as YouTube, nor where a worker has no WebGPU or no pictures to draw. Then all of it runs in the page. An animation of the canvas's opacity, which does not need the page, takes it away after 64 ms, and every picture of the page begins it anew
  (`away` in `src/player.ts`). The monitor says which of the two it is.
- **When the original is shown:** until the first level is compiled, while the video pauses, seeks or waits for data, in picture in picture, below 10 frames per second, when it has as many as the screen, and whenever nothing new was
  drawn for a quarter of a second or four frames.
- **Left alone:** protected videos, videos from another site without CORS, pages without https (no WebGPU there).
- **A start knows the last one:** `play` keeps the times of all levels and the level that was used last (`known`; the extension has them in its storage, by GPU, browser, version and size of the video). Then only that level is compiled before the first new frame and nothing is measured;
  a day later the levels are timed again while the video plays. Chrome keeps the compiled kernels by the site of the page, so on another site they are compiled once more.

**The performance monitor** (`src/monitor.ts`), a switch of the popup, writes on a corner of the video what the player says of itself (`Status` in `src/drawing.ts`), also on full screen: the pictures that were drawn per second, the level, the time of the GPU per new frame, how many pictures were late per second
because the page had no turn or because the GPU was still at work, how far the picture is behind the film, and whether it is drawn in a worker. The text changes once a second in a box of a fixed size that is closed off (`contain: strict`), and the mouse goes through it.

**The panel** (`src/panel.ts`) is what the popup of the button shows: no engine, no Flutter, no model, and opening it starts nothing. Whether new frames are on, and how, is known in the page alone (`content.js`); the panel asks twice a second while it is open, and
all that it does goes to the service worker (`acts` in `background.js`), which also asks the browser for permissions. The preset is the one that RIFE Kit keeps. So popup and home page follow each other, and the last one that was used counts;
the browser closes the popup when somebody clicks in the page. The button of the toolbar has its colours while there are new frames on the page, and is grey otherwise. Texts that RIFE Kit has too, among them the names of presets and levels, are taken from `app/lib/l10n` by `build.mjs`; its own ones are in `src/words.ts`, in English and Chinese.

**Sites on which they start by themselves.** The last switch of the panel asks for the exact host of the page, and for that of a frame with the video if it is another one. `background.js` registers `sites.js` for these addresses, https only, and in such a page `content.js` waits for a video that plays.
Taking a site back, in the panel or in the settings of the home page, ends that and gives the permission back; the present page goes on. New frames that were turned off by hand stay off until the page is loaded again. Nothing starts before RIFE Kit has timed the device.
The exact host and not the whole site, because which part of a name that is needs a list (`github.io`, `co.uk`).

**The home page** is RIFE Kit (`app/lib/start_web.dart`) in the package of the extension; it opens with the page "This device", which has the choice of the preset. "Options" in the button's menu opens it, and the first installation does. It times this GPU at its first start and looks briefly at every later one, as the program does. Smooth, balanced, quality or a level by hand:
the choice and the times lie in `chrome.storage.local` under `rife-kit`, as the JSON that the page of the site keeps in `localStorage`, and `src/choice.ts` makes the level for a video of them. The panel writes the same choice. A video that plays and an open home page follow a change at once. A preset gets faster while
the GPU does not keep up; a level by hand stays. Engine and model are in the package once, for both. Of Flutter it has only what Chrome uses, `skwasm` and WebAssembly; of the letters for names of files those for Chinese, which cover 98% of the common Japanese ones and 94% of the traditional ones, and for Korean.
28 MB: model 11, Flutter 11.5 with 5.3 of letters, engine 3.8.

**Sound.** Sound and picture are as far apart as without the extension. The element lets its sound start early by what the sound device takes, and loses that when the sound goes through an `AudioContext`, the only way to delay it. So the sound
waits for the delay of our picture less what the device takes (`getOutputTimestamp`); if the device takes longer, as wireless headphones do, frames are kept and the picture waits. Changes are followed at 1% (sound) and 2% (picture). Chrome
does not give an element its own output back: after switching off, the sound stays late by what the device takes until the page is loaded again; the popup then says so. If the page uses the sound itself, or nobody has clicked in it yet, the sound is not touched.

## HDR

On a screen with HDR (`dynamic-range: high`) a film in HDR10 (PQ) or HLG with BT.2020 is shown as it is, its new frames too. Everywhere else, and for every film in SDR, nothing changes: those are read with `importExternalTexture`, which has
8 bits and maps HDR to SDR. The network sees Y, U and V of the film's own PQ or HLG with 10 bits, as in the program.

- **Which way a frame is read** follows from what it is. Decoders in software hand out planes with 10 bits (`copyTo`). Pictures of decoders in hardware have none for pages (Chrome names their format `RGBA` or none): WebGL 2 takes them as a texture of fp16 without a
  conversion of colours (`UNPACK_COLORSPACE_CONVERSION_WEBGL`), which has all 10 bits on Android. A canvas cannot pass them on in fp16 quickly, so Y, U and V are packed into the 8 bits of an ordinary one and unpacked in WebGPU.
- **What WebGL gives is looked at first**, with a `<video>` of one small picture in HEVC whose codes are known. Chrome on Android makes RGB of BT.2020 with the matrix of BT.601: that is undone. A browser that gives something else, or decodes no HEVC, shows the film as before (Chrome under Linux in a window: no HEVC).
  With the wrong matrix the purest colours are cut off: 0 to 0.8% of the pixels in ten films, Y there wrong by 1 to 2 codes of 1023 in the mean.
- **The canvas** has `rgba16float` in Display P3 with `toneMapping: { mode: 'extended' }`. 1 is 203 cd/m²; what is brighter than the screen can be is the browser's to decide, there is no curve of ours. HLG is taken for 1000 cd/m².
- **Not passed on:** HDR metadata, Dolby Vision and HDR10+. Turned films are shown as before.

ms per frame of the film until it is on the GPU in WebGPU, one after the other without pause, Chrome 159, OnePlus 15, HEVC, 2026-12-28; the last column is `importExternalTexture`, which SDR takes. A film with 24 frames per second leaves 41.7 ms for all:

| film                                   | HDR  | SDR |
| -------------------------------------- | ---- | --- |
| 1280x720                               | 3.8  | 0.8 |
| 1920x1080                              | 9.8  | 0.6 |
| 3840x2160, for a picture of 1080 lines | 15.5 | 0.3 |

The page itself needs 0.8 to 1.4 ms of that. The same as a canvas in fp16 (`copyExternalImageToTexture`) took 15.7 at 1080p. The way over the planes (VP9 in 10 bits, Quadro RTX 6000 under Linux, the same day) takes 4.8 ms at 1080p and 13.9 at 2160p.

On the OnePlus 15 Android lays the player's canvas on the screen as HDR (4.9 times the light of white in SDR), and greys of PQ and HLG are the same as in the `<video>` of the film, also those brighter than white. Saturated colours differ from it a
little when the player pauses and the `<video>` shows: Chrome shows that one with the matrix of BT.601, ours are those of the film. What decoders in hardware give on Windows and macOS is not known.

## What a browser needs

`texture-formats-tier1` or `float32-filterable`; `shader-f16` is used where it exists. Without it the kernels compute in fp32 and still store pairs of 16-bit values, so the traffic stays the same. Chrome gives it on
NVIDIA under Linux from driver 615.71 on (older ones: `--enable-dawn-features=vulkan_enable_f16_on_nvidia`), and has switched it off on AMD under Windows in its main branch until AMD's compiler is repaired (Dawn d13cac883).

A video can be read if the page may read it itself: not when it comes from another site without CORS, and not when it is protected (DRM). The extension says so and leaves it alone.

## On a phone

A browser there ends a page or its GPU long before the memory is full; WebKit names no limit. `small()` in `src/gpu.ts` is a device that is used with fingers. MB of buffers and images, without the canvas, counted with `?log` (Chrome, 2026-12-26):

|                                       | before | now |
| ------------------------------------- | ------ | --- |
| test of the speed, at most at once    | 280    | 125 |
| the same with what WebKit holds on to | 870    | 125 |
| demo, 1920x856, at most               | 273    | 145 |

- **WebKit keeps the memory of a device that was destroyed** until the garbage collector finds its buffers and images ([Device.mm](https://github.com/WebKit/WebKit/blob/main/Source/WebGPU/WebGPU/Device.mm)). `open` in `src/gpu.ts` destroys them with the device, on every computer.
- The speed is tested at 1080p only, the better levels are timed by the network that plays, for which the film is seen as it is for a moment, and pictures are no larger than the screen.
- When memory is short or the GPU is lost, `play` is called again with `less`: the first level alone, then 720 and 480 lines. A test of the speed takes such a level as too slow. A GPU that was lost while the page was not seen starts again as before.
- **WebKit sets the memory that a group shares to zero before every group**, one element after the other, also for groups that stop at once ([GlobalVariableRewriter.cpp](https://github.com/WebKit/WebKit/blob/main/Source/WebGPU/WGSL/GlobalVariableRewriter.cpp)). There the correction and the convolutions keep it in a buffer instead, with a place for every group. `src/sharing.ts` does the same work both ways and takes the faster one, which is kept with the times of the levels (`Known`) or by RIFE Kit, until the next whole test of the speed; `describe` says which (`shared_in`). ms per new frame, 1080p, grey frames, 360 lines, block 3:

  |                              | group memory | buffer |
  | ---------------------------- | ------------ | ------ |
  | Safari 27 on GitHub's Mac    | 8.0          | 5.4    |
  | the same, all groups correct | 8.4          | 6.0    |
  | Chrome on the same Mac       | 3.7          | 3.9    |
  | the same, all groups correct | 3.9          | 4.4    |

  The buffer takes 17 MB at 1080p.

- WebKit ends the GPU process when a submit takes 3 s ([Queue.mm](https://github.com/WebKit/WebKit/blob/main/Source/WebGPU/WebGPU/Queue.mm)). One new frame is one submit; `?log` names those above 100 ms.
- Safari 26 has `shader-f16` everywhere, `float32-filterable` where Metal filters such images, `texture-formats-tier1` since a later 26.x ([HardwareCapabilities.mm](https://github.com/WebKit/WebKit/blob/main/Source/WebGPU/WebGPU/HardwareCapabilities.mm)). With neither of the last two there are no new frames, and the page says so.
- On an iPhone only a `<video>` can be on full screen, without our canvas: there is no button for it, and the film has the whole page.
- WebKit has WebGPU on Apple's systems only, so no browser on Linux stands in for Safari.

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

### An Adreno 840 against the program

OnePlus 15, Android 16, Chrome 159 and the WebView 159, 1920x1080 with 8 bits, 720 lines and block 3, warmed up at 1200 MHz, 2026-12-28. GPU ms for one new frame and one output:

|                                             | ms   |
| ------------------------------------------- | ---- |
| Vulkan, matrix instructions                 | 4.20 |
| Vulkan, plain kernels                       | 5.46 |
| Chrome and WebView, all maps in buffers     | 7.77 |
| Chrome, large maps in images (`sharing.ts`) | 6.48 |

In the same two forms 360 lines, block 3 take 3.42 and 3.07 ms, 720 lines, block 4 13.0 and 9.2. The Quadro (1.25 and 1.70 ms) and a Radeon 780M (6.0 and 8.9) keep the buffers and their times.

- **The plain convolutions wait for the cache, not for arithmetic.** A lane loads 192 bytes for 256 multiply-adds. The 5.3 billion of a frame make 4.0 GB, which take 4.7 ms at the 838 GB/s that WebGPU reaches there; they take 5.2. The arithmetic alone would take 1.9 ms at 5.7 TFLOPS.
- So the encoder, a third of the frame, has the form that the program has on Adreno: maps in `rgba32uint` images and filters in uniform buffers, which the driver keeps in registers (`planes.slang`). 2.42 -> 1.13 ms, 0.87 in the program. Which form is faster is measured once per GPU, with one layer.
- Lanes with 8 rows of pixels instead of 4 load a third less for a multiply-add and are slower all the same: the ResConvs took 3.16 instead of 2.81 ms.
- What remains against the plain kernels of the program: the inputs of the blocks, the output and the correction. The program reads sparse samples from images in rows and has the cubic filter of the driver; WebGPU has neither.
- **The clock falls when a page draws.** Computing alone at the pace of a film keeps 1200 MHz. With a render pass or a canvas in the same page the GPU goes down to a fraction of it, and the same run takes 25 to 33 ms. The time of single frames at the start says nothing for that reason:
  before a video is refused the GPU is kept busy for two seconds (`Rife.timeBusy`).
- **A run of the network in front of an output held up the pictures behind it.** It begins when its later frame arrives now, in three parts with pictures between them (`Rife.ahead`, `Rife.goOn`). A copy of the mask lets the outputs of the interval before go on; the pictures are the same, bit for bit.
  A film of 24 frames per second, 90 pictures, in the WebView, before and after: P95 27.0 and 16.8 ms, P99 29.2 and 23.5, pictures left out because the GPU was behind 8.5 and 3.0%. The whole run in one part: P95 24.5 ms, 9.4%.

## Start and playback

Same card and browser, fp32, 1080p. Until the first new frame could be made: 10.8 s at the very first start, when all five levels were compiled and measured before, 4.5 s now; 5.9 and 2.4 s when Chrome or the driver knew the kernels. The better
levels follow while the video plays, one kernel after the other. Chrome keeps 3 MB of compiled kernels per site on the disk, but not with `--headless`. All kernels asked for at once take a third of the time that they take one after the other, not less.

On a screen with 60 pictures per second a video with 24 frames gets 48 new and 12 of its own, one with 30 gets 30 and 30: `Phase` in `src/timing.ts` moves the picture by up to half a step so that frames of the video fall on pictures of the
screen. Without it nearly every picture was a new one, at 30 frames twice the work. In 24 s without a window 1399 of 1430 pictures of the screen got a new one in time; after the levels were ready (8 s) all but two did.

fp32 against fp16 at 720 lines, block 4: +0.66 ms, of which +0.34 in the residual layers of block 4 and +0.11 in the encoder, twice the time of fp16. They are the kernels that load P + 2 rows for the three taps of a column (`ROWS`), with the most
values per lane. All other kernels take 1.0 to 1.3 times as long. It is not the memory, the checks of bounds, the conversion from fp16 (19 T/s against 6.5 T/s of multiply-adds) or the arithmetic (7.5 of 13 TFLOPS); without `ROWS` 2% faster.

## Traps

- Slang writes images of one and two 16-bit values as `rgba32float`. The sources call them `r32f` and `rg32f`, `texels()` in `rife.ts` puts the real format in.
- NVIDIA's compiler (550.120, 595.58) gets sums in arrays wrong in nested loops of WGSL: loops are unrolled by Slang.
- Times are only comparable with a busy GPU: with two frames on their way instead of six the Quadro lowered its clock, and the same work took 1.6 or 3.9 ms. Frames for measurements lie on the GPU, an upload takes longer than the network.
- Chrome draws a whole page 30 times a second while it shows a video with 30 frames per second. Under a canvas the video does not count.
- `requestVideoFrameCallback` hands a frame over about one picture of the screen before it is due.
- WebAssembly in a page of an extension needs `'wasm-unsafe-eval'` in the manifest, and the Cache API takes no `chrome-extension:` address: a model in the package is read from there each time (`src/store.ts`).
- An extension may ask for a site only at the very beginning of a click: after an `await` the click no longer counts.
- Chrome without a window shows no WebGPU canvas on Linux and reads none back. `tests/page.js` copies the texture on the GPU.
