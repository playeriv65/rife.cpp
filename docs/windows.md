# The program for Windows

Two packages with the same files, made by `.github/workflows/release.yml`:

| | portable (`-portable.zip`) | installer (`-setup.exe`, `app/windows/installer/rife_cpp.iss`) |
|---|---|---|
| start | `rife-player.exe`, the only program in the folder | start menu; desktop, if wanted (off at first) |
| settings and caches | in the folder `user` beside the program | `%APPDATA%\rife.cpp`, `%LOCALAPPDATA%\rife.cpp` |
| registry | nothing | the entry for uninstalling; if wanted (off at first) "Open with" for videos, and `rife` on the PATH |
| rights | none | none: for the present user, in any folder |
| remove | delete the folder | uninstall; it asks about the settings and keeps them if in doubt |

Without questions: `setup.exe /VERYSILENT /SUPPRESSMSGBOXES /DIR=<folder> /TASKS=desktopicon,openwith,addtopath` and `unins000.exe /VERYSILENT /SUPPRESSMSGBOXES [/DELETESETTINGS]`.

| folder | |
|---|---|
| `rife-player.exe`, `data`, DLLs | the panel (Flutter) |
| `tools` | `rife`, ffmpeg, models |
| `player` | mpv with our settings; Python and VapourSynth with the plugin and its model |
| `licenses` | what is in the package, with versions and licenses |

There is no batch file: the panel sets what mpv needs (`VSSCRIPT_PATH`, folders) for the programs that it starts, and starts them without a console window. `app/window_test/test_package.py`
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

The user chose SignPath Foundation on 2026-12-22. It signs `rife-player.exe`, `rife.exe`, `rifecpp.dll`, `rife.dll` and the installer, which are built from our source; the uninstaller that Inno Setup puts into the
folder and the parts of others stay as they are. Steps: `docs/release.md`, policy: `docs/code_signing.md`.

## Programs of others in the packages

| | version | license | source |
|---|---|---|---|
| mpv with FFmpeg, libplacebo, x264, x265 and others inside | afd386480c, release 20261210 of mpv-winbuild-cmake | GPL 3.0 as a whole | https://github.com/mpv-player/mpv, https://github.com/shinchiro/mpv-winbuild-cmake |
| FFmpeg for the tools, built by `app/tool/build_ffmpeg.sh` | 9.1, with dav1d 1.5.4, libvpl 2.17.0 | LGPL 2.1; BSD; MIT | https://github.com/FFmpeg/FFmpeg |
| ModernZ | 579897e8 | LGPL 2.1 | https://github.com/Samillion/ModernZ |
| VapourSynth | R82 | LGPL 2.1 | https://github.com/vapoursynth/vapoursynth |
| Python | 3.13.9 | PSF License | https://github.com/python/cpython |
| Flutter, `desktop_drop`, `file_selector` | 3.47.7 and `app/pubspec.lock` | BSD, Apache 2.0 | https://github.com/flutter/flutter |
| Microsoft Visual C++ runtime | of the build | not open source; Microsoft allows programs to bring it along | - |

yt-dlp is not in the packages; mpv uses one that is installed.

Checked on 2026-12-22: neither FFmpeg contains anything non-free. The recipe of mpv's (tag 20261210) has `--enable-gpl --enable-version3` and no `--enable-nonfree`; ours has neither, and CI asks the finished
program (`test_package.py`). NVENC, AMF and Quick Sync are only headers with free licenses and use the driver of the computer. mpv's archive also has a `d3dcompiler_43.dll` of Microsoft: it is left out, mpv takes
the newer one of Windows. The Visual C++ runtime is the only part that is not open source. SignPath allows "system libraries", and whether it counts as one is for them to say; without it the panel does not
start on a computer that lacks it.

## Before it is published

mpv is under the GPL, in this build version 3. Whoever passes the binary on has to say where exactly its sources are, and has to see to it that they stay there (section 6 d), or offer them himself. The recipe of the
build takes the newest state of most libraries, so their exact versions are not written down anywhere; those of mpv and FFmpeg are in the names of the files of that release. Two ways:

1. Name the release of mpv-winbuild-cmake and the commits, as most programs do that bring this mpv along. Nothing to build; not to the letter for the libraries.
2. Build mpv ourselves, as `app/tool/build_ffmpeg.sh` does with ffmpeg, from versions that are written down and with only what playing needs. That is to the letter, and the file becomes smaller.

rife.cpp stays under its own license: mpv is a separate program that is started and spoken to over a pipe. The plugin runs inside mpv's process and is under the Apache License 2.0, which goes together with
version 3 of the GPL.
