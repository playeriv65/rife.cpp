# rife.cpp

RIFE frame interpolation on Vulkan: a C library (`include/rife.h`), a VapourSynth plugin for players (first use: mpv and mpv-lazy), the program `rife`, packages for other languages. The application is a repository of its own, [RIFE Kit](https://github.com/playeriv65/rife-kit). Contract of the program: `docs/cli.md`. Model file: `docs/model_file.md`.

## Structure

The core is in the middle and knows nothing of the outside; everything else is an adapter around it. `tests/test_architecture.py` fails when an include points the wrong way.

| folder | role | may include |
|---|---|---|
| `src/core` | model file, cuts and repeated frames, time stamps, planning | standard library |
| `src/engine` | port `engine.h`: the network on a GPU; `vulkan/` implements it | core |
| `src/engine/cuda`, `loaded.cpp` | the C++ of the Vulkan engine once more, on CUDA, as a library of its own; `loaded.cpp` opens it on request (docs/cuda.md) | engine, core, `vulkan/` |
| `src/engine/metal` | the C++ of the Vulkan engine once more, on Metal; on a Mac it is what the library is built with, and the one for Vulkan is the library beside it that `loaded.cpp` opens (docs/metal.md) | engine, core, `vulkan/` |
| `src/engine/cpu` | the network on the processor, for computers without a usable GPU, a part of the library; its loops are written once in `loops.h`; `avx2.cpp` and `neon.cpp` (with 32 bits also `neon32.h`) compile them for x86 and ARM, the first alone for newer processors, and include nothing of the C++ library (docs/cpu.md) | engine, core, `vulkan/weights.h` |
| `src/engine/webgpu` | the plan of the Vulkan engine as WebAssembly for `web/`: it writes down buffers and launches instead of making them | engine, core |
| `src/engine/vulkan/hexagon` | convolutions on a Snapdragon's DSP, for Android builds with `RIFE_HEXAGON` (docs/hexagon.md); `dsp/` is a program of its own for that processor | engine, FastRPC |
| `src/rife.cpp` | the C interface: checks, exceptions to return values | core, `engine.h`, `checked.h`, `tuned.h` |
| `src/checked.cpp` | whether a GPU computes the test picture of a model right, and with which kernels; remembers it (docs/vulkan.md) | core, `engine.h`, files of the system |
| `src/tuned.cpp` | what `rife_tune` has found on a GPU, a file beside the checks (docs/vulkan.md, "Tuning") | core, `engine.h` |
| `vapoursynth` | plugin | C interface, core |
| `cli` | the program: one table of actions, one dispatcher; ffmpeg as source and sink of frames; `letters.cpp` is the short form in the letters of rife-ncnn-vulkan | C interface, core |
| `cli/player_setup.cpp` | sets a player of the user up and takes it back: files in one folder, nothing of the system, which is in `players.cpp` | standard library, core |
| `android` | the library for apps, Kotlin and Java: one small file with the engines for Vulkan and the processor and their functions for both (`cmake/android.cmake`) | C interface |
| `python` | Python package: `rife/library.py` is the C interface through ctypes, also for the tests; `rife/__init__.py` takes pictures | the shared library |
| `dart` | Dart package: `lib/src/rife.g.dart` is made from the C interface, `interpolator.dart` takes pictures, `hook/build.dart` fetches the library of the release | the shared library |
| `comfyui` | node for ComfyUI | the Python package |
| `swift`, `Package.swift` | Swift package for apps on macOS and iOS; `swift/build.sh` makes its engine, an XCFramework, and `.github/workflows/swift.yml` tests it on a Mac of GitHub | C interface |
| `example` | a program of somebody else, built outside of this repository | installed library |
| `web` | WebGPU: TypeScript library and the package for npm, a page to try it (`web/README.md`) | `src/engine/webgpu` and the kernels, at build time |
| `site` | the page of rife.cpp, with one section about RIFE Kit (Astro, static, zh and en; motion follows the scrolling and is left out where less is wished for), the page `mpv-lazy`, a sitemap and the scripts that put it, RIFE Kit in the browser, the packages and the models together (`build.mjs`) and copy them to a server (`publish.sh`): docs/release.md | what it announces, read from `docs/numbers.md`, `models/models.json`, the release of RIFE Kit: its page, notes and packages |

- What the engine needs or uses of a GPU is decided and named in one place, `vulkan.cpp` (`describe`, `missing`, `features_of`); `rife_describe_gpu`, `device.describe` and the page "This device" only pass it on.
  With `RIFE_OPPONENTS` (CMake) `opponents.cpp` makes the two methods that RIFE Kit shows beside the network, DIS and MEMC (shaders/opponents, docs/vulkan.md). The library `rife` never has them.
  `rates.cpp` measures for `rife_measure_gpu` and for `bench/probe`.
- Whatever needs a kernel for the first time waits for the driver, up to some seconds: a program that plays asks `rife_level_ready` or `rife_pick_level` and shows the video as it is until then.
- A change of `network.cpp` or of a kernel without matrix steps also changes the browser: build `web/` and run `tests/test_web.py`.
- A change of `engine.cpp`, `network.cpp`, `weights.cpp`, `vulkan.h` or of a kernel without matrix steps also changes the engine for CUDA: build with `-DRIFE_CUDA=ON`, run `tests/test_cuda.py` and, with `RIFE_BACKEND=cuda`, `tests/test_engine.py` on an NVIDIA GPU.
  A new kernel gets its line in `src/engine/cuda/kernels.txt`.
- What programs of others may use of `web/` is exported by `web/src/index.ts`, the package for npm, and by nothing else: after a change there or of how the worker, `plan.wasm` or the kernels are found, run `web/tests/npm.mjs`.
- The same holds for the engine for Metal, with `src/engine/metal/kernels.txt`; `.github/workflows/metal.yml` builds and tests it on a Mac of GitHub. A constant there is one of the pipeline, but the size of a group is fixed.
- The build links one engine; the one for CUDA is a second library that is opened when it is asked for by name. There is no registry of engines and no fallback: a device without a needed feature is refused with a message. The convolution kernels, with matrix steps, plain in fp16 and plain in fp32, are
  tried in this order on every GPU, whoever made it, and the first with a right test picture are used (`src/checked.cpp`, docs/vulkan.md). That is the one case in which others take over.
- An operation is defined once, in the table of actions of the program (id, sentence, typed parameters, risk, function). Command line, panel and agents use that table.
- `tests/stub_engine.cpp` replaces the network in tests about everything around it. It is never shipped.
- `include/rife.h` is a promise to other programs. Its version is the only one of the project; a change of a function or structure raises the second number (from 1.0 on the first).
- No option that nobody asked for, no code from GPL or AGPL projects (TheAnimeScripter, vs-mlrt, SVP, k7sfunc); MIT, BSD and Apache with their notice in `NOTICE`.

## Build and test

```
uv sync                                   # Python 3.12, for converter and tests
cmake -S . -B build -G Ninja -DRIFE_TESTS=ON -DRIFE_OPPONENTS=ON -DRIFE_VAPOURSYNTH=ON -DRIFE_VAPOURSYNTH_INCLUDE=$(uv run vapoursynth get-include)
cmake --build build && uv run pytest -q   # the kernels run on Mesa's Vulkan for the CPU; no test opens a graphics card unless RIFE_GPU=<UUID> names one
uv run ruff format . && uv run ruff check . && clang-format -i <files>   # clang-format 20
uv build --wheel python                   # the Python package; takes the default model from models/
```

- `tools/ci.sh` holds the checks of the workflows; run them on a computer of your own while working. GitHub runs on main, pull requests and by hand, and computes no network: the tests marked `engine` run only with
  `tools/ci.sh engine`, on a computer with many processors or a GPU (`docs/release.md`). Exceptions: `arm` (Linux on ARM) runs the cases on the processor and on Mesa's Vulkan, `web` in Chrome, `metal` on a Mac.

- `tools/ci.sh sanitize` runs the tests without a GPU and the engine on the processor with ASan and UBSan; run it after a change of the C++ (GitHub does too).
- What is linked into a released file has its line in `NOTICE` and in `tools/sbom.py`, which finds it in the file.
- What deserves a test: right pictures against the reference; what a user of C, Python, the command line or a player relies on; what lost data, crashed or stopped playback;
  downloads and signatures. Before writing one, name the fault that no other test finds. Not: texts, colours, sizes, positions, the order of calls, the stand-ins themselves.
- What the network computes is tested by one list for all engines, `CASES` in `tests/cases.py`, against `tests/reference.py`: a new kind of network, size or part of the engine becomes a case there and never a test of one engine.
  An engine that cannot do a case yet gets a line in `EXCEPTIONS`; it fails once the case works. CUDA is only run on a computer with an NVIDIA card (`docs/release.md`).
- Which frame is shown at which time, and whether it is a new one, is held by one list for the program and all packages, `tests/times.tsv`. They call `rife_shown_at` and `rife_motion_of` and have no limits of their own.
- Where: one test per behaviour, on the lowest level that shows it (`tests/core.cpp` before the program, the program before the app), and not again above it. A new case is a line
  in a table that exists, and only for a new path in the code; a bug gets a test if no general one can hold it. No test waits: the clock is passed in. Logic begins with the
  test that fails; shaders, looks and speed are tried first. What takes over 5 s or compiles something says why.
- Paths of this machine (released weights, mpv, ffmpeg) come from `.env`, see `.env.example`; tests without them are skipped.
- `tools/ci.sh lint` runs clang-tidy 23 once per file. By hand it may need `--extra-arg=-resource-dir=$(clang++ -print-resource-dir)`. With a CUDA build of torch: `uv sync --no-group cpu --group cu130`.
- Tests that play in real time are skipped when other programs kept the processors busy meanwhile; `pytest -rs` says so. Run them on a quiet machine after changes of the plugin.
- The picture of the network is checked against `tests/reference.py`, which is checked against the released PyTorch code.

## Numbers

- A new measurement of size, speed or power replaces its row in `docs/numbers.md`, and in the same commit everything that quotes it (`tests/test_numbers.py`; `python tools/speed_pictures.py` draws the pictures). No history, no two values for one thing.
- Numbers in texts for other projects are copied from there, never from memory or an older text.

## Traps

- mpv destroys the script, the VapourSynth core and the plugin library at every seek. The plugin stays in memory (`nodelete`, `GET_MODULE_HANDLE_EX_FLAG_PIN`) and keeps the network for 10 s.
- mpv's clip has a length of INT_MAX / 16, no frame rate, and a duration per frame. At the end of a file, asking for a frame that does not exist also loses the frame that asked: request the next frame
  only when it is used.
- mpv asks a VapourSynth filter for as many frames ahead as the processor has threads. When the filter changes they are lost, and on a computer with 128 threads the rest of a short clip with them: set
  `concurrent-frames`.
- `rifecpp` is the plugin's namespace; `rife` belongs to the ncnn plugin.
- A GPU with little to do lowers its clock until every frame seems slow (Radeon 780M). Times from playback do not say how much more it could do: `src/core/choice.h`, `gpu_p95_ms` of `device.benchmark`.
- mpv over ssh on Windows has no visible desktop: with real drawing it stops at the first frame and still reports no dropped frames. Look at `time-pos`.
- Our networks see luma, and nothing may make them slower. A model file with `rife.input` "rgb" keeps the weights of an original network and gives its pictures (2026-12-29): only the kernels that read the pictures into
  the network have a second form (`INPUT_RGB`, names with `rgb_`), on every engine; browsers load them as a file of their own. A new way to read them needs both forms; the convolutions behind know nothing of it.
- Samples of the output filter are clipped to 0 to 1 before the blend, as in training.

- NVIDIA's Vulkan driver opens every card of the computer and leaves a context on the first one, whatever `CUDA_VISIBLE_DEVICES` says. On a shared server run everything that touches Vulkan, NVENC or
  OpenGL (tests, mpv, ffmpeg, `rife`) on lavapipe (`VK_ICD_FILENAMES`), or in a sandbox that shows only the device file of the card in use.
- A Vulkan device that is still open when a process ends crashes it on NVIDIA under Linux: the driver unloads its libraries while its threads work. Who keeps a network closes it in an exit handler.
- Limits and faults of drivers go into `docs/drivers.md`, in two lists that are never mixed: what a specification or the maker documents, and what nobody announced, with device, driver version and our way around it. Look the documentation up before
  choosing the list.
- Matrices in a kernel may only have shapes that the driver lists; one compiler takes others, the next one fails without a reason.
- Mesa 25.2 (Ubuntu 24.04) crashes in kernels whose first lane is idle; 23.2 and 26.2 run them.
- A shared library shows only the names in `cmake/names.map`: pieces of its own C++ runtime would mix with those of the program that loads it (numbers vanished from streams beside PyTorch).
- Slang declares UniformAndStorageBuffer16BitAccess for every storage buffer of fp16; `adapted` in `vulkan.cpp` corrects it, because Adreno lacks the feature. It also takes the capability Float16 out of the kernels for GPUs without it.
- New code asks the driver for a feature (`Features` in `vulkan.cpp`), never for a version of Vulkan, and structures or functions of 1.2 and later only go to drivers that have them.
- A new field in a structure of `include/rife.h` must also go into `python/rife/library.py`: else the library writes behind the object of Python. For Dart run `dart run tool/ffigen.dart` in `dart/` after every change of a declaration.

- A download of the build has a variable that names the tool of the computer instead (`docs/building.md`, `tests/test_library.py`): F-Droid and distributions build without network.

## Release

`release.yml` makes tag `v<version>` (`include/rife.h`), by hand and with `draft` also a draft; what it packs: `tools/package.py`, `tests/test_package.py`. Linux files are built with zig against glibc 2.28,
Windows files with MSVC and its runtime linked in; `tests/test_release.py` checks both. Those for macOS and iOS are made by `tools/apple.sh` on a Mac of GitHub, and the clean test for macOS is `tools/try_mac.sh`; `.github/workflows/dart.yml` builds the Flutter apps. Our mpv: `players/mpv`, under the LGPL and not the license of the rest; nothing else may include its code.

RIFE Kit is built from the released packages, the source of the release (`players/`, `models/`, `docs/cli.md`) and the package for npm, and from nothing else. So a change of the actions of `rife`, of the entries of `web/npm` or of the folders in an archive is one of an interface: say it in the notes. To try
one before a release, in RIFE Kit: `python tools/engine.py use <this checkout>`. A filter or encoder of ffmpeg that the program starts to use also has to go into `app/tool/build_ffmpeg.sh` there.

## Models

`tools/trained.py` for weights of the research repository (an unfinished model from a run folder, the default model from a weights file); it compares with the training network and writes nothing if they
differ. `tools/convert.py` for released weights, which stay as they are or, with `--luma`, are folded from RGB to luma. Files go to `models/` (not in
git) and to a release of the repository, and their entries into `models/models.json`, which installed programs read (`docs/release.md`). A file holds a picture that every GPU is checked with before its first film, and values of the maps on the way to it; when the engine is meant to compute something else than before, `python tools/check.py
models/rife-*.gguf` renews it.
