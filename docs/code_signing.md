# Code signing policy

The programs for Windows are not signed yet. SignPath Foundation signs open source programs that are released already; we apply after the first release. From then on:

> Free code signing provided by [SignPath.io](https://about.signpath.io), certificate by [SignPath Foundation](https://signpath.org)

The publisher that Windows shows is then SignPath Foundation.

## Roles

- Committers and reviewers: [playeriv65](https://github.com/playeriv65)
- Approvers: [playeriv65](https://github.com/playeriv65)

Changes by others come as pull requests and are reviewed by a committer. An approver confirms every single signature by hand. All of them use two-factor authentication on GitHub and SignPath.

## What is signed

`rife.exe`, `rifecpp.dll`, `rife.dll` and `rife-cuda.dll`: files built from the source of this repository, by the [workflow](../.github/workflows/release.yml) on GitHub's own machines. They carry the product name rife.cpp and its version.
[RIFE Kit](https://github.com/playeriv65/rife-kit) has a [policy](https://github.com/playeriv65/rife-kit/blob/main/docs/code_signing.md) of its own.

## Privacy

This program will not transfer any information to other networked systems unless specifically requested by the user or the person installing or operating it.

- Nothing is sent: no statistics, no reports, no search for updates. The result of a speed test stays on the computer.
- `rife model.list which=all` and `rife model.download` fetch the list of models and a model, when you ask for them.

## System changes

The packages are folders without an installer. `rife player.setup` changes files in the folder of the player that you name, and for PotPlayer three values of its settings; `rife player.restore` takes them back ([cli.md](cli.md#players)).

Something signed that should not be: support@signpath.io, or an [issue](https://github.com/playeriv65/rife.cpp/issues).
