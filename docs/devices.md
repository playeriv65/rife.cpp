# Devices

Where rife.cpp has computed pictures. On phones, “Vulkan” means the GPU alone. “GPU and NPU” means the two working together. The date is the last run. If the last known version is from an earlier run, its date follows it. A dash means no version was recorded. Extra power is what interpolation alone adds at the pace of a player. For speed and how the power was measured see [Numbers](numbers.md).

| kind | chip (device) | system | what works | version or commit | date | extra power, 1080p from 24 to 60 | limits |
|---|---|---|---|---|---|---:|---|
| NVIDIA | RTX PRO 6000 Blackwell Server Edition | Linux | Vulkan, CUDA | 42eebae | 2026-12-30 | | |
| NVIDIA | GeForce RTX 3070 Ti Laptop | Windows 11 | Vulkan, CUDA | 0.2.4 (not released) | 2027-01-02 | | |
| NVIDIA | Quadro RTX 6000 | Linux | Vulkan, CUDA | 0.2.3 | 2026-12-30 | 8.5 W | |
| NVIDIA | Quadro RTX 6000 | Linux (Wine 11.23) | Vulkan | — | 2026-12-30 | | |
| NVIDIA | Quadro RTX 6000 | Linux | WebGPU | — | 2026-12-28 | | |
| NVIDIA | L40S | Linux | Vulkan, CUDA | 0.2.4 (not released) | 2026-12-31 | | |
| NVIDIA | A40 | Linux | Vulkan, CUDA | 0.2.4 (not released) | 2026-12-31 | | |
| NVIDIA | H100 | Linux | Vulkan | 2912412 | 2026-12-24 | | |
| NVIDIA | A100 (SXM4, 40 GB) | Linux | Vulkan | f346973 | 2026-12-23 | | |
| NVIDIA | Tesla V100 (PCIe, 32 GB) | Linux | Vulkan | c7db151 (2026-12-28) | 2026-12-30 | | |
| AMD | Radeon 780M (Ryzen 7 8845HS laptop) | Windows 11 | Vulkan | 0.2.3 | 2026-12-31 | | |
| AMD | Radeon 780M (Ryzen 7 8845HS laptop) | Windows 11 | WebGPU | — | 2026-12-28 | | |
| Snapdragon | 8 Elite Gen 5 (OnePlus 15) | Android 16 | Vulkan | 0.2.4 (not released) | 2027-01-01 | | |
| Snapdragon | 8 Elite Gen 5 (OnePlus 15) | Android 16 | GPU and NPU | 0.2.3 | 2026-12-30 | | |
| Snapdragon | 8 Elite Gen 5 (OnePlus 15) | Android 16 | processor | 0.2.4 (not released) | 2026-12-31 | | |
| Snapdragon | 8 Elite Gen 5 (OnePlus 15) | Android 16 | WebGPU in Chrome and WebView | — | 2026-12-28 | | Drawing the frames delayed playback. |
| Snapdragon | 8 Gen 3 for Galaxy (Galaxy S24 Ultra) | Android 16 | Vulkan, GPU and NPU | 0.2.4 (not released) | 2027-01-01 | | |
| Snapdragon | 8 Gen 2 for Galaxy (Galaxy S23 Ultra) | Android 15 | Vulkan, GPU and NPU | 0.2.4 (not released) | 2027-01-01 | | |
| Snapdragon | 8 Gen 1 (Galaxy S22 Ultra) | Android 14 | Vulkan, GPU and NPU | 0.2.4 (not released) | 2027-01-01 | | |
| Snapdragon | 888 (Galaxy Z Flip3) | Android 15 | Vulkan, GPU and NPU | 0.2.4 (not released) | 2027-01-01 | | The GPU and NPU do not share memory. |
| Snapdragon | 865 (Galaxy S20 FE) | Android 13 | Vulkan, 32-bit | 0.2.4 (not released) | 2027-01-01 | | The self-check refuses the 16-bit kernels. The 32-bit kernels give the right picture. |
| Snapdragon | 845 (Pixel 3) | Android 9 | processor only | 0.2.4 (not released) | 2027-01-01 | | The Vulkan driver lacks 16-bit storage. |
| Dimensity | 9300+ (Galaxy Tab S10+) | Android 16 | Vulkan | 0.2.1 (2026-12-28) | 2026-12-29 | | |
| Dimensity | 7050 (Lenovo Tab P12) | Android 15 | Vulkan | 0.2.1 | 2026-12-29 | | |
| Dimensity | 6100+ (Galaxy A15 5G) | Android 16 | Vulkan | — | 2026-12-29 | | |
| Exynos | 2400 (Galaxy S24) | Android 15 | Vulkan | 0.2.4 (not released) | 2027-01-01 | | |
| Tensor | G5 (Pixel 10) | Android 16 | Vulkan | — | 2026-12-28 | | The driver gives a row pitch the engine refuses at 1916 × 800. |
| Processors | Ryzen 7 8845HS (laptop) | Windows 11 | processor | — | 2026-12-27 | | |
| Processors | Xeon Gold 5218 | Linux | processor | 0.2.3 | 2026-12-30 | | |

## Emulators, CI runners and software Vulkan

| device | system | what works | version or commit | date |
|---|---|---|---|---|
| Apple M1 (GitHub, virtual GPU) | macOS 26 | Metal, Vulkan through MoltenVK | e402bd4 (before 0.2.3) | 2026-12-30 |
| Apple M1 (GitHub) | macOS | Metal, processor under Rosetta | — | 2026-12-29 |
| Apple silicon (CI) | macOS 15 and 26 | Metal, Vulkan | — | 2026-12-31 |
| Apple simulator | iOS 26.2 | Metal | — | 2026-12-28 |
| Apple simulators | iOS, tvOS, visionOS | Swift package | — | 2026-12-31 |
| ARM64 emulator | Android 16 | Vulkan | — | 2026-12-31 |
| ARM64 emulator | Android 8 | processor | 0.2.3 | 2026-12-31 |
| x86-64 emulator | Android 7 | processor | — | 2026-12-31 |
| Hexagon simulator | v73, v75, v79, v81 | DSP tests | — | 2026-12-31 |
| ARM32 (QEMU) | Linux | processor | — | 2026-12-31 |
| ARM64 (GitHub) | Linux | processor, Mesa software Vulkan | — | 2026-12-29 |
| ARM64 (CI) | Windows 11 | Mesa software Vulkan | 0.2.4 (not released) | 2026-12-31 |
| x86-64 | Linux, Windows | Mesa software Vulkan | — | 2026-12-29 |
