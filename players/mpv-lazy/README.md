# MPV lazy 懒人包

给 [mpv-lazy](https://github.com/hooke007/mpv_PlayKit/releases/tag/20260510) 20260510 装上 RIFE 实时补帧。用名称里不带 noVS 的包，解压后得到 `mpv-lazy` 文件夹。GPU 驱动更新到较新的版本。

RIFE Kit（还没有发布下载）的“工具 > 接入播放器”会自动装好，也能还原。手动安装：

1. 下载 rife.cpp [最新版本](https://github.com/playeriv65/rife.cpp/releases/latest)里的 `rife.cpp-<版本>-mpv-windows-x64.zip`，解压。
2. 把其中的 `rifecpp.dll` 和 `models` 文件夹放进 `mpv-lazy/vs-plugins/`。那里已经有 `models` 文件夹，合并即可。
3. 把其中的 `mpv-lazy/MEMC_RIFE_VK.vpy` 放进 `mpv-lazy/portable_config/vs/`。
4. 用记事本打开 `mpv-lazy/portable_config/input_uosc.conf`，加一行：

```
 *                 vf set vapoursynth="~~/vs/MEMC_RIFE_VK.vpy"           #! VF 滤镜 > 预设 补帧 RIFE_Vulkan
```

## 使用

重新打开 mpv 播放视频，按 `*`（Shift+8），或在右键菜单选“VF 滤镜 > 预设 补帧 RIFE_Vulkan”。

按 `I`（Shift+i）显示统计信息：`Frame Rate` 一行里标着 `(estimated)` 的是补帧后的帧率，开启几秒后应高于片源帧率（60 Hz 屏幕上 24 帧片源约为 60）。没有变化时按 `` ` `` 打开控制台看报错。

档位、输出帧率等在 `MEMC_RIFE_VK.vpy` 开头的用户选项里改。

## 关闭和卸载

按 `~`（菜单“VF 滤镜 > 清空”）关闭。卸载：删掉第 4 步加的那行、`vs-plugins/rifecpp.dll`、`vs-plugins/models/` 里的 `.gguf` 文件和 `portable_config/vs/MEMC_RIFE_VK.vpy`。

## 播放时换档和看状态

用 `rife.lua` 代替第 4 步：把 `rife.cpp-...zip` 里的 `mpv-lazy/rife.lua` 放进 `portable_config/scripts/`，播放时自动开启补帧，按键写在 `input_uosc.conf`：

```
TAB                  script-binding rife/switch                #! VF 滤镜 > 开/关 RIFE 补帧
Shift+TAB            script-binding rife/status                #! VF 滤镜 > RIFE 状态文字
F6                   script-binding rife/rate                  #! VF 滤镜 > RIFE 补到 60 / 120 帧
F7                   script-message-to rife level smooth       # 还有 balanced、quality，或指定一档：720-5、full-5
```

`rife.lua` 开着时会停用其它补帧脚本，并把硬件解码换成带拷回的模式；关掉后恢复解码设置。选项写在 `portable_config/script-opts/rife.conf`，见脚本开头。

VapourSynth 插件、内置引擎、mpv-lazy 脚本及其源码可任选 Apache-2.0 或 GPL-2.0-or-later，Windows 运行库例外见 NOTICE。其他部分的许可证保持不变。
