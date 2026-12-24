# Releases

## A new model

RIFE Kit and `rife` read the catalog [models/models.json](../models/models.json) from the main branch, so a model is offered as soon as its entry is there, also to programs that are installed already.

1. Make the file, `tools/trained.py` or `tools/convert.py`. A better version of a model keeps its name and gets a later `--date`; else it is a new name. The description must not name runs, computers or people.
2. Put it into a release of its own that is never changed, as programs compare the checksum: `gh release create models-<date> --prerelease models/rife-<name>.gguf`.
3. `python tools/catalog.py models-<date> models/rife-<name>.gguf`. For a file that older versions cannot run add `--program <version>`: they show it as needing a newer one. In a new entry write name, tags, publisher and
   descriptions by hand; read those of an old one again.
4. Commit and push to main. GitHub serves the new list within minutes. Try it: `rife model.list which=all`, `rife model.download model=<name>`.

The packages bring the model `DEFAULT_MODEL` of `tools/package.py`, in the version of the catalog. Fields of the catalog may be added; `schema` rises only when older programs would read it wrongly, and those keep to the copy
that they brought along.

# From here to signed releases

What the owner of the repository has to do is marked **you**. Nothing here has been done yet.

## 1. Before the first release

- **you**: two-factor authentication on GitHub (Settings, Password and authentication). SignPath requires it of everybody in the team.
- Try both packages on a real computer: graphics card, high DPI, HDR, dropping a file.

## What to look at before every release

CI computes no network: there the stand-in for it takes its place, and the packages only have to start and play. Everything with the network runs on computers of one's own, and all of it must have passed for the
commit that is released:

- `RIFE_GPU=<UUID> tools/ci.sh engine` on a computer with an NVIDIA card; while none is free, the same on Mesa's Vulkan for the CPU.
- NVIDIA Hopper (H100) is not proven: the release waits until `bench` has shown right pictures there (docs/vulkan.md, "Data-centre cards").
- `bench` with its check of every output frame (`bench/README.md`) on a Windows computer with another maker's GPU, built there or cross compiled with `tools/ci.sh windows`, and on an Android phone. It ends with an error at a wrong picture.
- The same on one card of every NVIDIA generation, rented where there is none at hand: Volta (V100), Ampere (A40 or A100), Ada (L40S or RTX 40), Hopper (H100); Turing and Blackwell likewise. Look at the
  pictures and not only at the times: H100 and L40S were fast and wrong. On each card, with a new `--cache` folder, for clips of 1080p with 480 and 720 lines and of 4K: `bench model.gguf clip.bin --seconds 0`
  twice (kernels compiled, kernels from the cache), and both again with `--plain`. A job that stops at the first error is right when it is completed.
- The installer test with a GPU, which also wants new frames: `app/window_test/test_package.py` without `--no-gpu`.

What no test shows:

- A GPU in a computer of one's own: `tools/nightly.py` runs the engine's tests and the films on it, and shows them on screens of 60 to 144 Hz. Its last table must be of the commit that is released, without failures.
- The speed of every quality, for every device that the README has numbers of: `rife device.benchmark` twice, the first time only wakes the GPU up, and `tools/compare_runs.py`, which puts the numbers beside the best ones
  so far and fails if one got more than 3% worse.
- Somebody who has read none of this gets the packages and the README, and tries what it promises.

## 2. The first release, unsigned

- Set the version in `include/rife.h`, `app/pubspec.yaml`, `app/lib/src/ui/about.dart` and the links of `docs/release_notes.md`, commit, and start the workflow `release` on GitHub (Actions) with `draft`. It builds everything, tests the packages and makes a draft. Nobody else sees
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
