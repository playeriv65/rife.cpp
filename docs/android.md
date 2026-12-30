# Android

Build: `bench/README.md`; with the DSP of a Snapdragon: `docs/hexagon.md`. Measured on the OnePlus 15 (SM8850, Adreno 840, Android 16) on 2026-12-22.

## Frames in buffers of the system

`rife_frame.buffer` takes the `AHardwareBuffer` that a video decoder has filled, `rife_output.buffer` one to show or to draw from. No copy passes through the CPU. `src/engine/vulkan/android.cpp`.

- **In**: any 4:2:0 format that the GPU can sample, 8 or 10 bits, the decoder's own compressed ones too; matrix and range come with it. The buffer may be larger than the frames that are given (`rife_video`), decoders
  round its size up; the frame lies in its top left corner;
  if those that come back are smaller, it is scaled down first. That is how a 4K film should play on a phone: its screen has 1272 lines, so frames of 2160 lines cost 1.8 W more and nobody sees them.
- **Out**: `R8G8B8A8_UNORM`, or `R10G10B10A2_UNORM` for more than 8 bits, with the usage `GPU_DATA_BUFFER`. This phone gives nothing with two planes that a kernel can write to. If width and height are
  exchanged, the frame is turned by 90 degrees clockwise: held sideways, the screen can show it as it is. If it is not, the display controller cannot turn it and the system draws every picture with the GPU:
  0.2 W more, and the GPU's clock goes up.
  A kernel writes whole blocks of 16 x 16 pixels of that buffer: the GPU keeps it compressed, and with blocks that two groups share the turned output of 1272 lines took 1.3 ms at 1200 MHz instead of 0.3.
- **RGBA** (`rife_video.order`, up to 16 bits): in and out are `R8G8B8A8` with the bytes of the samples, two texels for a pixel of more than 8 bits (`R10G10B10A2` would end at 10). They are copied, not
  sampled: 0.8 ms for a new frame of 1280 x 718 with 8 bits on the OnePlus 15, 0.9 with 10, 0.6 for 4:2:0 (at time 1/2 and near it, so with a shared run of the network).
- Checked by `bench/buffers.cpp`, and with frames of a 1080p and a 4K film on all levels, turned or not: against the way through the CPU, converted to RGB, no value is off by a whole code.

## The library for apps

`android/` ([README](../android/README.md)) packs one library for Kotlin and Java, `librife_jni.so`, made by `cmake/android.cmake`. arm64 only, as the engine has not been built for phones with 32 bits; `Rife.isSupported` is false where the library is missing.
An emulator or a Chromebook with x86-64 would need another 0.6 MB; add `x86_64` to `abiFilters` for it. What makes it small, bytes in an APK on 2026-12-29:

| | bytes | what it costs |
|---|---:|---|
| `librife.so` of 0.2.1 with its kernels compressed | 1,090,629 | |
| the engine and its functions for Kotlin in one file; without the network on the processor, CUDA, tuning and measuring; without the kernels for the matrix units of AMD, NVIDIA and Intel, 8 bits, NVIDIA's pointers and the DSP | 777,597 | nothing: no phone and no function of the package reaches them |
| `-Oz` | 714,148 | the processor only copies pictures |
| files without the streams of C++, and no names of C++ in the message of a crash | 600,524 | `_ZN7Failure` in place of `Failure` |
| `-flto`, equal functions once | 566,284 | the link takes a minute |

The kernels are 325 KB of that. Exceptions stay: the engine reports every error by them, their tables are 60 KB.

