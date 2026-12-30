# RIFE Kit for macOS

The same panel, tools and player as on the other systems, for Macs with an Apple processor and macOS 13 or later. The network runs on [the engine for Metal](metal.md).

## Building

On a Mac with Xcode, Flutter 3.47.7, cmake, meson, ninja, pkg-config and GNU tar:

```
players/mpv/build_macos.sh <work folder> player                             # mpv with our filter, FFmpeg and MoltenVK, about 15 minutes
app/tool/build_macos.sh player rife-4.25-lite-enhanced-20261223.gguf tears-of-steel.mp4  # RIFE Kit.app and a disk image with it
```

`.github/workflows/macos.yml` does the same on a Mac of GitHub, with the tests: pages, tools with the network on the GPU, and the player with real mouse and keys (`app/window_test`).

| in `RIFE Kit.app/Contents` | |
|---|---|
| `MacOS`, `Frameworks` | the panel; libmpv, FFmpeg's libraries, MoltenVK, `librife.dylib`, `libmpv_host.dylib` (`app/native`) |
| `Resources/tools` | `rife` with its model, `ffmpeg`, `ffprobe` |
| `Resources/player` | settings of mpv, and `glance`, the second mpv that makes the small pictures at the seek bar |
| `Resources/demo`, `Resources/licenses` | |

Settings are in `~/Library/Application Support/RIFE Kit`, everything that can be made again in `~/Library/Caches/RIFE Kit`.

## The picture of the player

No other program can draw into a window of ours on macOS, so mpv runs in the process of the app, as on Android. The ways that players take there, read on 2026-12-27:

| | who does it | drawn by the GPU per frame | HDR | what Flutter does while only the film moves |
|---|---|---|---|---|
| **a view with a CAMetalLayer below a transparent Flutter view, mpv draws into it with Vulkan (MoltenVK)** | [MPVKit](https://github.com/mpvkit/MPVKit), after [mpv#7857](https://github.com/mpv-player/mpv/pull/7857), without Flutter | once, by mpv | possible: the layer has a colour space of its own | rests |
| the same with OpenGL, through mpv's render interface | [IINA](https://github.com/iina/iina/blob/develop/iina/ViewLayer.swift) (`CAOpenGLLayer`) | once | possible, through an interface that Apple has [deprecated](https://developer.apple.com/documentation/quartzcore/caopengllayer) | rests |
| a texture in Flutter | [media_kit](https://github.com/media-kit/media-kit/tree/main/media_kit_video/macos): OpenGL into a BGRA buffer of 8 bits | twice | lost | draws every frame of the film |
| `--wid` as on Windows | nobody: mpv's own window for macOS does not take one | | | |

The first one keeps most of what is shared: the interface leaves a hole where the film is, as on a phone and in a browser (`AppWindow.pictureBelow`), and state, controls and commands do not know the difference. mpv lacked a way to draw into the view of another program;
`players/mpv/patches/0004` adds the context `macembed`, which also tells mpv the size of the view and the screen that it is on, and does not wait for the main thread, where Flutter runs.
Frames go through main memory between decoder, network and mpv (`hwdec=auto-copy`), which on a Mac is the same memory as that of the GPU.

## Keys and menus

Cmd does what Ctrl does elsewhere (`ui/player/key_names.dart`). The menu bar (`ui/menu_bar.dart`) has what every program there has; its standard items come from macOS in the language of the system (`macos/Runner/*/MainMenu.*`). The green button and the menu turn full screen on
and off as the button of the player does.

## Opening it

The package is signed "ad hoc": Macs with an Apple processor run nothing without a signature, and this one says nothing about who made it. For a program that is not notarized [macOS asks](https://support.apple.com/en-us/102445) for these steps, once:

1. Open the disk image, drag RIFE Kit to Applications, open it. macOS says that it cannot check it: choose "Done".
2. System Settings, Privacy & Security, at the bottom "Open Anyway". The button is there [for about an hour](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac) after the first try.
3. "Open Anyway" once more, and the password of the computer.

Without these steps only a notarized program opens, and that needs a [membership in the Apple Developer Program](https://developer.apple.com/programs/) (paid, by the year) and a certificate "Developer ID".

## Licenses

mpv is built with `-Dgpl=false` and FFmpeg without GPL parts and without `--enable-version3`, so both are under the LGPL 2.1 or later. Each is a library of its own in `Frameworks` that can be exchanged; the package has to be signed again after that (`codesign --force --deep --sign -`).
https is opened with macOS's own TLS. `build_macos.sh` also makes `mpv-sources.tar.xz`, the sources with our changes, which a release has to bring. H.264 and HEVC are encoded by VideoToolbox.

## What only a real Mac shows

GitHub's Mac is a virtual one with a virtual GPU and a screen of 60 Hz in SDR. Seen there on 2026-12-27: pictures, controls, keys, full screen, the small window, menus in English and Chinese, a film from the Finder and from a link, an HDR film shown in SDR, and what macOS says to the downloaded package.
Not seen yet: times and power, HDR on a screen that has it, 120 Hz (ProMotion), Retina, sound, several screens, a notch, and the way through "Open Anyway".
Now and then a letter that was shown for the first time was drawn wrong for a moment there, twice in some forty pictures, and in none of twelve more starts; whether a real GPU does that is open.
