# mpv-lazy

RIFE Kit 的“工具 > 接入播放器”会自动做完下面这些，也能还原。手动安装：

1. 把 `rifecpp.dll` 和 `models` 文件夹放进 `mpv-lazy/vs-plugins/`。
2. 把 `MEMC_RIFE_VK.vpy` 放进 `mpv-lazy/portable_config/vs/`，按需修改开头的用户选项。
3. 在 `portable_config/input_uosc.conf`（`mpv.conf` 里的 `input-conf` 指定的那个文件，没有指定就是 `input.conf`）加一行（与其它补帧脚本一样，同时只能启用一个）：

```
Ctrl+Shift+r         vf toggle vapoursynth="~~/vs/MEMC_RIFE_VK.vpy"      #! 滤镜 > 开/关 RIFE 补帧 (Vulkan)
```

想边看边换档、看当前状态，用 `rife.lua` 代替第 3 步：放进 `portable_config/scripts/`，播放时自动开启补帧，按键写在同一个文件：

```
TAB                  script-binding rife/switch                #! 滤镜 > 开/关 RIFE 补帧
Shift+TAB            script-binding rife/status                #! 滤镜 > RIFE 状态文字
F6                   script-binding rife/rate                  #! 滤镜 > RIFE 补到 60 / 120 帧
F7                   script-message-to rife level smooth       # 还有 balanced、quality，或指定一档：720/4、all/4
```

`rife.lua` 开着时会停用其它补帧脚本，并把硬件解码换成带拷回的模式；关掉后恢复解码设置。选项写在 `portable_config/script-opts/rife.conf`，见脚本开头。

只用第 3 步时，硬件解码要自己设成带拷回的模式：`hwdec=auto-copy`（默认的软解不用改）。软解 4K 时开头掉帧，可在 `mpv.conf` 加 `vd-queue-enable=yes`，让解码先行几帧。
