# mpv with new frames

The players for Windows, Android and macOS bring their own [mpv](https://mpv.io): version 0.42.0, built from source, with a filter that makes new frames with rife.cpp. No Python and no VapourSynth.

Everything here is under the **LGPL 2.1 or later** (`LICENSE`), as mpv itself, and not under the Apache License of the rest of rife.cpp. Nothing in `src` uses it.
The FFmpeg that `build_android.sh` makes is under the LGPL **3** or later: it opens https with Mbed TLS, for which its configure asks for `--enable-version3`. OpenSSL 3.5 would leave it at 2.1
and is five times as large (3.2 MB of `libavformat.so` instead of 0.6). On Windows FFmpeg uses the system's TLS and stays at 2.1.

| | |
|---|---|
| `patches/0001` | A precise seek decodes from the key frame before its target. mpv throws these frames away behind the filters; now it does so before them, so that nothing is computed for a frame that nobody sees |
| `patches/0002` | the filter `rife`: `vf_rife.c` decides when to show and to compute what, `rife_frames_memory.c` is the way through main memory |
| `patches/0003` | Android: `rife_frames_android.c` and a change to `hwdec_aimagereader.c`, buffers that decoder, network and video output share |
| `patches/0004` | macOS: the context `macembed`, with which mpv draws with Vulkan (MoltenVK) into a view of the program that it runs in (`--wid`: an `NSView` with a `CAMetalLayer`) |
| `patches/0005` | Android: a surface in HDR for films in HDR (`context_android.c`), option `android-surface-hdr` |
| `patches/0006` | Android: a new surface for a new size. A paused video is drawn only once then, and showed a corner of its picture, enlarged |
| `patches/0007` | A stream that cannot seek begins at the target of `--start` as soon as it is decoded up to there, not only after the next key frame |
| `sources.txt` | everything in our mpv for Windows, Android and macOS: version, license, address |
| `build_android.sh` | the libmpv for RIFE Kit on Android with FFmpeg's libraries and programs, on Linux with the NDK, in about 5 minutes: `ANDROID_NDK=<r29> ./build_android.sh <work> <output>` |
| `build_macos.sh` | the libmpv for RIFE Kit on macOS with FFmpeg's libraries and programs and MoltenVK, on a Mac: `./build_macos.sh <work> <output>` |
| `sources.sh` | what they have in common: fetching, patching, licenses, the archive of the sources |
| `build_windows.sh`, `environment.yml` | build it on Linux, in about 20 minutes: `mamba env create -f environment.yml && mamba run -n mpv-windows ./build_windows.sh <work> <output>` |

For another system: put `include/rife.h` into `video/filter` of mpv 0.42.0, apply the patches, and build mpv as usual. A player on a computer needs only `0002`; `0001` makes precise seeks faster. The filter finds the library as `librife.so`, `librife.dylib` or `rife.dll`, or where `library` says:

    mpv --hwdec=auto-copy --vf=rife:model=rife-4.25-lite-enhanced-20261223.gguf film.mkv

| option | |
|---|---|
| `library`, `model`, `cache` | files, and the folder for compiled kernels, by default that of the program `rife` |
| `fps` | frames in a second; 0, the default: the refresh rate of the display divided by a whole number, nearest to 60 and not under 48 |
| `display` | the refresh rate, if mpv does not know it |
| `level` | `smooth`, `balanced` or `quality`, the default, which gets faster by itself where the GPU is too slow; or one that stays, such as `720/4` or `all/4` ([levels.md](../../docs/levels.md)) |
| `max-width`, `max-height` | larger pictures are made smaller first |
| `share` | of the time between two frames that the GPU may work for the new ones, 0.7 |
| `gpu` | a number as in `include/rife.h`, -1 for the processor; `auto`, the default: the first GPU that runs the engine. If none does, or it computes wrong pictures, the processor takes its place, and the log says so |
| `network-lines` | as in `include/rife.h` |

While it plays: `vf-command <label> <command> <value>` with `level`, `enabled` (`yes`, `no`), `gap` (`rife_set_gap`), `speed` (of the playback) and `display`. The property `vf-metadata/<label>` says how it does: `state` (`opening`: the driver still compiles the network and the video goes on as it is; `working`, `enough`, `off`, `failed`), `error`, `level`, `source-fps`, `fps` (how many there should be; those that show nothing new are not put out), `device` (the name of what computes), `processor` (`yes`, `no`: whether that is the processor), `frame-mean-ms`, `frame-p95-ms`, `made`, `left-out` and more.

After a change of the filter: change it in a clone of mpv with these patches as commits, then `git format-patch --no-signature --zero-commit -o <here>/patches v0.42.0`.

`test_filter.py` tests the filter without a GPU, with the stand-in of the network from a build with `RIFE_TESTS`: rates, speeds, changes while it plays, jumps, the end. It needs an mpv for Linux with the patches.
