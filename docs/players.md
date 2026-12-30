# Players of others

`rife player.*` ([cli.md](cli.md#players)), which the page "Set up players" of RIFE Kit uses. Read on 2026-12-26, PotPlayer tried on 2026-12-27:

| player | |
|---|---|
| mpv-lazy ([mpv_PlayKit](https://github.com/hooke007/mpv_PlayKit)) | set up. Its package has VapourSynth and Python inside, which load every plugin in `vs-plugins`; the one with `noVS` in its name lacks them |
| another mpv | set up if it is a portable one: `VSScript.dll`, `vs-plugins` and `portable_config` beside `mpv.exe` |
| PotPlayer, 64 bit | set up, with VapourSynth and Python put beside it. Tried with 25.05.14, see below |
| PotPlayer, 32 bit | not yet: there is no `rifecpp.dll` of 32 bit |
| MPC-HC, MPC-BE | not yet. They have no VapourSynth of their own |

PotPlayer is closed source and nobody documents this, so it was found by trying:

- It loads `VSScript.dll`, Python and `vs-plugins` from its own folder; nothing has to be installed or registered.
- It keeps the text of the script in the registry, not its place: `VapoursynthScript`, and `VapoursynthUse` = 1 turns it on.
- The script gets `video_in` without a rate, `container_fps` and `display_fps`. `_DurationNum` / `_DurationDen` of a frame hold its time, not how long it lasts. A script that believes them makes frames that are never shown, so ours sets the
  rate from `container_fps` first. For a film with a variable rate that is only the mean.
- With `UseIni` = 1 it keeps its settings in an INI file. That is not supported.

All of these players take DirectShow filters, and [VapourSynth Filter](https://github.com/CrendKing/avisynth_filter) (MIT) is one. Its settings are documented: `vapoursynth_filter.ini` beside the player, or the registry. It needs
an installed VapourSynth, its installer registers it with Windows, and the player has to be told to use it, in PotPlayer by hand
([a guide of others](https://github.com/Coffecient/potplayer-rife-setup)). So that is a way with some clicks left, not tried here.
