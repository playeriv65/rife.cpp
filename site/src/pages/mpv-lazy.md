---
layout: ../Text.astro
title: 给 mpv 懒人包（mpv-lazy）装上 RIFE 实时补帧
description: MPV lazy 懒人包 20260510 安装 RIFE 实时补帧的步骤：下载、复制到两个文件夹、加一行快捷键。基于 Vulkan，支持核显。
---

# 给 mpv 懒人包（mpv‑lazy）装上 RIFE 实时补帧

适用于 [mpv-lazy 20260510](https://github.com/hooke007/mpv_PlayKit/releases/tag/20260510)。补帧插件来自开源引擎 [rife.cpp](https://github.com/playeriv65/rife.cpp)，基于 Vulkan，支持核显。

在 Radeon 780M 核显上，1080p 补一帧（含解码）需要 5.0 ms：`balanced` 档，RIFE 4.25 lite enhanced 模型。懒人包自带的 `MEMC_RIFE_DML`（RIFE 4.6）为 165.5 ms，相差 33 倍。

## 安装

用名称里不带 noVS 的懒人包，解压后得到 `mpv-lazy` 文件夹。GPU 驱动更新到较新的版本。

1. 下载 [rife.cpp 最新版本](https://github.com/playeriv65/rife.cpp/releases/latest)里的 `rife.cpp-<版本>-mpv-windows-x64.zip`，解压。
2. 把其中的 `rifecpp.dll` 和 `models` 文件夹放进 `mpv-lazy/vs-plugins/`。那里已经有 `models` 文件夹，合并即可。
3. 把其中的 `mpv-lazy/MEMC_RIFE_VK.vpy` 放进 `mpv-lazy/portable_config/vs/`。
4. 用记事本打开 `mpv-lazy/portable_config/input_uosc.conf`，加一行：

```
*  vf set vapoursynth="~~/vs/MEMC_RIFE_VK.vpy"  #! VF 滤镜 > 预设 补帧 RIFE_Vulkan
```

[RIFE Kit](https://github.com/playeriv65/rife-kit)（[测试版可下载](https://github.com/playeriv65/rife-kit/releases)）的“工具 > 接入播放器”会自动装好，也能还原。

## 使用

重新打开 mpv 播放视频，按 `*`（Shift+8），或在右键菜单选“VF 滤镜 > 预设 补帧 RIFE_Vulkan”。

按 `I`（Shift+i）显示统计信息：`Frame Rate` 一行里标着 `(estimated)` 的是补帧后的帧率，开启几秒后应高于片源帧率（60 Hz 屏幕上 24 帧片源约为 60）。没有变化时按 `` ` `` 打开控制台看报错。

档位、输出帧率等在 `MEMC_RIFE_VK.vpy` 开头的用户选项里改。

## 关闭和卸载

按 `~`（菜单“VF 滤镜 > 清空”）关闭。卸载：删掉第 4 步加的那行、`vs-plugins/rifecpp.dll`、`vs-plugins/models/` 里的 `.gguf` 文件和 `portable_config/vs/MEMC_RIFE_VK.vpy`。

## 播放时换档和看状态

用 `rife.lua` 代替第 4 步：把下载的压缩包里的 `mpv-lazy/rife.lua` 放进 `portable_config/scripts/`，播放时自动开启补帧，按键写在 `input_uosc.conf`：

```
TAB  script-binding rife/switch  #! VF 滤镜 > 开/关 RIFE 补帧
Shift+TAB  script-binding rife/status  #! VF 滤镜 > RIFE 状态文字
F6  script-binding rife/rate  #! VF 滤镜 > RIFE 补到 60 / 120 帧
F7  script-message-to rife level smooth  # 还有 balanced、quality，或指定一档：720-5、full-5
```

`rife.lua` 开着时会停用其它补帧脚本。选项写在 `portable_config/script-opts/rife.conf`，见脚本开头。
