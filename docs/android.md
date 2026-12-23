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
- Checked by `bench/buffers.cpp`, and with frames of a 1080p and a 4K film on all levels, turned or not: against the way through the CPU, converted to RGB, no value is off by a whole code.

## In an app

An ordinary app may use both the DSP and the limit for the GPU's clock: tried with `bench` as an app (`bench/app`, target 36, no permission) on 2026-12-22. 1080p, 720 lines, block 4, 24 to 60: 9.5 ms per source
frame, 15.9 at 700 MHz, the same pictures as from the shell. SELinux refuses it the device files of the DSP (`/dev/fastrpc-cdsp`); Qualcomm's library then gets them from a service of the system,
`vendor.qti.hardware.dsp.IDspService`. On a phone without that service, or whose `/vendor/etc/public.libraries.txt` lacks `libcdsprpc.so`, the GPU works alone. The app needs

- `<uses-native-library android:name="libcdsprpc.so" android:required="false" />` in its manifest,
- its libraries unpacked (`extractNativeLibs`), because the DSP's program is read from a file, with `librife_dsp_v81.so` among them.

For players: `rife_compare_on_gpu` tells cuts and repeated pictures from frames in buffers, `rife_pass` puts out a frame as it is in the size and format of the new ones. A decoder has few buffers: give a frame's buffer
back soon and show the copy of `rife_pass`, else the decoder stops when the player is paused.

## Power

A player has 41.7 ms per source frame of a film, so the GPU need not run at 1200 MHz. But Qualcomm's Vulkan driver asks for the highest clock whenever it computes (seen in the kernel's trace events), and
Android's performance hints do not change that: a session with a target of 31 ms that prefers efficiency took 3.66 W, without it 3.64 W. What works is a profile that a process may register with the kernel
driver, without root: `rife_options.gpu_megahertz`. A process can do it once.

The whole phone, on its battery, with a film of 24 frames per second from its decoder, shown at 60 Hz (`bench/screen`); 40 s, two passes in opposite order; screen at 96 nits, a dark film:

| | GPU at most | ms per source frame, of 41.7: mean, P90, P95, P99, max | late, of 1920 | W |
|---|---:|---|---:|---:|
| 1080p as it is | | | | 0.5 |
| 1080p, second best level (720 lines, block 4) | 1200 MHz | 11.1, 11.4, 11.6, 12.2, 21 | 0 | 2.8 |
| | 700 MHz | 18.6, 19.1, 19.2, 19.7, 21 | 0 | **2.1** |
| 1080p, best level (all lines, block 4) | 1200 MHz | 17.1, 17.4, 17.5, 18.2, 33 | 0 | 4.2 |
| | 700 MHz | 30.8, 31.5, 31.6, 32.3, 59 | 4 | **3.0** |
| 4K as it is | | | | 0.7 |
| 4K, best level for playback (1080 lines, block 3), output with 2160 lines | 1200 MHz | 16.8, 17.0, 17.2, 17.8, 32 | 0 | 4.8 |
| the same, output with the 1272 lines of the screen | 1200 MHz | 12.3, 12.6, 12.7, 13.3, 25 | 0 | 3.0 |
| | 700 MHz | 20.3, 20.8, 20.9, 21.3, 38 | 0 | **2.3** |
| 4K, 1080 lines, block 4, output with 1272 lines | 1200 MHz | 19.9, 20.2, 20.4, 20.9, 37 | 0 | 4.8 |
| | 700 MHz | 32.5, 37.0, 37.1, 37.7, 64 | 4 | 3.4 |

Below 700 MHz little is left to save (500 MHz: 0 to 0.1 W). What the screen can add: all white it takes the phone to 0.7 W at 96 nits and to 1.6 W at 465 nits.

GPU alone, black screen, 1080p, 720 lines, block 4, a run of the network for every output: 4.6 W, 22.3 ms at 1200 MHz; at 700 MHz 344 of 1920 frames were late. With the DSP: 3.0 W, 12.6 ms and 2.3 W,
21.1 ms.

Tried without gain: sleeping instead of waiting for the DSP with a stopped core takes 0.1 s of CPU time per second instead of 0.2 to 0.3, but no less power, and P99 gets 2 ms longer.
