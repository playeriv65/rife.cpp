# <img src="icon/icon.svg" width="32" alt=""> RIFE Kit

[中文](README.zh.md)

Not released yet.

Tools around rife.cpp in one window:

- **Tools**: frame interpolation and slow motion make new files from yours; compare shows a video and its result together.
- **Player**: plays a film with new frames, as a demonstration of what your GPU can do in real time.
- **This device**: what your GPU has, which of it the engine uses, how fast every level is at 1080p and 4K, and the one to take.
- **Settings**: language and models.

<img alt="The player with a film, its frame rate raised from 24 to 60" src="../docs/images/player.jpg" width="800">

*Film: Tears of Steel, (CC) Blender Foundation | mango.blender.org, CC BY 3.0.*

In the player a video plays with 60 frames per second; nothing to set up. The first start measures the GPU and recommends a level. The picture is that of [mpv](https://mpv.io), so it plays what mpv plays, and knows mpv's keys. Subtitles, sound, speed and picture have a button each that opens their settings over the film, and the right mouse button has the rest; a video goes on where you left it.

The key C splits the picture: new frames on the left, and on the right the film as it is, optical flow (DIS), or motion compensation as in TV chips (MEMC, from published papers).
All of it is made while the film plays. A short demo to try it on comes along.

For Windows as a folder without installation or as an installer, for Linux with the mpv of the system:
[docs/windows.md](../docs/windows.md), [code signing policy](../docs/code_signing.md).
