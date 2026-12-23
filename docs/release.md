# From here to signed releases

What the owner of the repository has to do is marked **you**. Nothing here has been done yet.

## 1. Before the first release

- **you**: two-factor authentication on GitHub (Settings, Password and authentication). SignPath requires it of everybody in the team.
- Try both packages on a real computer: graphics card, high DPI, HDR, dropping a file.

## What to look at before every release

CI plays films through mpv and computes with Mesa's Vulkan for the CPU. What it cannot show takes real devices:

- A GPU in a computer of one's own: `tools/nightly.py` runs the engine's tests and the films on it, and shows them on screens of 60 to 144 Hz. Its last table must be of the commit that is released, without failures.
- The speed of every quality, for every device that the README has numbers of: `rife device.benchmark` twice, the first time only wakes the GPU up, and `tools/compare_runs.py`, which puts the numbers beside the best ones
  so far and fails if one got more than 3% worse.
- Somebody who has read none of this gets the packages and the README, and tries what it promises.

## 2. The first release, unsigned

- Set the version in `include/rife.h`, `app/pubspec.yaml`, `app/lib/src/ui/player/about.dart` and the links of `docs/release_notes.md`, commit, and start the workflow `release` on GitHub (Actions) with `draft`. It builds everything, tests the packages and makes a draft. Nobody else sees
  that; the tag comes into being when it is published.
- **you**: read the draft (Releases) and publish it.

## 3. Apply to SignPath Foundation

- **you**: the form on https://signpath.org/apply. It wants the address of the repository, the download page, the license (Apache-2.0) and the policy (`docs/code_signing.md`).
- They may refuse a project that nobody knows yet: their terms ask for "a certain verifiable reputation" of programs that people download and start, and they do not discuss it. Stars, downloads and mentions help, so
  waiting some weeks after the first release can be better than applying on the first day.
- One question to put to them: the Visual C++ runtime in the packages (`docs/windows.md`).

## 4. When they accept

- **you**, at SignPath: two-factor login; a project `rife.cpp` with this repository, linked to the trusted build system GitHub.com; the artifact configurations `programs` and `installer` from the folder
  `.signpath`; a signing policy `release-signing` with you as approver; a user for CI with the right to submit, and its token.
- **you**, on GitHub (Settings, Secrets and variables, Actions): the secret `SIGNPATH_API_TOKEN` and the variable `SIGNPATH_ORGANIZATION_ID`.
- Change the first paragraph of `docs/code_signing.md`.

## 5. Every release after that

Start the workflow with `draft`. It asks SignPath twice, first for the programs and then for the installer made from them; **you** confirm both in SignPath within three hours, or the run fails and can be started again. Then publish
the draft. The portable zip is made from the signed programs. The configurations in `.signpath` follow SignPath's documentation and could not be tried without an account.
