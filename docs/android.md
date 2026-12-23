# Android

Build: `bench/README.md`; with the DSP of a Snapdragon: `docs/hexagon.md`. Measured on the OnePlus 15 (SM8850, Adreno 840, Android 16) on 2026-12-22.

## Frames in buffers of the system

`rife_frame.buffer` takes the `AHardwareBuffer` that a video decoder has filled, `rife_output.buffer` one to show or to draw from. No copy passes through the CPU. `src/engine/vulkan/android.cpp`.

- **In**: any 4:2:0 format that the GPU can sample, 8 or 10 bits, the decoder's own compressed ones too; matrix and range come with it. A buffer that is larger than the video (`rife_video`) is scaled down
  to it. That is how a 4K film should play on a phone: its screen has 1272 lines, so frames of 2160 lines cost 1.9 W more and nobody sees them.
- **Out**: `R8G8B8A8_UNORM`, or `R10G10B10A2_UNORM` for more than 8 bits, with the usage `GPU_DATA_BUFFER`. This phone gives nothing with two planes that a kernel can write to. If width and height are
  exchanged, the frame is turned by 90 degrees clockwise: held sideways, the screen can show it as it is. If it is not, the display controller cannot turn it and the system draws every picture with the GPU:
  0.2 W more, and the GPU's clock goes up.
- Checked with frames of a 1080p and a 4K film on all levels, turned or not: against the way through the CPU, converted to RGB, no value is off by a whole code.

## Power

A player has 41.7 ms per source frame of a film, so the GPU need not run at 1200 MHz. But Qualcomm's Vulkan driver asks for the highest clock whenever it computes (seen in the kernel's trace events), and
Android's performance hints do not change that: a session with a target of 31 ms that prefers efficiency took 3.66 W, without it 3.64 W. What works is a profile that a process may register with the kernel
driver, without root: `rife_options.gpu_megahertz`. A process can do it once.

The whole phone, on its battery, with a film of 24 frames per second from its decoder, shown at 60 Hz (`bench/screen`); 40 s, two passes in opposite order; screen at 96 nits, a dark film:

| | GPU at most | ms per source frame, of 41.7: mean, P99 | W |
|---|---:|---:|---:|
| 1080p as it is | | | 0.5 |
| 1080p, second best level | 1200 MHz | 14.2, 15.5 | 3.6 |
| | 700 MHz | 24.2, 25.5 | **2.6** |
| | 500 MHz | 25.5, 26.6 | 2.6 |
| 1080p, best level | 900 MHz | 26.9, 28.1 | 3.9 |
| 4K as it is | | | 0.7 |
| 4K, best level for playback, output with 2160 lines | 1200 MHz | 21.5, 23.8 | 5.8 |
| the same, output with the 1272 lines of the screen | 1200 MHz | 15.7, 17.2 | 3.9 |
| | 700 MHz | 26.2, 28.3 | **2.8** |
| | 500 MHz | 26.9, 28.8 | 2.7 |
| the same with block 4 | 900 MHz | 33.9, 36.4 | 4.6 |

No source frame was late in any of these cases (1920 each).
With the screen at 465 nits the same film took 0.6 W as it is, 2.7 W on the second best level (700 MHz), 4.1 W on the best one (900 MHz), and in 4K 2.8 W and 4.7 W.
@WHITE@

GPU alone, black screen, 1080p, 720 lines, block 4: 4.6 W, 22.3 ms at 1200 MHz; at 700 MHz it falls behind. With the DSP: 3.0 W, 12.6 ms; 2.3 W, 21.1 ms.

Tried without gain: sleeping instead of waiting for the DSP with a stopped core takes 0.1 s of CPU time per second instead of 0.2 to 0.3, but no less power, and P99 gets 2 ms longer.
