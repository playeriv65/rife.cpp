# <img src="icon/icon.svg" width="32" alt=""> RIFE Kit

[English](README.md)

还没有发布。

围绕 rife.cpp 的一组工具，都在一个窗口里：

- **本机**：打开时先看到这一页。1080p、1440p 和 4K 下每个级别有多快，流畅、平衡、画质各是哪一级，显卡有哪些功能，引擎用到了哪些。
- **播放器**：边放边补帧，演示你的显卡实时能做到什么。
- **工具**：补帧和慢动作把视频做成新文件，对比把原视频和结果放在一起看。
- **设置**：语言、打开时显示哪一页、模型。

<img alt="播放器正在播放一部电影，帧率从 24 补到 60" src="../docs/images/player.zh.jpg" width="800">

*影片：Tears of Steel，(CC) Blender Foundation | mango.blender.org，CC BY 3.0。*

屏幕是 60 Hz 时，打开视频就按每秒 60 帧播放，不用设置。第一次启动时会测一下显卡，为三个预设各选一个级别。画面由 [mpv](https://mpv.io) 播放，mpv 能放的它都能放，按键也和 mpv 一样。字幕、声音、速度、画面各有一个按钮，点开就在影片上调，其余功能在右键菜单里；下次打开接着上次的位置放。

按 C 键，画面分成两半：左边补帧，右边是原片，也可以换成光流法（DIS）或电视芯片那类运动补偿（MEMC，按公开论文实现），全都边放边算。安装包里带了一小段演示影片。

Windows 有免安装的文件夹和安装包，Linux 使用系统里的 mpv：[docs/windows.md](../docs/windows.md)，[代码签名政策](../docs/code_signing.md)。
