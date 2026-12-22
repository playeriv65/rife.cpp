# The panel

A window for the program `rife`. It has no knowledge of ffmpeg, codecs or models: options, their values and defaults come from `rife actions` and the `*.list` actions (`docs/cli.md`), so a new
parameter of the program appears here by itself; `lib/src/ui/labels.dart` has its Chinese and English name, and until it has one the program's description is shown.

| folder of `lib/src` | |
|---|---|
| `model` | plain data |
| `ports` | what the platform has to bring: `Rife` runs actions, `Files` chooses and shows files |
| `state` | catalog, chosen options, queue, pictures to show; `ChangeNotifier`, no widgets |
| `ui` | widgets |
| `desktop` | the ports with processes and dialogs; the only place for `dart:io` |

`test/architecture/layer_boundaries_test.dart` keeps the direction. A web page needs two other adapters and a `main.dart`, nothing else (compiled once on 2026-12-22).

```
flutter test                                                            # with stand-ins, no ffmpeg needed
RIFE_FFMPEG=<ffmpeg> xvfb-run flutter test integration_test -d linux    # window, processes and videos are real
  RIFE_PROGRAM=<rife>                                                   # the real program instead of the stand-in
  PANEL_SHOTS=<folder> PANEL_CLIP=<video>                               # screenshots of every page
tool/build_ffmpeg.sh <work folder> <output folder>                      # the ffmpeg that ships for Windows
uv run icon/make.py                                                     # the icons, after a change of icon/icon.svg
```

- pro6000: `. /mnt/data/zelin4593/research_pro/_toolchains/gtk3-dev/env.sh` first (Flutter 3.47.7, GTK headers). Set `CUDA_VISIBLE_DEVICES=`: `codec.list` tries NVENC on a GPU.
- A person sees the name `rife.cpp`. The file is `rife-panel`: `rife` is the command line program, `rife.cpp.exe` looks like a disguised source file to people and virus scanners, and Linux desktops
  open `rife.cpp` in an editor. The version is that of `CMakeLists.txt` (`test/version_test.dart`).
- To run the program itself under xvfb on pro6000, set `DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent`: GTK waits 25 s for the session bus there before it opens a window.
- `test/support/fake_rife.dart` follows the contract; change both together.
- A filter, encoder or muxer that the program starts to use has to be added to `tool/build_ffmpeg.sh`; CI runs the panel with that build on Windows.
- Closing standard input is the only way to cancel that works on Windows and after a crash of the panel; never `kill` the program, its ffmpeg would go on.
