# Code signing policy

The programs for Windows are not signed yet. SignPath Foundation signs open source programs that are released already; we apply after the first release. From then on:

> Free code signing provided by [SignPath.io](https://about.signpath.io), certificate by [SignPath Foundation](https://signpath.org)

The publisher that Windows shows is then SignPath Foundation.

## Roles

- Committers and reviewers: [playeriv65](https://github.com/playeriv65)
- Approvers: [playeriv65](https://github.com/playeriv65)

Changes by others come as pull requests and are reviewed by a committer. An approver confirms every single signature by hand. All of them use two-factor authentication on GitHub and SignPath.

## What is signed

`RIFE-Kit.exe`, `rife.exe`, `rifecpp.dll`, `rife.dll` and the installer: files built from the source of this repository, by the workflows for the [engine](../.github/workflows/release.yml) and [RIFE Kit](../.github/workflows/kit.yml) on GitHub's own machines. `RIFE-Kit.exe`
and the installer carry the product name RIFE Kit, the other files rife.cpp, each with its own version: that of the engine or that of RIFE Kit. Programs of others in the packages, such as mpv and FFmpeg, keep the signature that their makers gave them, or none:
[list with licenses and sources](windows.md#programs-of-others-in-the-packages).

## Privacy

This program will not transfer any information to other networked systems unless specifically requested by the user or the person installing or operating it.

- Nothing is sent before you have said yes: no statistics, no reports of crashes, no search for updates. The result of the speed test and the log stay on the computer; the log is at most 0.5 MB.
- RIFE Kit sends a report when you press "Send report" and then "Send", and shows all of it before. It contains the log (what the program, the engine, mpv and the tools did, with errors and times), the GPU with its driver and
  features, in a browser what that says of itself, its GPU and the memory in use, the last speed test, the settings of the player, the versions of RIFE Kit and of the system, and what you write into it. Names of files, paths, links, titles and the name of the user are taken out before; pictures and sound are
  never in it. A report from the browser extension also has, for the last pages with new frames, the name of the site, the size and rate of the film and how the new frames came; not the address of the page, not its title. Until
  you send one this stays in the browser, which forgets it when it is closed.
- After a speed test RIFE Kit asks whether it may send what the test found. Say yes with the tick, and it sends each later whole test by itself; the switch "Send speed test results" in the settings ends that. It sends the names of the GPU, its driver, the system
  and the browser (with the model of a phone, where the browser tells it), the versions of RIFE Kit, engine and network, the times of the levels, the speed of memory and arithmetic, the features of the GPU, and whether the computer was busy.
  No log, no names of files, no addresses, no number for you or the device. "See what is sent" shows all of it.
- Reports and results go to the server of the developer in Japan, over https, and nowhere else. No address of the sender is kept with them; when one cannot be delivered, the error log of the web server has the address. Only the developer reads them, and they are deleted after 180 days. To have a report deleted earlier, open an
  [issue](https://github.com/playeriv65/rife.cpp/issues) with its number.
- A link that you open is fetched by mpv from the address in it. For a page of a video site mpv starts [yt-dlp](https://github.com/yt-dlp/yt-dlp), if you have installed it, and that contacts the site; the site then
  sees your address, as with a browser, and its own privacy policy applies.

## System changes

The portable folder changes nothing. The installer writes to the present user's folders and registry only, asks before it adds a desktop icon, an entry under "Open with" or the PATH, and the uninstaller takes
all of it back.

Something signed that should not be: support@signpath.io, or an [issue](https://github.com/playeriv65/rife.cpp/issues).
