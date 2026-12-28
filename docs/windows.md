# RIFE Kit for Windows

Two packages with the same files, made by `.github/workflows/kit.yml`:

| | portable (`-portable.zip`) | installer (`-setup.exe`, `app/windows/installer/rife_kit.iss`) |
|---|---|---|
| start | `RIFE-Kit.exe`, the only program in the folder | start menu; desktop, if wanted (off at first) |
| settings, caches and downloaded models | in the folder `user` beside the program | `%APPDATA%\RIFE Kit`, `%LOCALAPPDATA%\RIFE Kit`, compiled kernels in `%LOCALAPPDATA%\rife.cpp` |
| registry | nothing | the entry for uninstalling; if wanted (off at first) "Open with" for videos, and `rife` on the PATH |
| rights | none | none: for the present user, in any folder |
| remove | delete the folder | uninstall; it asks about the settings and keeps them if in doubt |

Without questions: `setup.exe /VERYSILENT /SUPPRESSMSGBOXES /DIR=<folder> /TASKS=desktopicon,openwith,addtopath` and `unins000.exe /VERYSILENT /SUPPRESSMSGBOXES [/DELETESETTINGS]`.

| folder | |
|---|---|
| `RIFE-Kit.exe`, `data`, DLLs | the panel (Flutter) |
| `tools` | `rife`, ffmpeg, the model that comes along; in `players` the VapourSynth plugin and the scripts that `rife player.setup` puts into players |
| `player` | our mpv (`players/mpv`) with its settings, and `rife.dll`, which it loads |
| `demo` | the film behind "Play the demo" with its license |
| `extension` | the browser extension without its model, which is in `tools` |
| `licenses` | what is in the package, with versions and licenses |

There is no batch file: the panel sets the folders for the programs that it starts, and starts them without a console window. `app/window_test/test_package.py`
installs, plays, updates and removes both packages in CI and fails if any other window appears or anything stays behind.

## Players of others

