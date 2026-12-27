# <img src="icon/icon.svg" width="32" alt=""> RIFE Kit

[中文](README.zh.md)

Not released yet.

Tools around rife.cpp in one window:

- **This device**: the page it opens with. How fast every level is at 1080p, 1440p and 4K, which of them smooth, balanced and quality are, what your GPU has and which of it the engine uses.
- **Player**: plays a film with new frames, as a demonstration of what your GPU can do in real time.
- **Tools**: frame interpolation and slow motion make new files from yours; compare shows a video and its result together.
- **Settings**: language, the page that RIFE Kit opens with, and models.

<img alt="The player with a film, its frame rate raised from 24 to 60" src="../docs/images/player.jpg" width="800">

*Film: Tears of Steel, (CC) Blender Foundation | mango.blender.org, CC BY 3.0.*

On a 60 Hz screen a video plays with 60 frames per second; nothing to set up. The first start measures the GPU and picks a level for each of the three presets. The picture is that of [mpv](https://mpv.io), so it plays what mpv plays, and knows mpv's keys. Subtitles, sound, speed and picture have a button each that opens their settings over the film, and the right mouse button has the rest; a video goes on where you left it.

A short demo to try it on comes along. It plays in two halves: new frames on the left, and on the right the film as it is, optical flow (DIS), or motion compensation as in TV chips (MEMC, from published papers).
A fast computer plays it while it is computed, and the next time it is there. It plays in a loop, at any speed or frame by frame.

For Windows as a folder without installation or as an installer, for Linux with the mpv of the system:
[docs/windows.md](../docs/windows.md), [code signing policy](../docs/code_signing.md).