- **Two packages**: `rife-android`, and `rife-media3` with the effect for Media3, which uses the public functions of the first one only.
- **Who has it as a dependency** gets no permission, no network, no Google service and no code but this, `kotlinx-coroutines-core`, `androidx.annotation` and the library of Kotlin. The model is not in it.
- **F-Droid** accepts packages with compiled code of a free license from Maven Central and JitPack, but no `.aar` or `.so` among the sources of an app ([inclusion policy](https://f-droid.org/docs/Inclusion_Policy/), `allowed_repos` in its
  [scanner](https://gitlab.com/fdroid/fdroidserver/-/blob/master/fdroidserver/scanner.py)). The library is the same, byte for byte, when it is built in another folder: it has no build id and no path. From source it needs the NDK and
  the compiler Slang, a program of the Khronos Group under Apache-2.0 with LLVM exceptions, which CMake downloads and checks.
- `LICENSE` and `NOTICE` lie in the package.

Measured on the OnePlus 15 on 2026-12-29, level `QUALITY`, the phone not cooled:

| | |
|---|---:|
| in the arm64 APK of an app with other native libraries, R8 on: both packages together | 572 KB |
| `Rife.warmUp`, once for a model and a driver | 2.4 to 3.1 s |
| first new picture of a process, 1024 x 576: after `warmUp`; without its cache | 0.18 s; 0.6 s |
| a new picture between two bitmaps of 1024 x 576: mean, P95, P99, max | 4.3, 5.0, 18, 29 ms |
| 50 bitmaps of 1024 x 576 to 99 by `frames`, which also looks for cuts; by single calls | 0.34 s; 0.28 s |
| memory of the process, of which 26 MB graphics | 170 to 200 MB |
| Media3, 10 s of 1080p from 30 to 60: export without the effect; with it | 2.1 s; 5.1 s |

- Later that day the engine learned RGB networks and shared memory: `librife_jni.so` takes 616 KB compressed instead of the 557 KB in that APK.
- **Slow motion** through Media3: at a quarter of the speed every one of 1139 frames came 16.7 ms after the one before.
- **HDR** through Media3 (PQ, and HLG from an AV1 file): in flat patches a new frame is at most 1.1 of 1023 away from its neighbours, 0.1 on average, a ramp has no larger steps than in the given frames, and the
  file keeps its curve, BT.2020 and the data of the mastering display. An HDR frame is computed as RGB of 16 bits.
- HLG in HEVC cannot be edited with Media3 on this phone, with or without the effect: the phone puts a tone mapper of its own behind the decoder, whose output Media3 cannot draw.

## In an app

An ordinary app may use both the DSP and the limit for the GPU's clock: tried with `bench` as an app (`bench/app`, target 36, no permission) on 2026-12-22. 1080p, 720 lines, block 4, 24 to 60: 9.5 ms per source
frame, of 41.7, 15.9 at 700 MHz, the same pictures as from the shell. SELinux refuses it the device files of the DSP (`/dev/fastrpc-cdsp`); Qualcomm's library then gets them from a service of the system,
`vendor.qti.hardware.dsp.IDspService`. On a phone without that service, or whose `/vendor/etc/public.libraries.txt` lacks `libcdsprpc.so`, the GPU works alone. The app needs

- `<uses-native-library android:name="libcdsprpc.so" android:required="false" />` in its manifest,
- its libraries unpacked (`extractNativeLibs`), because the DSP's program is read from a file, with `librife_dsp_v81.so` among them.

A program that the app starts from the folder of its libraries, as RIFE Kit does with `rife`, gets the DSP too. The linker does not count it to the app: a file below `/data` follows the rules of the system's programs
(`/linkerconfig/ld.config.txt`), where `dlopen("libcdsprpc.so")` finds nothing. The library then asks `android_load_sphal_library` of the system's `libvndksupport.so`. Without that the speed test timed the GPU alone.

For players: `rife_compare_on_gpu` tells cuts and repeated pictures from frames in buffers, `rife_pass` puts out a frame as it is in the size and format of the new ones. A decoder has few buffers: give a frame's buffer
back soon and show the copy of `rife_pass`, else the decoder stops when the player is paused.

## RIFE Kit

`app/tool/build_android.sh` builds the app (`docs/plan.md` says why it is made as it is): Android 12 and later, arm64, target API 36, signed with the debug key of the computer that builds it.

```
ANDROID_NDK=<r29> players/mpv/build_android.sh <work folder> <player>
(cd web && npm ci && npm run build)      # web/README.md
ANDROID_HOME=<SDK> ANDROID_NDK=<r29> JAVA_HOME=<JDK 17> app/tool/build_android.sh <player> models/rife-4.25-lite-enhanced-20261223.gguf
```

The SDK needs the platform 36, the build tools and the same NDK as `ndk/29.0.14206865` (a link will do), else Gradle loads it. Programs and libraries of others in the package:

| | version | license |
|---|---|---|
| mpv as `libmpv.so`, with libass, FreeType, FriBidi, HarfBuzz, Little CMS, libplacebo and uchardet in it | `players/mpv/sources.txt`, with our patches | LGPL 2.1 or later; the libraries LGPL, FTL, ISC and MIT |
| FFmpeg: seven libraries `libav*.so`, `libsw*.so`, and the programs `libffmpeg.so`, `libffprobe.so`, with dav1d and Mbed TLS | the same | LGPL 3 or later, without GPL parts (version 3 because of Mbed TLS); BSD; Apache 2.0 |
| Flutter and its packages | 3.47.7 and `app/pubspec.lock` | BSD, Apache 2.0 |
| androidx.webkit | `app/android/app/build.gradle.kts` | Apache 2.0 |

Built with `-Dgpl=false`, mpv is under the LGPL on Android as on Windows. There it runs in the process of the app, which stays under the Apache License: `libmpv_host.so` and mpv's filter only load `libmpv.so` and `librife.so` as shared
libraries. So whoever passes the APK on

- keeps mpv and FFmpeg as files of their own, which can be exchanged: replace them in the APK (`lib/arm64-v8a`), `zipalign`, sign it with a key of one's own and install it. Nothing in the app checks its signature;
- gives the texts of the licenses with it: they are in the APK (`assets/program/licenses`), and the app shows them ("View licenses" in its "About");
- offers the sources as they were compiled, with the patches and the script that builds them: `mpv-sources.tar.xz`, which `build_android.sh` makes, beside the APK in the release.

### HDR

A film in HDR10 (PQ) or HLG gets a surface with 10 bits, BT.2020 and its transfer function, and its static metadata go along; nothing is mapped, the display does that. This needs Android 13 and a screen that names the kind among its
HDR types; mpv maps it to SDR otherwise, as before. A film in SDR has the surface that it always had. Dolby Vision and the changing metadata of HDR10+ are not passed on. `FilmView.kt` asks the screen, mpv's option `android-surface-hdr` hears it.

Seen on a OnePlus 15 (Android 16, screen with HDR10, HLG, HDR10+ and Dolby Vision) on 2026-12-27:

- `dumpsys SurfaceFlinger`: the film's layer is `BT2020_PQ` with `hdr metadata types=3` (mastering display and light level), format RGBA_1010102, composed by the display itself (`DEVICE`). While it is there the panel goes from 21 to 103 nits for SDR white
  of the film, and the system dims the controls of the app by the same factor (`dimmingRatio` 0.2), so they stay as bright as before. A film in SDR has `V0_SRGB` and no dimming.
- Values, of 1023: patches of 32 greys and 16 colours at most 0.5 off, 0.9 in frames that the network passes on, and 1.7 in new ones: the filter of the output (`coefficients.slang`) computes in fp16, which moves 6% of the codes of 10 bits to the next one, and none of 8 bits; a ramp through all codes keeps every code. Frames of a film that the network only passes on are 0.3 off in the mean, P99 1.3.
- 24 to 60 frames per second at 1080p, 720 lines, block 4, 3671 pictures in 61 s: 16.7 ms apart in the mean, P90, P95 and P99 16.6, max 33. The 20 longer ones are none of the network's: the screen runs at 60.2 Hz, so one refresh in 4.4 s
  has no new picture, and the test film has a cut in its time stamps every 10 s. The same film mapped to SDR: 19 and 20.
- Power of the whole phone at that level, a dark film: 1.9 W in HDR and 2.1 W mapped to SDR, 5 passes each. Two more passes in HDR took 3.0 W from beginning to end, without late frames.
  That was the GPU at 1200 MHz in spite of its limit (see "The clock"), not HDR. Without new frames: 0.7 W in HDR, 0.8 to 0.9 W mapped to SDR, one pass each for a dark and a bright film.
- 4K at 24 frames per second plays with 60 as well; with the preset "Balanced" the player goes down to 480 lines there, in SDR as in HDR.

`app/test/android/pixels` checks this on a phone without showing anything: the surface is one that can be read, and patches of known values are compared with what the system would get.

```
app/test/android/pixels/build.sh app/build/android/lib/arm64-v8a <player>/include out
python app/test/android/pixels/pixels.py out models/rife-4.25-lite-enhanced-20261223.gguf
```

### Links

`https://` works in "Open link", from "Share" (a text with a link in it) and from "Open with" (a link to a video). FFmpeg checks the certificate against the authorities that Android trusts, and the app says when it is wrong. Android keeps
these in a folder with one file each, `/system/etc/security/cacerts`, since Android 14 `/apex/com.android.conscrypt/cacerts`. FFmpeg gives Mbed TLS only a file, so the app writes one from Android's own list of them (`AndroidCAStore`)
whenever it starts; authorities that the user has switched off are missing there, and those that the user has added are left out, as in other apps.
After a break mpv connects again, for 11 seconds; it holds 64 MB of the film ahead and 16 MB behind (mpv-android: 64 and 64).

`app/test/android/links_test.dart` opens links with the libraries of the APK without a phone: in QEMU, with the system's libraries from an [image of Android for its emulator](https://developer.android.com/studio/run/managing-avds) for arm64
(`system.img` in it, unpacked with 7-Zip: `/system/lib64`, `/system/bin/linker64`, `/system/etc/security` and the parts in `/system/apex`, each to `/apex/<name>`; plus an `/system/etc/hosts` with `localhost`). `test/android/native/mpv_main.c`, linked
with `libmpv_host.so`, is the program; `KIT_MPV_PROGRAM` is a script that starts it:

```
exec qemu-aarch64-static -L <image> -E ANDROID_DNS_MODE=local -E LD_LIBRARY_PATH=<libraries of the APK>:/apex/com.android.{art,i18n,os.statsd,neuralnetworks,media}/lib64 mpv_main "$@"    # one path for each
```

### Browser

A film that plays goes on in a small window when the user goes to the home screen (`SmallWindow.kt`, picture in picture that Android enters by itself), in the player and in the browser, where our picture fills the window and the page keeps its
size behind it. The settings have a switch for it. Android asks nobody at that moment, so it is told whenever something begins or ends to play.

Browsers on Android take no extension of ours, so "Browser" in the bar is one with new frames in the videos of web sites: the code of the browser extension (`web/webview`, [web/README.md](../web/README.md)) in Android's WebView. It has
tabs, incognito tabs, bookmarks, history, search suggestions, downloads, the page for computers, icons on the home screen, and a first page with sites (`web/webview/sites`).

| | |
|---|---|
| `ui/browser` | the interface; history, bookmarks, downloads and tabs are pages of Flutter, never web pages, so no site can read them |
| `state/browsing.dart` | the tabs, and what the user wants of each site |
| `state/web_library.dart` | what is kept, in `browser.json` |
| `android/web_look_ups.dart` | what the app itself asks: suggestions of Bing, and the signs of the sites on the first page |
| `WebPages.kt`, `WebTab.kt` | all pages, of which one is seen, and the page of a tab |
| `PageLink.kt` | the way between a page and the app |
| `WebFilm.kt`, `FilmPlayer.kt`, `MpvClient.kt` | the video of a page in our own player: the view with its surface, how it keeps step with the page (tested without a phone), and mpv through `native/mpv_client.c` |
| `FilmParts.kt`, `FilmClock.kt` | the pieces of a stream, and the two clocks |
| `Incognito.kt`, `WebFiles.kt`, `WebShortcuts.kt` | the profile of incognito tabs, downloads by Android's own DownloadManager, icons on the home screen |

- **The page lies in the window, as the film does**, and Flutter leaves a hole there: a view inside of Flutter's would be drawn by Flutter once more, or wait for it with every picture. For the fingers it is above Flutter's view, but while a menu, a dialog or another page of ours is open (`WebPages.cover`).
- **Pages cannot reach our code.** Scripts and the way to the app are in a JavaScript world of their own (`addJavaScriptOnEvent`, `addWebMessageListener`; feature `JS_INJECTION_IN_FRAME_AND_WORLD`). An older WebView shows the page without new
  frames, and the app says so.
- **The video of a page is shown by our own player wherever that is possible**, below the WebView, which gets a transparent hole there (`web/webview/native`). The page's <video> goes on unseen: it has the sound, the time, the browser's own controls and the
  words of a <track>. The player follows its clock with small changes of speed. While the page scrolls, jumps or changes its size, and whenever the player fails, the hole closes and the page's own picture is there. mpv loads the same address, with the
  referrer, name and cookies of the browser; from a stream (Media Source Extensions) it gets the pictures that the page hands to its own player, fragmented MP4 or WebM, as they come: `fragments.js` and `clusters.js`
  make small fragments of their own of them, which begin at every key frame, as live pages cut theirs anywhere. mpv decodes from the key frame to where the page is (`players/mpv/patches/0007`).
- **WebGPU in the page makes the frames where the player cannot**: videos in a frame of another page, `http:` and `data:` addresses, streams that a worker of the page makes, mirrored or turned ones, those that mpv cannot open, that show nothing within 5 s or fall
  behind twice in that time. An address that does not answer or whose connection breaks is asked once more.
  Nobody has to choose. Before the first new frames the browser holds the clock of the GPU at 700 MHz for the process of the app, see "Power".
- The player has the levels of RIFE Kit's speed test, WebGPU times itself. A tab that is not seen has no player: it stops its video and gives the memory back. Opening the browser ends a speed test and pauses the film of the player.
- **What a page can get from it, if its process were taken over:** the engine, the model, preset, language and monitor, and that our player opens an `https:` address. It can change nothing but the times that the engine keeps of itself.
- **The rules of the page (CSP) hold for our scripts too**, other than in an extension. So each script is one file that the app runs, model and `plan.wasm` come as messages, and the worker is started from its text; where a page forbids that, the page
  itself draws. A page that forbids WebAssembly gets no new frames.
- **Page for computers**: some sites lead people with a phone to their app. `web/webview/sites` says which open as on a computer, and what they wear to fit the window; a button does it for any other site. The browser still says that it is a WebView.
- **The page for computers is 1280 wide** (`web/webview/wide.js`), or most sites would show their narrow layout, some with a smaller video.
- **Four pages stay in memory**; another tab loads its page again when it is chosen, as all do after a start.
- **Incognito tabs** have a WebView profile of their own (feature `MULTI_PROFILE`; without it there are none). It is emptied with the last of them and deleted at the next start. They come into no list, what is typed there is sent nowhere before it is
  a search, and what is chosen for a site there is forgotten.
- What is typed goes to Bing for suggestions, where it is searched for too; addresses do not.
- A page opens a new tab only after a touch. A file is loaded after a yes.
- `JavaScriptReplyProxy.executeJavaScript` needs a receiver: WebView 159 calls it also when it is null, and the app falls (`PageLinkTest.kt`).
- https only; no file access, no camera, no microphone. The WebView's statistics for Google are off, and sites are not told the name of the app where the WebView allows that.
- Google refuses its login in a WebView ([its rule](https://developers.google.com/identity/protocols/oauth2/policies)), so YouTube works without an account only.
- Films with copy protection stay as they are.
- The debug build opens an address by `am start -n com.playeriv65.rife_kit/.MainActivity -a com.playeriv65.rife_kit.SITE -d <address>`, as an icon on the home screen does; its pages have a debugger then.

## Power

A player has 41.7 ms per source frame of a film, so the GPU need not run at 1200 MHz. But Qualcomm's Vulkan driver asks for the highest clock whenever it computes (seen in the kernel's trace events), and
Android's performance hints do not change that: a session with a target of 31 ms that prefers efficiency took 3.66 W, without it 3.64 W. What works is a profile that a process may register with the kernel
driver, without root, and a way to keep the Vulkan driver from asking: `rife_options.gpu_megahertz`, next section.

### The clock

What `Vulkan::ask_for_clock` (`src/engine/vulkan/android.cpp`) does, once for each engine, and why. Read in the kernel driver that OnePlus publishes for this phone
([graphics-kernel](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8850/tree/oneplus/sm8850_b_16.0.0_oneplus_15/vendor/qcom/opensource/graphics-kernel)) and tried on it on 2026-12-28 and 29:

- **A limit for the process** (`KGSL_PROP_DCVS_PROFILE`, 700 MHz gives 646). `adreno_set_dcvs_profile` takes one per process, and `EINVAL` answers every later request. While the GPU sleeps it answers 0 and forgets it, so the engine asks
  when the GPU has just worked.
- **The limit is dropped as soon as another program uses the GPU**, and stays dropped after that program has ended, until the GPU has slept for about 80 ms. During a film it never does, so the film ran at 1200 MHz to its end. Half a second of work by
  a second process did it in 14 of 15 films, opening the notifications in some. The app cannot ask again (`EINVAL`), and a new context of the app does not bring the limit back.
- **The Vulkan driver asks for the highest clock** with every submission in which a kernel runs (`KGSL_PROP_PWR_CONSTRAINT`), whatever the queue, its priority, the size of the work or the kind of command buffer. It stops for good
  when the queue has drawn once: a render pass with an attachment that it clears; an empty one, a copy or a blit does not count. So the engine draws 16 x 16 pixels at the start, in the queue that can do both.
- **Then it asks for its own clock**: `KGSL_PROP_PWR_CONSTRAINT` takes a share of the highest clock in percent, as the lowest one for a context. 58% gives 726 MHz where the limit does not hold. Without this the clock falls to 380 MHz between frames,
  and a new frame takes 19 ms instead of 14. After another program the clock comes back by itself in 1 to 3 s
  when the work comes every 17 to 36 ms, as in a film; with one piece of 8 ms every 40 or 50 ms it stayed at 967 MHz or above in the shell, and why is not known.
- GPUs whose clock the kernel sets, not the GPU's own controller, take no percentage. There the engine leaves the driver as it is.
- `VK_QCOM_queue_perf_hint` is made for this; the driver of this phone (0842.21) does not have it.

`bench/clock` checks it with a second process: before this 14 ms per new frame became 6.4 after the other program and stayed there. The clock can be read without root: `kgsl_buslevel` and `kgsl_pwrlevel` in `/sys/kernel/tracing/events/kgsl` carry the
level, 0 for 1200 MHz, 5 for 726 and 6 for 646.

In RIFE Kit on 2026-12-29, 1080p from 24 to 60 with 720 lines and block 4 on GPU and DSP, a second program working for half a second at the start of each film. The first two rows: 12 films of 9 s, ms per source frame from the player's report, which
came for 8 and 10 of them (P95 and P99: the mean of the reports). Watts: films of 40 to 50 s at a fixed brightness, disturbed in
the same way or by the notifications; before, the three of six in which that took effect; after, all six:

| | films at 1200 MHz | GPU busy | ms per source frame, of 41.7: mean, P95, P99, max | late | W, whole phone |
|---|---:|---:|---|---:|---|
| limit alone | 12 of 12 | 20% | 11.0, 23.2, 33.0, 43 | 1 of 1925 | 3.24 (3.19 to 3.32, three films) |
| as it is now | 0 of 12 | 33% | 14.1, 22.8, 33.3, 51 | 3 of 2407 | 2.53 (2.38 to 2.99, six films) |

Without a disturbance the limit alone holds too, at 2.4 and 2.7 W. Ten minutes of playback: battery 30.9 to 31.3 C, glass 32 C, no sample above 726 MHz, distances between the pictures in the first and the last two minutes the same (mean 16.7, P95 and
P99 16.6, max 33 ms).

RIFE Kit's browser takes the limit for the process with 700 MHz as the lowest and the highest clock (`WebPages.hold`), because WebGPU is late when a page draws and the clock falls. Another program ends that too, until the GPU has slept. If the app's
player has shown a film before, its limit without a lowest clock stays.

### Measured

The whole phone, on its battery, with a film of 24 frames per second from its decoder, shown at 60 Hz (`bench/screen`, 2026-12-23); 40 s, two passes in opposite order; screen at 96 nits, a dark film; GPU and DSP together. `bench/screen`
hands the new frames to the display without drawing them; a player takes more, see below. No frame of 1920 was late in any row:

| level | GPU at most | ms per source frame, of 41.7: mean, P90, P95, P99, max | W, whole phone |
|---|---:|---|---:|
| 1080p as it is | | | 0.6 |
| 1080p, 720 lines, block 4 | 1200 MHz | 10.8, 11.2, 11.3, 12.0, 19 | 2.8 |
| | 700 MHz | 17.9, 18.4, 18.5, 18.9, 21 | **2.1** |
| 1080p, all lines, block 4 | 1200 MHz | 16.8, 17.1, 17.3, 17.9, 23 | 4.2 |
| | 700 MHz | 29.9, 30.6, 30.7, 31.3, 35 | **3.0** |
| 4K as it is | | | 0.6 |
| 4K, 1080 lines, block 3, output with the 1272 lines of the screen | 1200 MHz | 11.1, 11.4, 11.6, 12.0, 20 | 3.3 |
| | 700 MHz | 18.3, 18.6, 18.8, 19.2, 22 | **2.3** |
| 4K, 1080 lines, block 4, output with 1272 lines | 1200 MHz | 19.1, 19.4, 19.5, 20.0, 23 | 5.0 |
| | 700 MHz | 32.3, 35.0, 35.1, 35.5, 39 | **3.5** |

In a player (mpvEx with `players/mpv`'s filter, which also draws the picture with the GPU), 12 minutes each at the best level of then (4K: 1080 lines, block 3), one behind the other, without a pause to cool:

| | GPU at most | ms per source frame, of 41.7: mean, P90, P95, P99, max | late | W, whole phone | glass at the end |
|---|---:|---|---:|---:|---:|
| 1080p (1920 x 800) | 700 MHz | 25.7, 27.2, 27.8, 30.2, 35 | 0 of 16835 | 2.9 | 32 C |
| 4K, output with 1272 lines | 700 MHz | 33.5, 37.4, 38.3, 39.9, 52 | 48 of 17078 | 3.9 | 36 C |
| 1080p (1920 x 800) | 1200 MHz | 14.6, 15.5, 16.0, 18.0, 24 | 0 of 16835 | 4.1 | 39 C |

The film alone takes 0.9 W there. The 4K row is the best level itself, not a lower one that the player had gone down to: at 700 MHz it needs four fifths of the time. Its 48 late frames were not seen, because the filter
keeps some frames ahead: the screen dropped none.

Below 700 MHz little is left to save (500 MHz: 0 to 0.1 W). What the screen can add: all white it takes the phone to 0.7 W at 96 nits and to 1.6 W at 465 nits.

GPU alone, black screen, 1080p, 720 lines, block 4, a run of the network for every output: 4.6 W, 22.3 ms per source frame at 1200 MHz; at 700 MHz 344 of 1920 frames were late. With the DSP: 3.0 W, 12.6 ms and 2.3 W,
21.1 ms.

Tried without gain: sleeping instead of waiting for the DSP with a stopped core takes 0.1 s of CPU time per second instead of 0.2 to 0.3, but no less power, and P99 gets 2 ms longer.

### RIFE Kit with the DSP

A film with sound (Tears of Steel, 24 frames per second, cut to 16:9) in the app itself on 2026-12-29, 50 s per row, the level set by hand; the GPU was seen at 646 MHz at the beginning and the end of every row. ms per source frame, of
which there are 41.7; W of the whole phone on its battery, by the current that it reports:

| film, level | | mean | P90 | P95 | P99 | max | late | GPU busy | W |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 1080p, 720/4, to 60, two rows each | GPU alone | 23.1 | 25.8 | 26.4 | 28.5 | 47.8 | 4 of 2401 | 52% | 2.55 |
| | GPU and DSP | **14.4** | 16.4 | 16.9 | 20.4 | 27.7 | 0 of 2400 | 35% | 2.34 |
| 4K, 1080/3, to 60 | GPU alone | 27.1 | 31.3 | 32.4 | 36.6 | 46.3 | 5 of 1202 | 63% | 3.23 |
| | GPU and DSP | **20.6** | 23.4 | 24.1 | 26.4 | 34.1 | 0 of 1200 | 50% | 2.91 |
| 1080p, 720/3, to 120 | GPU alone | 24.9 | 26.4 | 27.1 | 29.3 | 45.3 | 5 of 1201 | 53% | 2.80 |
| | GPU and DSP | **19.8** | 20.9 | 21.4 | 25.6 | 27.6 | 0 of 1202 | 40% | 2.85 |
| 4K, 1080/3, to 120 | GPU alone | 31.3 | 32.8 | 34.6 | 38.7 | 65.4 | 8 of 1202 | 69% | 3.85 |
| | GPU and DSP | **27.8** | 30.3 | 30.9 | 34.0 | 41.5 | 0 of 1200 | 61% | 3.65 |

- On the screen both look alike at 60: 1% of the distances between two pictures are longer than one refresh with the DSP and without it, as the filter keeps some frames ahead. 120 needed a changed build: the app asks the screen for 60 Hz
  and offers no 120 on phones, and the screen went on at 60 Hz.
- The DSP computes the levels that the presets take. A level named by hand beside them, such as all lines of a 1080p film (`all/4`), runs on the GPU alone: 30 ms, P99 38, 8 of 1201 late.
- The process on the DSP was ended in the middle of a film: 0.7 s without new frames when the kernels for the GPU alone were cached, 5.7 s when they were not. The film played on, and the next one used the DSP again.

### What the app adds to the engine

One film (1080p, 24 frames per second, sound at volume 0), the same 120 s of it, 720/4 on GPU and DSP to 60 per second, fixed brightness, clock at 726 MHz or below, no charger, 2026-12-29. Two rows each, in turns, 0.01 to 0.07 W apart. W of the whole phone,
from the battery's current, scaled to its charge counter. ms per source frame, of 41.7; no frame was late:

| | without new frames | with | difference | ms: mean, P95, P99, max | GPU alone: difference |
|---|---:|---:|---:|---|---:|
| engine alone, frames in memory, black screen (`bench --play`) | 0.48 | 1.46 | **0.98** | 9.6, 11.0, 12.1, 12 | 1.18 |
| decoder, engine and display (`bench/screen`) | 0.56 | 1.87 | **1.31** | 12.0, 13.1, 14.2, 38 | |
| RIFE Kit's player | 0.76 | 2.20 | **1.44** | 13.8, 16.6, 18.7, 31 | 1.71 |
| RIFE Kit's browser, a page on the phone, full screen | 0.75 | 2.32 | **1.57** | 14.5, 17.5, 19.6, 32 | |

So the player takes 0.46 W more for new frames than the engine alone:

- 0.13 W: 60 pictures per second on the display instead of 24. The decoder's buffers shown again (`bench/screen --again`), no work for the GPU.
- 0.20 W: frames in and out of buffers of the system, which `bench/screen` has too. Copies in place of the new frames take 0.42 W by themselves, though the GPU works for less than a tenth of the time.
- 0.13 W: what the player does beyond that. The GPU is busy a third of the time, not a sixth: mpv draws every picture once more. The display composes everything itself (no frame by the system's GPU), and Flutter draws once a second.

The browser takes 0.14 W more than the player: the page's own video goes on unseen, so two decoders run, with 0.25 s more of CPU time per second.
The screen ran at 90 Hz in these rows; at 60 Hz the player took the same in 20 s each (0.76 and 2.21 W).

Since then mpv draws a film with its own pixels, or as large as on a screen of 1920 x 1080 if it is smaller, and the display scales that to the 1272 lines of the screen (`FilmSurface.kt`), in the player and in the browser: 1.96 instead of 2.13 W, GPU busy 12 instead of 15%, no late frame (1080p, 720/4, 30 s each, A B A B, the same day). A 4K film is still drawn with all lines of the screen.

## An Adreno without matrix instructions

Adreno 732 (Snapdragon 7+ Gen 3), driver 762.36, measured on a Xiaomi Pad 7 on 2026-12-23. It has no `VK_KHR_cooperative_matrix`, so `plain.slang` computes the
convolutions of blocks 0 to 3, `planes.slang` the others. The numbers here are of the kernels before `plain.slang` was written anew; nobody has run the new ones on this GPU. An Adreno 840 without its matrix
instructions went from 12.5 to 5.5 ms at 720 lines and block 3.

- The kernels with more than 8 KB of filter in a uniform buffer wrote nothing there, without an error: the ResConvs of block 4, whose picture was wrong (34.5 dB), and with fp32 filters also the
  encoder's. So these layers take launches of 8 or 16 output channels, as with matrix instructions. A small kernel that reads 16 KB computes rightly, so the size alone is not the cause.
- Two things that an Adreno 840 computes wrongly and NVIDIA, AMD and lavapipe rightly: arguments (push constants) indexed with a number that differs between the lanes of a wave, which Vulkan does not allow;
  and an array in group memory whose length is computed from specialization constants, for which the driver reserves too little. Its length has to be a constant of its own.
- **fp16 is the slow arithmetic**: `fma` on fp16 reaches 0.31 TFLOPS, on fp32 1.45. An Adreno 840 has it the other way round, 7.2 and 3.7. The ResConvs run at 0.24 TFLOPS and the encoder at 0.23, close to
  that limit.

What was tried for the ResConvs, 1080p with 480 lines, block 3, ms per new frame with all pictures right (64.7 to 65.1 dB). "4 x 1": a lane computes 4 output channels of 1 pixel; maps and filters are read
16 bytes at a time:

| maps, filters | lane | block 0 | block 1 | block 2 | block 3 | whole frame |
|---|---|---:|---:|---:|---:|---:|
| before: buffers, 8 bytes at a time | 4 to 32 x 1 | 2.5 | 2.6 | 5.2 | 5.1 | 28.7 |
| buffers | 4 x 1 | 1.98 | 2.02 | 3.84 | 6.12 | 26.7 |
| | 8 x 1 | 4.03 | 3.13 | 3.97 | 6.50 | 30.4 |
| | 8 x 2 | 3.75 | 2.87 | 3.09 | 4.52 | 26.5 |
| | 4 x 4 | 2.48 | 2.18 | 2.68 | 4.07 | 25.6 |
| | 8 x 4 | 5.58 | 3.59 | 3.45 | 4.96 | 31.3 |
| | 16 x 4 | 9.53 | 6.41 | 4.79 | 7.85 | 43.0 |
| maps as an image, filters in a buffer | 8 x 2 | 3.39 | 2.80 | 3.10 | 4.96 | 26.5 |
| | 4 x 4 | 2.26 | 2.02 | 2.61 | 3.95 | 25.2 |
| | 8 x 4 | 5.15 | 3.31 | 3.53 | 4.83 | 30.4 |
| both as images | 8 x 4 | 6.95 | 4.50 | 4.74 | 6.79 | 39.2 |
| buffers, 8 bytes at a time | 8 x 2 | 3.63 | 2.72 | 2.96 | 4.34 | 26.6 |
| filters in constant registers, a layer in many launches | 8 x 1 | 37.4 | 21.5 | 10.9 | 9.0 | 96.7 |

The engine has 8 x 4 from buffers now, with the sums split over several lanes, which none of these had. Next: multiply and add apart instead of `fma`, which may be what the driver has to imitate in fp16, and sums in fp32. On an Adreno 840 without its matrix instructions
the first changes nothing, and the second takes 5% longer.

## Phones and tablets of a device farm

`bench/lab` on 2026-12-28 and 29, 1080p with 8 bits, the plain kernels. Pictures against PyTorch: every level right (64 dB and more, a wrong one is below 55). Times in ms per new frame, from the submission to the end of the wait for the
GPU, mean / P99. "Before": maps and filters in buffers, waves as the driver likes. 24 to 60 frames per second leave 20.8 ms for a new frame:

| device | GPU, driver | | 720/4 | 720/3 | 360/3 |
|---|---|---|---:|---:|---:|
| Galaxy Tab S10+ (MT6989) | Mali-G720-Immortalis MC12, r44p1 | before | 278.3 / 288.3 | 168.4 / 172.4 | 48.9 / 50.5 |
| | | now | 13.7 / 15.1 | 9.3 / 10.5 | 5.7 / 6.4 |
| Lenovo Tab P12 (MT6877) | Mali-G68 MC4, r49p1 | before | 1310.5 / 1332.2 | 611.8 / 612.9 | 196.8 / 205.0 |
| | | now | 89.7 / 91.6 | 56.3 / 57.5 | 26.7 / 27.4 |
| Galaxy A15 5G | Mali-G57 MC2, r38p1 | before | 2444.5 / 2448.9 | 1458.1 / 1461.0 | 413.1 / 414.1 |
| | | the search | 402.5 / 405.6 | | 69.0 / 70.1 |
| Pixel 10 (Tensor G5) | PowerVR DXT-48-1536, 25.1@6794074 | before | 72.0 / 76.3 | 43.9 / 46.0 | 20.5 / 22.6 |
| | | now | 57.5 / 60.5 | 39.3 / 41.4 | 18.6 / 21.1 |
| Galaxy S24 (Exynos 2400) | Xclipse 940, 24.0.545 | before | 516.3 / 534.0 | 458.2 / 469.4 | 131.0 / 132.8 |

- **Mali: maps and filters through the texture unit** ("Without a matrix unit" in docs/vulkan.md). On the G68 large maps as images with filters in uniform buffers, as on Adreno, take 219.5 ms at 720/4 instead of 89.7. The A15 ran the kernels
  that a search of 20 minutes found; those of the engine have been changed after that run.
- **PowerVR: large maps as images**, filters in uniform buffers, as on Adreno (timed with `bench --as registers`).
- **Xclipse: waves of 32.** The driver computes in waves of 64 lanes unless it is asked for others. With 32 the GPU takes 213 instead of 516 ms at 720/4 and 150 instead of 458 at 720/3 (`bench --as lanes=32`), and the engine asks for them now.
  Images make no difference there. The WebView has no WebGPU adapter.
- **Under permanent load** the Tab S10+ at 720/4 takes 14.6 / 16.3 ms in the first minute and 16.0 / 17.3 in the seventh, from 21 C on; the Tab P12 keeps its times.
- **How far from the limit.** For 256 multiply-adds a lane loads 12 texels of 16 bytes. `probe` gets 41 billion of those per second on the G720, which is 870 billion multiply-adds: its large layers reach 700 to 900, the small ones of
  blocks 0 to 2 160 to 370, and all 7.1 billion of a frame at 720/4 would take 8.1 of the 13.7 ms. The G68 has 110 billion multiply-adds per second in `probe`; its layers reach 45 to 65, and at 360/3 the network
  alone needs 9.3 of the 26.7 ms. A search of 10 minutes for every layer makes whole frames 3 to 4% faster on both, so the engine does not search.
- Mali, r44p1: no memory is both coherent and cached. And the driver refused `plain.slang` as long as a function in it got an array and changed it; Arm's offline compiler (2026.5) crashed at the same kernels for the G57, G68, G77 and G78.
  It takes a kernel as SPIR-V with its constants (`malioc --vulkan --compute --spirv -c Mali-G68 -S 0=2 ...`), so kernels can be tried for every Mali without one.
- PowerVR: after `bench --tune` the driver crashed whenever it read its own cache of compiled kernels; the engine drops the file after such a start. Its time stamps belong to whole submissions, so times of single kernels mean nothing there.
  A video with rows of 1916 pixels is refused ("whole groups of four texels per row"): not solved.
