# rife.cpp

RIFE frame interpolation on Vulkan: a C library (`include/rife.h`), a VapourSynth plugin for players (first use: mpv and mpv-lazy), the program `rife`, a Flutter panel (`app/`). Scope and
order of work: `docs/plan.md`. Contract of the program: `docs/cli.md`. Model file: `docs/model_file.md`.

## Structure

The core is in the middle and knows nothing of the outside; everything else is an adapter around it. `tests/test_architecture.py` fails when an include points the wrong way.

| folder | role | may include |
|---|---|---|
| `src/core` | model file, cuts and repeated frames, time stamps, planning | standard library |
| `src/engine` | port `engine.h`: the network on a GPU; `vulkan/` implements it, WebGPU will | core |
| `src/engine/vulkan/hexagon` | convolutions on a Snapdragon's DSP, for Android builds with its SDK (docs/hexagon.md); `dsp/` is a program of its own for that processor | engine, FastRPC |
| `src/rife.cpp` | the C interface: checks, exceptions to return values | core, `engine.h` |
| `vapoursynth` | plugin | C interface, core |
| `cli` | the program: one table of actions, one dispatcher; ffmpeg as source and sink of frames | C interface, core |
| `app` | panel; runs the program, has no logic of its own | - |

- The build links one engine. There is no registry of engines and no fallback: a device without a needed feature is refused with a message.
- An operation is defined once, in the table of actions of the program (id, sentence, typed parameters, risk, function). Command line, panel and agents use that table.
- `tests/stub_engine.cpp` replaces the network in tests about everything around it. It is never shipped.
- No option that nobody asked for, no code from GPL or AGPL projects (TheAnimeScripter, vs-mlrt, SVP, k7sfunc); MIT, BSD and Apache with their notice in `NOTICE`.

## Build and test

```
uv sync                                   # Python 3.12, for converter and tests
cmake -S . -B build -G Ninja -DRIFE_TESTS=ON -DRIFE_VAPOURSYNTH=ON -DRIFE_VAPOURSYNTH_INCLUDE=$(uv run vapoursynth get-include)
cmake --build build && uv run pytest -q
uv run ruff format . && uv run ruff check . && clang-format -i <files>   # clang-format 20
```

- Paths of this machine (released weights, mpv, ffmpeg) come from `.env`, see `.env.example`; tests without them are skipped.
- pro6000: `uv sync --no-group cpu --group cu130` (the frozen torch is shared by hard links); mpv with VapourSynth and ffmpeg are in `research_pro/_toolchains/mpv-env`; clang-tidy there needs
  `--extra-arg=-resource-dir=$(clang++ -print-resource-dir)`.
- The picture of the network is checked against `tests/reference.py`, which is checked against the released PyTorch code.

## Traps

- mpv destroys the script, the VapourSynth core and the plugin library at every seek. The plugin stays in memory (`nodelete`, `GET_MODULE_HANDLE_EX_FLAG_PIN`) and keeps the network for 10 s.
- mpv's clip has a length of INT_MAX / 16, no frame rate, and a duration per frame. At the end of a file, asking for a frame that does not exist also loses the frame that asked: request the next frame
  only when it is used.
- `rifecpp` is the plugin's namespace; `rife` belongs to the ncnn plugin.
- Networks see luma only. There are no kernels for RGB input; the user decided this on 2026-12-22.
- Catmull-Rom samples are clipped to 0 to 1 before the blend, as in training.

## Models

`tools/trained.py` for weights of the research repository (`nightly` from a run folder, the default model from a weights file); it compares with the training network and writes nothing if they
differ. `tools/convert.py` for released weights, folded from RGB to luma. Files go to `models/` (not in
git) and to the release of the repository.
