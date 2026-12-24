# Code signing policy

The programs for Windows are not signed yet. SignPath Foundation signs open source programs that are released already; we apply after the first release. From then on:

> Free code signing provided by [SignPath.io](https://about.signpath.io), certificate by [SignPath Foundation](https://signpath.org)

The publisher that Windows shows is then SignPath Foundation.

## Roles

- Committers and reviewers: [playeriv65](https://github.com/playeriv65)
- Approvers: [playeriv65](https://github.com/playeriv65)

Changes by others come as pull requests and are reviewed by a committer. An approver confirms every single signature by hand. All of them use two-factor authentication on GitHub and SignPath.

## What is signed

`RIFE-Kit.exe`, `rife.exe`, `rifecpp.dll`, `rife.dll`, `rife-kit.dll` and the installer: files built from the source of this repository, by the workflows for the [engine](../.github/workflows/release.yml) and [RIFE Kit](../.github/workflows/kit.yml) on GitHub's own machines. `RIFE-Kit.exe`
and the installer carry the product name RIFE Kit, the other files rife.cpp, each with its own version: that of the engine or that of RIFE Kit. Programs of others in the packages, such as mpv and FFmpeg, keep the signature that their makers gave them, or none:
[list with licenses and sources](windows.md#programs-of-others-in-the-packages).

## Privacy

This program will not transfer any information to other networked systems unless specifically requested by the user or the person installing or operating it.

- Nothing is collected: no statistics, no reports of crashes, no search for updates. The result of the speed test stays in the settings on the computer.
- A link that you open is fetched by mpv from the address in it. For a page of a video site mpv starts [yt-dlp](https://github.com/yt-dlp/yt-dlp), if you have installed it, and that contacts the site; the site then
  sees your address, as with a browser, and its own privacy policy applies.

## System changes

The portable folder changes nothing. The installer writes to the present user's folders and registry only, asks before it adds a desktop icon, an entry under "Open with" or the PATH, and the uninstaller takes
all of it back.

Something signed that should not be: support@signpath.io, or an [issue](https://github.com/playeriv65/rife.cpp/issues).
