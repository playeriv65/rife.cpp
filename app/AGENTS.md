# The panel

RIFE Kit is a set of tools around rife.cpp: the page about this device, with which it opens unless the settings say otherwise (`Section.startOf`), a player that shows what is possible in real time, tools (new frames for files, slow motion, comparison), and settings; everything has to do with making new frames. It is a window for the program `rife`. It has no knowledge of ffmpeg, codecs or models: options, their values and defaults come from `rife actions` and the `*.list` actions (`docs/cli.md`), so a new
parameter of the program appears here by itself; `lib/src/ui/labels.dart` has its Chinese and English name, and until it has one the program's description is shown.

| folder of `lib/src` | |
|---|---|
| `model` | plain data |
| `ports` | what the platform has to bring: `Rife` runs actions, `Files` chooses and shows files, `Player` plays a video in a `AppWindow` of our window, `Store` keeps settings |
| `state` | devices, catalog, chosen options, queue, pictures to show, playback, speed test; `ChangeNotifier`, no widgets |
| `ui` | widgets |
| `android` | the same for a phone or tablet: `Phone` asks the part in Kotlin (`android/app/src/main/kotlin`), `PhoneMpv` has mpv's settings there. What both have in common is in `desktop` |
| `desktop` | the ports with processes and dialogs; the only place for `dart:io`. `Folders` says where everything is and where it may write. `MpvLibrary` runs mpv in this process (`native/mpv_host.c`), for Android and macOS |
| `web` | the ports in a browser, on the engine of `../web`; the only place for `dart:js_interop` and `package:web` |

`main.dart` starts `start_web.dart` in a browser and `start_native.dart` elsewhere.

`test/architecture/layer_boundaries_test.dart` keeps the direction. The page "This device" (`ui/device_page.dart`: the presets in `preparation.dart`, every level in `level_table.dart`) needs only `Rife` with `device.list`, `device.describe`, `device.rates`
and `device.presets`; `flutter build web -t test/support/device_page_alone.dart` shows it with a stand-in.

```
flutter test                                                            # with stand-ins, no ffmpeg needed
uvx --with psutil,pynput,pillow,python-xlib pytest window_test --panel=<RIFE Kit>   # (on a Mac pyobjc-framework-ApplicationServices for python-xlib) the built panel with a real mpv, mouse and keys; takes over the screen
RIFE_FFMPEG=<ffmpeg> xvfb-run flutter test integration_test -d linux    # window, processes and videos are real
  RIFE_PROGRAM=<rife>                                                   # the real program instead of the stand-in
  PANEL_SHOTS=<folder> PANEL_CLIP=<video>                               # screenshots of every page
DEVICE_SHOTS=<folder> CJK_FONT=<font> flutter test test/ui/preparation_test.dart   # pictures of the page "This device" in all states
tool/build_ffmpeg.sh <work folder> <output folder>                      # the ffmpeg that ships for Windows
tool/build_android.sh <player> <model.gguf>                               # the APK (docs/android.md)
python test/android/pixels/pixels.py <folder> <model.gguf>               # HDR and SDR values on a phone (docs/android.md, "HDR")
tool/build_macos.sh <player> <model.gguf> [demo.mp4]                    # RIFE Kit.app and its disk image, on a Mac (docs/macos.md)
tool/build_page.sh                                                      # the web page without the engine, in build/page
tool/build_web.sh <releases> <output folder>                            # the same with engine and models, after `npm run build` in ../web
CHROME_EXECUTABLE=<chrome> flutter test --platform chrome test/web        # its ports
node ../web/tests/kit.mjs <that folder> <video> [folder for screenshots]  # the page in a real Chrome, with mouse and files
uv run icon/make.py                                                     # the icons, after a change of icon/icon.svg
```

