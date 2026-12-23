# RIFE Kit for Windows

Two packages with the same files, made by `.github/workflows/release.yml`:

| | portable (`-portable.zip`) | installer (`-setup.exe`, `app/windows/installer/rife_kit.iss`) |
|---|---|---|
| start | `RIFE-Kit.exe`, the only program in the folder | start menu; desktop, if wanted (off at first) |
| settings, caches and downloaded models | in the folder `user` beside the program | `%APPDATA%\RIFE Kit`, `%LOCALAPPDATA%\RIFE Kit` |
| registry | nothing | the entry for uninstalling; if wanted (off at first) "Open with" for videos, and `rife` on the PATH |
| rights | none | none: for the present user, in any folder |
| remove | delete the folder | uninstall; it asks about the settings and keeps them if in doubt |

Without questions: `setup.exe /VERYSILENT /SUPPRESSMSGBOXES /DIR=<folder> /TASKS=desktopicon,openwith,addtopath` and `unins000.exe /VERYSILENT /SUPPRESSMSGBOXES [/DELETESETTINGS]`.

| folder | |
|---|---|
| `RIFE-Kit.exe`, `data`, DLLs | the panel (Flutter) |
| `tools` | `rife`, ffmpeg, the model that comes along |
| `player` | our mpv (`players/mpv`) with its settings, and `rife.dll`, which it loads |
| `demo` | the film behind "Play the demo" with its license; in `methods` its right half as DIS and MEMC make it, computed before |
| `licenses` | what is in the package, with versions and licenses |

There is no batch file: the panel sets the folders for the programs that it starts, and starts them without a console window. `app/window_test/test_package.py`
installs, plays, updates and removes both packages in CI and fails if any other window appears or anything stays behind.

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
| mpv, built by `players/mpv/build_windows.sh` | 0.42.0 with small changes; it and the 15 libraries in it: `players/mpv/sources.txt` | LGPL 2.1 or later; the libraries LGPL, MIT, BSD, Apache 2.0 and others as free | `rife.cpp-<version>-mpv-sources.tar.xz` beside the packages |
| FFmpeg for the tools, built by `app/tool/build_ffmpeg.sh` | 9.1, with dav1d 1.5.4, libvpl 2.17.0 | LGPL 2.1; BSD; MIT | https://github.com/FFmpeg/FFmpeg |
| ModernZ | 579897e8 | LGPL 2.1 | https://github.com/Samillion/ModernZ |
| Flutter, `desktop_drop`, `file_selector` | 3.47.7 and `app/pubspec.lock` | BSD, Apache 2.0 | https://github.com/flutter/flutter |
| 17 seconds of the film Tears of Steel, (CC) Blender Foundation, mango.blender.org | cropped, 1920x856, AV1, no sound | CC BY 3.0 | https://media.xiph.org/tearsofsteel/tearsofsteel-4k-tiff/ |
| Microsoft Visual C++ runtime | of the build | not open source; Microsoft allows programs to bring it along | - |

yt-dlp is not in the packages; mpv uses one that is installed.

Neither FFmpeg contains GPL or non-free parts, and CI asks ours in `tools` for its options (`test_package.py`). NVENC, AMF and Quick Sync are only headers with free licenses and use the driver of the
computer. The Visual C++ runtime is the only part that is not open source. SignPath allows "system libraries", and whether it counts as one is for them to say; without it the panel does not start on a computer
that lacks it.

mpv and the libraries in it are under the LGPL or freer: whoever passes `mpv.exe` on has to offer the sources and the way to build it. Both are in `mpv-sources.tar.xz`, which every release has to have beside the
packages (`tools/package.py` puts it there). rife.cpp stays under its own license: mpv is a separate program that is started and spoken to over a pipe, and it loads `rife.dll`, which anybody may exchange.
