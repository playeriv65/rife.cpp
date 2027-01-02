---
layout: ../../Text.astro
title: Real-time RIFE interpolation in MPV lazy (mpv-lazy)
description: 'Add real-time RIFE frame interpolation to MPV lazy (mpv-lazy) 20260510: download, copy into two folders, add one line. Built on Vulkan, runs on integrated graphics.'
---

# Real-time RIFE interpolation in MPV lazy

For [mpv-lazy 20260510](https://github.com/hooke007/mpv_PlayKit/releases/tag/20260510). The plugin is part of the open-source engine [rife.cpp](https://github.com/playeriv65/rife.cpp), built on Vulkan; it runs on integrated graphics.

On a Radeon 780M, one new 1080p frame takes 5.0 ms, decoding included: level `balanced`, model RIFE 4.25 lite enhanced. The pack's own `MEMC_RIFE_DML` (RIFE 4.6) takes 165.5 ms, 33 times as long.

## Install

Use the pack without noVS in its name; unpacked it is the folder `mpv-lazy`. Update the GPU driver to a current version.

1. Download `rife.cpp-<version>-mpv-windows-x64.zip` from the [latest release of rife.cpp](https://github.com/playeriv65/rife.cpp/releases/latest) and unpack it.
2. Put its `rifecpp.dll` and folder `models` into `mpv-lazy/vs-plugins/`. A folder `models` is there already; merge the two.
3. Put its `mpv-lazy/MEMC_RIFE_VK.vpy` into `mpv-lazy/portable_config/vs/`.
4. Open `mpv-lazy/portable_config/input_uosc.conf` in Notepad and add one line:

```
*  vf set vapoursynth="~~/vs/MEMC_RIFE_VK.vpy"  #! VF 滤镜 > 预设 补帧 RIFE_Vulkan
```

[RIFE Kit](https://github.com/playeriv65/rife-kit) ([test version](https://github.com/playeriv65/rife-kit/releases)) does this with one button, 工具 > 接入播放器, and can undo it.

## Use

Start mpv again, play a video and press `*` (Shift+8), or choose “VF 滤镜 > 预设 补帧 RIFE_Vulkan” in the right-click menu.

Press `I` (Shift+i) for the statistics: in the line `Frame Rate`, the number marked `(estimated)` is the rate after interpolation. A few seconds after switching on it is higher than that of the film (about 60 for a 24 fps film on a 60 Hz screen). If nothing changes, press `` ` `` to open the console and read the error.

Level, output rate and more: the user options at the top of `MEMC_RIFE_VK.vpy`.

## Switch off and remove

`~` (menu “VF 滤镜 > 清空”) switches off. To remove: delete the line of step 4, `vs-plugins/rifecpp.dll`, the `.gguf` file in `vs-plugins/models/` and `portable_config/vs/MEMC_RIFE_VK.vpy`.

## Levels and status while playing

Use `rife.lua` in place of step 4: put `mpv-lazy/rife.lua` of the download into `portable_config/scripts/`. Interpolation then starts with every video; the keys go into `input_uosc.conf`:

```
TAB  script-binding rife/switch  #! VF 滤镜 > 开/关 RIFE 补帧
Shift+TAB  script-binding rife/status  #! VF 滤镜 > RIFE 状态文字
F6  script-binding rife/rate  #! VF 滤镜 > RIFE 补到 60 / 120 帧
F7  script-message-to rife level smooth  # also balanced, quality, or one level: 720-5, full-5
```

While `rife.lua` is on, other interpolation scripts are off. Options: `portable_config/script-opts/rife.conf`, see the top of the script.