- Built with Flutter 3.47.7; on Linux the headers of GTK 3 are needed.
- People who do not program get RIFE Kit: `RIFE-Kit.exe`, on Linux `rife-kit`. What is for developers is called rife.cpp, and the command line program `rife`. The version is that of `CMakeLists.txt` (`test/version_test.dart`).
- To run the program itself under xvfb on a server without a session bus, set `DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent`: GTK waits 25 s for the session bus there before it opens a window.
- A circle that turns never lets `pumpAndSettle` return: tests of a speed test that says which level it times ask for less motion (`disableAnimations`), as people can in their system.
- `test/ui/pages_test.dart` goes through every page with letters of twice the size, from 320 pixels on, and with the bars and the camera of a phone, in all languages: a new page or tool belongs there, and `PICTURES=<folder>` shows them. `ui/room.dart` has what a layout asks about them.
- `ReportDialogs` never asks over a film, paused or not. What waits lies in the preferences (`questions`), so that the next start can ask.
- `test/support/fake_rife.dart` follows the contract; change both together.
- `test/support/playback_bench.dart` lets things happen to the playback by name (opened, late, jump, pause, minutes pass) without a player or waiting: the place for a new case about its states.
- A filter, encoder or muxer that the program starts to use has to be added to `tool/build_ffmpeg.sh`; CI runs the panel with that build on Windows.
- Closing standard input is the only way to cancel that works on Windows and after a crash of the panel; never `kill` the program, its ffmpeg would go on.

## On a Mac

- docs/macos.md. The window's part is `macos/Runner/AppWindow.swift`, which answers what `NativeWindow` asks. Dart runs on the main thread there: whatever changes the size of the window waits until Dart's call has been answered (`afterDart`), or Flutter stands still for a second.
- Nothing in mpv may wait for the main thread, for the same reason (`players/mpv/patches/0004`).
- `.github/workflows/macos.yml` is the Mac: pages, package, player. Its GPU is a virtual one: MoltenVK crashes there with textures in heaps, hence `MVK_CONFIG_USE_MTLHEAP=0`, and its times say nothing.
- Keys are written as elsewhere in `Act`; `Ctrl` there is Cmd on a Mac (`ui/player/key_names.dart`).

## Browser on Android

- docs/android.md, "Browser". The scripts in the pages are those of the extension: change them in `../web`, never here. A new question of theirs to the app goes into `PageLink.kt` and into its stand-in in `../web/tests/webview.mjs`; it may not give a page
  more than it has now without a reason.
- The sites are in `../web/webview/sites`; a site is listed after its videos were seen with new frames on a phone.
- What Flutter shows over the page gets the finger only through `_over` of `ui/browser/browser_page.dart`; without it the page does.
- What a page may not see (history, bookmarks, tabs) is never shown in a WebView.
- `cd android && ./gradlew :app:testDebugUnitTest` runs the tests of the Kotlin part, after one `flutter build apk`.

## In a browser

- The home page of the browser extension is the same page in its package (`PanelApp.extension`, `packed` in `web/site.dart`; web/README.md): its page "This device" also has the choice for the videos of other pages, it tests the GPU by itself, has one model, and keeps its settings where the extension reads them (`ExtensionStore`).
- The same interface: `PanelApp.browser` saves results instead of showing their folder, and starts no speed test by itself, which would load 11 MB that nobody asked for. What the player cannot do is not in `Player.acts`,
  `Player.settings`, and the interface shows nothing for it: ask there, not for the platform.
- The picture (`web/picture.dart`) lies under Flutter's canvas, which has a hole there, as on a phone (`AppWindow.pictureBelow`). No `HtmlElementView`: that would cut every frame of the interface into canvases above and below.
  Subtitles are text of the page, so they have the fonts of the system.
- `WebPlayer` takes the commands and properties of mpv that the app uses and says the same back, so state and controls know no difference. What a `<video>` does not have it keeps itself.
- A file is known as `blob:<number>#<name>`; it is gone with the page, so it does not go into `Recent`. Where a film goes on is kept by name and length.
- `Rife` answers with the actions `device.*`, `model.*`, `video.probe`, `video.interpolate`, `video.slow_motion`, `video.compare` and with `frames`; `test/web/web_rife_test.dart` holds their options against the contract of `rife`. GitHub sends no CORS headers with the files of a release (seen 2026-12-23), so a page cannot read them: the site has them in `files/`, in folders named
  like the releases (`web/site.dart`), and once read they stay in the browser. Where the site is says `rel="home"` in `index.html`; `build_web.sh` writes it, so the page can also have a site of its own.
