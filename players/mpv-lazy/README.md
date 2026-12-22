# mpv-lazy

1. 把 `rifecpp.dll` 和 `models` 文件夹放进 `mpv-lazy/vs-plugins/`。
2. 把 `MEMC_RIFE_VK.vpy` 放进 `mpv-lazy/portable_config/vs/`，按需修改开头的用户选项。
3. 在 `portable_config/input.conf` 加一行（与其它补帧脚本一样，同时只能启用一个）：

```
Ctrl+Shift+r         vf toggle vapoursynth="~~/vs/MEMC_RIFE_VK.vpy"      #! 滤镜 > 开/关 RIFE 补帧 (Vulkan)
```

硬件解码要用带拷回的模式：`hwdec=auto-copy`（默认的软解不用改）。