`rife player.*` ([cli.md](cli.md#players)) and the page "Set up players". Read on 2026-12-26, PotPlayer tried on 2026-12-27:

| player | |
|---|---|
| mpv-lazy ([mpv_PlayKit](https://github.com/hooke007/mpv_PlayKit)) | set up. Its package has VapourSynth and Python inside, which load every plugin in `vs-plugins`; the one with `noVS` in its name lacks them |
| another mpv | set up if it is a portable one: `VSScript.dll`, `vs-plugins` and `portable_config` beside `mpv.exe` |
| PotPlayer, 64 bit | set up, with VapourSynth and Python put beside it. Tried with 25.05.14, see below |
| PotPlayer, 32 bit | not yet: there is no `rifecpp.dll` of 32 bit |
| MPC-HC, MPC-BE | not yet. They have no VapourSynth of their own |

PotPlayer is closed source and nobody documents this, so it was found by trying:

- It loads `VSScript.dll`, Python and `vs-plugins` from its own folder; nothing has to be installed or registered.
- It keeps the text of the script in the registry, not its place: `VapoursynthScript`, and `VapoursynthUse` = 1 turns it on.
- The script gets `video_in` without a rate, `container_fps` and `display_fps`. `_DurationNum` / `_DurationDen` of a frame hold its time, not how long it lasts. A script that believes them makes frames that are never shown, so ours sets the
  rate from `container_fps` first. For a film with a variable rate that is only the mean.
- With `UseIni` = 1 it keeps its settings in an INI file. That is not supported.

All of these players take DirectShow filters, and [VapourSynth Filter](https://github.com/CrendKing/avisynth_filter) (MIT) is one. Its settings are documented: `vapoursynth_filter.ini` beside the player, or the registry. It needs
an installed VapourSynth, its installer registers it with Windows, and the player has to be told to use it, in PotPlayer by hand
([a guide of others](https://github.com/Coffecient/potplayer-rife-setup)). So that is a way with some clicks left, not tried here.

## The extension in the browsers of others

The page "Browser extension" (`app/lib/src/state/browser_extension.dart`, `app/lib/src/desktop/desktop_browsers.dart`) finds Chrome and Edge by the
[App Paths](https://learn.microsoft.com/windows/win32/shell/app-registration) of Windows. Tried on 2026-12-28 with Chrome and Edge 159.

What browsers allow on Windows, read on 2026-12-28:

- Chrome takes an extension from another program only out of the Chrome Web Store, by an entry in the registry, and asks the person before it turns it on; files of an extension (`.crx`) that lie on the computer are refused
  ([Chrome](https://developer.chrome.com/docs/extensions/how-to/distribute/install-extensions)).
- Edge documents the same entry for Edge Add-ons and for the Chrome Web Store, below `HKEY_LOCAL_MACHINE`, which needs the rights of an administrator
  ([Edge](https://learn.microsoft.com/microsoft-edge/extensions/developer-guide/alternate-distribution-options)).
- A person can load a folder in both, with "Developer mode" on ([Edge](https://learn.microsoft.com/microsoft-edge/extensions/getting-started/extension-sideloading)). Chrome has taken the switch `--load-extension` out
  ([announcement](https://groups.google.com/a/chromium.org/g/chromium-extensions/c/1-g8EFx2BBY/m/S0ET5wPjCAAJ)), and `chrome://extensions` on the command line opens an empty page: the address has to be pasted.

So, as long as the extension is in no store:

1. RIFE Kit copies the folder to `extension` beside its settings and puts the model into it. The browser loads it from there at every start, so it has to stay.
2. It copies the address of the page of extensions, opens a new window of the browser, whose address bar has the focus, and shows the four steps that are left.
3. It writes `kit.json` into the folder, with a port of this computer and a random word. When the browser has loaded the extension, its service worker sends the word there (`tellKit` in `web/extension/background.js`); the page then says that it is installed, and the
   file goes. Nothing of the browser is read or changed.

A newer RIFE Kit offers to replace the files; the browser reads them at its next start.

Once it is in a store: build with `--dart-define=CHROME_STORE=<address>` or `EDGE_STORE=<address>`. The browser then has one button, which opens that page in it. The entry in the registry would save no step: it needs an administrator, a restart of the browser and the same yes.
The pictures in `app/assets/browsers` show the pages of Chrome 159 and Edge 159. Edge has its switch in a menu when its window is narrow.

## What Windows says about a program without a signature

Read in Microsoft's documentation on 2026-12-22:
[SmartScreen](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/smartscreen-reputation), [ways to sign](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options).

- Downloaded and started, it brings the blue window "Windows protected your PC". "More info", then "Run anyway" starts it. Companies can take that button away.
- Windows learns to know every unsigned file by itself, from its downloads: each version starts anew. For signed files the publisher counts.
- Windows 11 with Smart App Control on does not run unsigned files that it does not know. There is no button.

| signature | cost | who | warnings |
|---|---|---|---|
| [SignPath Foundation](https://signpath.org/terms.html) | free | open source projects that are public, released and built from their own source; two-factor login, a page about the signing, every release confirmed by hand | until known; the publisher shown is SignPath Foundation |
| Azure Artifact Signing | about $10 a month | persons in the USA and Canada, organisations there, in the EU and the UK | until known |
| OV certificate | $150 to 300 a year, key on a token | everybody | until known |
| EV certificate | $400 a year and more | organisations | the same as OV since 2024 |
| Microsoft Store, as MSIX | free | everybody | none |

Planned is SignPath Foundation. It signs `RIFE-Kit.exe`, `rife.exe`, `rifecpp.dll`, `rife.dll` and the installer, which are built from our source; the uninstaller that Inno Setup puts into the
folder and the parts of others stay as they are. Steps: `docs/release.md`, policy: `docs/code_signing.md`.

## Programs of others in the packages

| | version | license | source |
|---|---|---|---|
| mpv, built by `players/mpv/build_windows.sh` | 0.42.0 with small changes; it and the 15 libraries in it: `players/mpv/sources.txt` | LGPL 2.1 or later; the libraries LGPL, MIT, BSD, Apache 2.0 and others as free | `RIFE-Kit-<version>-mpv-sources.tar.xz` beside the packages |
| FFmpeg for the tools, built by `app/tool/build_ffmpeg.sh` | 9.1, with dav1d 1.5.4, libvpl 2.17.0 | LGPL 2.1; BSD; MIT | https://github.com/FFmpeg/FFmpeg |
| Flutter, `desktop_drop`, `file_selector` | 3.47.7 and `app/pubspec.lock` | BSD, Apache 2.0 | https://github.com/flutter/flutter |
| 10 seconds of the film Tears of Steel, (CC) Blender Foundation, mango.blender.org | 1920x856, AV1, no sound | CC BY 3.0 | https://mango.blender.org/download/ |
| VapourSynth, for PotPlayer: its portable package | R72 | LGPL 2.1 | https://github.com/vapoursynth/vapoursynth |
| Python, for PotPlayer: the embeddable package | 3.12.10 | PSF License | https://www.python.org/downloads/release/python-31210/ |
| Microsoft Visual C++ runtime | of the build | not open source; Microsoft allows programs to bring it along | - |

yt-dlp is not in the packages; mpv uses one that is installed.

Neither FFmpeg contains GPL or non-free parts, and CI asks ours in `tools` for its options (`test_package.py`). NVENC, AMF and Quick Sync are only headers with free licenses and use the driver of the
computer. The Visual C++ runtime is the only part that is not open source. SignPath allows "system libraries", and whether it counts as one is for them to say; without it the panel does not start on a computer
that lacks it.

mpv and the libraries in it are under the LGPL or freer: whoever passes `mpv.exe` on has to offer the sources and the way to build it. Both are in `mpv-sources.tar.xz`, which every release has to have beside the
packages (`tools/package.py` puts it there). rife.cpp stays under its own license: mpv is a separate program that is started and spoken to over a pipe, and it loads `rife.dll`, which anybody may exchange.