- All but `index.html` lies in a folder named by its content, to which `<base>` leads, so browsers may keep it for good. `Uri.base` is the address of the page and not that folder: use `document.baseURI`.
- Nothing comes from other sites while it runs, which `kit.mjs` checks: `build_page.sh` puts Flutter's renderer, the letters of all texts (76 KB, from the `.arb` files and the sources) and Noto's pieces for other letters beside it.
- First page: 3.0 MB with gzip, 2.3 MB with brotli, of which the renderer is half and the app a third; the kernels are 160 KB. The first film brings the model, 11 MB. Browsers without WasmGC take the
  JavaScript build instead. A server has to send `.wasm` and `.mjs` with their types; no other headers are needed.
- What a tool makes lies in the browser's own files until its line in the queue is removed (`Files.release`) or the page is gone; `Files.show` saves it. Before that the browser asks when the page is closed (`web/src/tools.ts`).
- A film with a codec that Chrome does not know loads as sound alone: `videoWidth` 0 means the wrong format, not a song.

## The extension in browsers

The page `ui/browsers_page.dart` with `state/browser_extension.dart` and the port `Browsers`: docs/windows.md, "The extension in the browsers of others". The browser's own questions and switches are left to the person, policies and the profiles of browsers are not touched. A new
browser gets a line in `BrowserKind`, two pictures in `assets/browsers`, and has to be tried.

## The player

The real mpv runs inside our window (`--wid`), with its own settings in `player/` and commands over its JSON IPC; its picture never passes through Flutter. mpv holds the state: the controls show what mpv
reports (`model/media.dart`) and keep none of their own, so that keys and buttons cannot disagree. What mpv can do is asked of it by its properties and commands.

- **Widgets on the picture** (`ui/player/on_picture.dart`): mpv's window covers what Flutter draws. `OnPicture` gives the pixels of its child to mpv (`Player.lay`, the command `overlay-add`), which lays them over the film, also in
  full screen and in HDR. Mouse, keys and focus reach the widgets where they are, as everywhere in Flutter. Whatever shall be seen there needs an `OnPicture` around it: a `Tooltip` or `PopupMenuButton` of
  Flutter stays invisible. Every change sends the whole child again, so an animation that never ends costs all the time; there is none.
- **The interface** has the look of mpvEx and the order of the classic players. What one sets while watching has a button on the bars, which opens one panel with sliders, lists and switches; nothing is more than two
  clicks away or reachable by a key alone. The film has the whole window, and nothing that comes or goes on it moves or shrinks it: a panel lies over its right side, that for subtitles above the place of
  the subtitles. A window without room folds buttons into one panel, "More" (`_foldedAt`). `test/ui/play_test.dart` opens every panel in four sizes and both languages, and wants a name on every icon (`Named`).
- **The right mouse button** opens a menu (`ui/player/menu.dart`) as in VLC, MPC-HC and mpv: single actions, and the common lists once more, one level deep. Rare actions are only there: copy the picture, window on top, a repeated
  section, the folder and details of the file, the page of keys.
- **A click acts when it comes.** The first click of a double click pauses, the second one takes it back: waiting for it would make every pause 0.3 s late.
- **Keys**: one table, `model/act.dart`, with mpv's names of keys and, where mpv has the function, its keys. The page of keys and the tooltips read it. Any other key goes to mpv.
- The pictures at the seek bar come from a second mpv without a window (`desktop/mpv_glance.dart`), which ends by itself (`player/glance.lua`). Links have none.
- Where a video goes on is mpv's `watch-later`; the list on the first page is `state/recent.dart`.
- `app_window.*` in linux/runner and windows/runner makes the native window for the picture. It lets all input through to Flutter.
- The demo is `demo/tears-of-steel.mp4` beside the program; without it there is no button.
- **A comparison in halves exists for the demo only** (`state/demo_comparison.dart`): `video.compare` computes it once, and it stays in `comparisons` of the cache, in a browser among its own files (`ComparisonStore`). The folder is named by demo, model and version of RIFE Kit:
  with another one the old files go. `Playback.compares`: such a film has its new frames already, so the player makes none.
  It plays while it is written (`ComparisonStore.growing`: mpv's `appending://`, `MediaSource` in a browser) if the first second of computing says that the rest will be there in time, else when it is whole; that is decided once for every computing.
- Linux needs X11 (or XWayland) and mpv 0.40 or newer with Lua; an mpv without X11, like that of conda-forge, opens no window.
- New frames (`desktop/new_frames.dart`): our mpv (`players/mpv`) has the filter `rife`, which takes commands and says how it does as metadata. An mpv of the system on Linux uses the filter `vapoursynth`
  with the script of mpv-lazy (`players/mpv-lazy`) and two files. Without VapourSynth, plugin or GPU the video plays as it is and the panel says why; mpv tells that only in its log (`user_filter_wrapper`, `vf`).
- `Models` (page "Settings") asks `model.list` for the models and their files, and GitHub only when the page is opened. The chosen one goes to the player with `Player.smooth`.
- `SpeedTest` runs `device.presets` while nothing plays, once per GPU, driver, model and version, and at every later start for two seconds (`extent=brief`), because computers lower their clock: the times of 1080p become the new
  ones, and where they are more than 15% off the whole test follows. One look per start, never a loop. The panel `ui/preparation.dart` on the page of the tools shows it, and one line on that of the player while something is not ready: kernels are counted by the program, nothing is guessed from time; the page "This device" adds `device.rates`. What the presets are is decided by the program and not here. Before the test
  playback begins fast and rises (`LevelLimit.climbing`). A preset goes to the player as `max-720/4` and gets faster when frames come late (`LevelLimit`); a level chosen by hand goes as `720/4` and is never changed, the panel only says that it is too slow.
- `Tuning` runs `device.tune` when a person asks for it in the settings; the player and jobs end it, and the presets are timed again after it. The panel of the first page reminds of it with one line, once per GPU.
- The log (`state/log.dart`) hears the panel, `rife` (`LoggedRife`), mpv and the playback, a line for a change and one a minute. No name of a file, film, site or person may get into it: `Cleaner` takes them out of every line before it is
  written, `mpvLine` drops what parts of mpv say that speak of the film, and whoever opens a file calls `Cleaner.hide` first. A new source of lines gets its cases in `test/model/cleaner_test.dart`.
- "Send report" (`ui/report.dart`, `state/reporter.dart`) sends exactly what it shows, to the address given by `--dart-define=REPORTS=...`; without one there is no button. An error gets one with `ReportButton(code)`.
  `ReportDialogs` in the same file is the only place that opens dialogs about reports, one at a time: after a start that did not come to its end, after a failure (once per code and start, not for what a person can mend alone), after a speed test. None opens
  over a film that plays. A new source of errors goes into its `_look`; an error that only a page knows is given to `failed`.
  `state/speed_reports.dart` sends what a speed test found, to the same address with `?speed`, and only after a yes; it names each value that goes along.
  In the extension the popup opens the home page with `?report`, and the sheet (`ui/report_sheet.dart`) has what the pages with videos wrote down (`../web/src/record.ts`).
  `test/desktop/http_reports_test.dart` sends to the real receiver, `../server/reports.py`.
- In a browser there is one log for the app, the page and its GPU: `../web/src/log.ts`, which `web/web_log.dart` writes into. `?log` shows it over the page. `RIFE_TESTS=report node ../web/tests/phone.mjs <page>` sends one from there.
- Settings of the panel: `panel.json` in `%APPDATA%/rife.cpp`, on Linux in `~/.config/rife.cpp`, and in the folder `user` beside the program where there is one (portable).
- `rife` is expected in `tools`, mpv in `player`: a person sees one program. Packages for Windows: `docs/windows.md`.
- mpv finds the Python of VapourSynth through the PATH: started from an environment of `uv` or conda it can find the wrong one, and no new frames are made.
