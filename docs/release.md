# Releases

## A new model

`rife`, and [RIFE Kit](https://github.com/playeriv65/rife-kit) with it, read the catalog [models/models.json](../models/models.json) from the main branch, so a model is offered as soon as its entry is there, also to programs that are installed already.

1. Make the file, `tools/trained.py` or `tools/convert.py`. A better version of a model keeps its name and gets a later `--date`; else it is a new name. The description must not name runs, computers or people.
2. Its file is called `rife-<name>-<date of the weights>.gguf`; the name of the model in the catalog and for every program is `rife-<name>`. Put it into a release of its own that is never changed, as programs compare the checksum: `gh release create models-<date> --prerelease models/rife-<name>-<date>.gguf`.
3. `python tools/catalog.py models-<date> models/rife-<name>-<date>.gguf`. For a file that older versions cannot run add `--program <version>`: they show it as needing a newer one. In a new entry write name, tags, publisher and
   descriptions by hand; read those of an old one again.
4. Commit and push to main. GitHub serves the new list within minutes. Try it: `rife model.list which=all`, `rife model.download model=rife-<name>`.
5. Start the workflow `site`, which copies file and list to the site.

The engine release includes `DEFAULT_MODEL` of `tools/package.py` under its catalog filename, with a line in `sha256sum.txt`. The desktop program, mpv plugin and Python wheels also carry the weights. The C library takes the path of a separate file. Fields of the catalog may be added; `schema` rises only when older programs would read it wrongly, and those keep to the copy
that they brought along.

# A release

Tag `v<version>`, from `include/rife.h`; workflow `release`; notes `docs/release_notes.md`. `tests/test_package.py` checks that the notes link to exactly the files that are made. In the notes `{version}` stands for the number; the workflow puts it in. RIFE Kit has a repository and releases of its own and takes the packages from here, so nothing in their
names or folders changes without a word in the notes.

The desktop and iOS archives have the version in their name. Their top-level folder has no version. Inside it, `files.json` lists the other files with size and SHA-256. Check the separate model, Android archives, wheels and npm package against `sha256sum.txt`.

- A changed engine always gets a new version number, also when only RIFE Kit needs it: what a version holds never changes, so that one number means one build. There are no releases of the engine by date.
- Set the version in `include/rife.h`, the CMake examples in both READMEs, `android/README.md`, `swift/README.md` and the example in `docs/cli.md`. Run `dart run tool/ffigen.dart` in `dart/`, write the notes and commit.
- After the last engine change, follow [Releasing for Swift](../swift/README.md#releasing) before tagging. Test the package in a fresh checkout without `RIFE_XCFRAMEWORK`: the Swift workflow sets it to the local build, so its tests do not exercise the URL and checksum in `Package.swift`.
- Run `release` without `draft` first. Check the packages, including the separate model and CUDA downloads. With `draft`, the workflow builds again, publishes attestations and replaces the previous draft. The tag is created when the draft is published.
- Publish: `gh release edit v<version> --draft=false --latest`.
- When it is published, the workflow `release` runs once more and sends the five wheels of that release to PyPI as `rife-cpp`, by [trusted publishing](https://docs.pypi.org/trusted-publishers/): owner `playeriv65`, repository
  `rife.cpp`, workflow `release.yml`, environment `pypi`. A version on PyPI can never be replaced. A run that broke off can be started again: it sends only what is missing.
- Dart takes its libraries from a published release. Test the draft with the [local library setting](../dart/README.md#the-library). After publication run `gh release download v<version> -p sha256sum.txt`, then `python tools/package.py dart sha256sum.txt` and commit the version and hashes. Run the example in a new app without the local setting. The Dart and Flutter tests use local builds, so they miss an old download that lacks new functions such as `rife_open_sized`.
- `rife.cpp-<version>-npm.tgz` is the package for browsers, `web/npm`. Nobody has sent it to the registry of npm yet.
- No release publishes the site: start the workflow `site` afterwards.

## Where a file comes from

A run with `draft` signs two statements about every file of the draft with `actions/attest`: the workflow and commit that built it, and its SPDX list of what was linked into it (`tools/sbom.py`, names as in `NOTICE`; the lists are also the artifact `sboms` of every run). The workflow `swift`, started by hand, does the same for `CRife.xcframework.zip`, which it then builds anew. Sigstore's public log has them at once, also before the draft is published.

```
gh attestation verify <file> -R playeriv65/rife.cpp
gh attestation verify <file> -R playeriv65/rife.cpp --predicate-type https://spdx.dev/Document/v2.3
```

What is built in against a changed return address or jump: the libraries and programs for Android on ARM64 check both (PAC, BTI; `tools/package.py` refuses a file without the mark), those for Linux and Windows on ARM64 sign return addresses (PAC). Linux has no BTI, as zig's runtime of C++ is built without; on Apple's systems signatures are only checked in arm64e, which programs of others cannot use.

## Updates of RIFE Kit

An installed RIFE Kit looks once a day for a newer engine in the signed list `updates/engines.json`, on the site and on the main branch, and takes the later of the two; the request has nothing about its user. It takes only an engine with the same first two numbers, because its own mpv is built
against `include/rife.h`, and because it calls the actions of [cli.md](cli.md): a release that changes either of them gets a new second number. Before offering 0.2.4 to an older Kit, test stored level names and the values sent to the player. The new engine rejects names such as `720/4`. Kit must also fetch the matching CUDA archive if it offers CUDA in a fresh installation. It checks signature and SHA-256, takes no list that was signed before one it has seen, compares the engine with its present one on the computer, and keeps the old one if the new one is wrong or clearly slower. The packages `rife.cpp-<version>-update-<system>` keep the CUDA engine together with the matching program in one signed download. Manual installations use the separate `cuda` archive of the same version.

The private key, Ed25519, is the secret `ENGINES_KEY` of the environment `engines`, which only `main` may use; GitHub never shows it again and there is no copy. The public key is the variable `RIFE_ENGINE_KEY` of rife-kit. A new pair: `openssl genpkey -algorithm ed25519 | gh secret set ENGINES_KEY --env engines` with the key in a shell variable, as its public half is needed too: `openssl pkey -pubout -outform DER | tail -c 32 | base64`.

After a release is published and tried, start the workflow `engines` with `add` and its version; it signs the list and commits it to main. Then the workflow `site`.

An engine that should not have gone out: the workflow `engines` with `remove`, then `site`; nobody gets it from then on. RIFE Kit never goes back, so those who have it need a release with a higher number.

A key that is lost: a new one, and a new RIFE Kit with it; those that are out get no engines any more. A key in wrong hands: the same, and until people have installed the new RIFE Kit theirs takes what the other one signs, if it gets into our site or this repository.

## What to look at before every release

Most CI tests use a stand-in for the network. The ARM, browser and Apple jobs also run the network. The release workflow tests the finished packages. Check the following on the commit to be released:

- `RIFE_GPU=<UUID> tools/ci.sh engine` on a computer with an NVIDIA card; while none is free, the same on Mesa's Vulkan for the CPU.
- The same with the engine for CUDA: `RIFE_BACKEND=cuda` and `tests/test_engine.py tests/test_cuda.py`, and `bench_cuda` on one card of every NVIDIA generation from Turing on, and on a Windows computer with an NVIDIA card: its driver refused kernels that Linux takes ([drivers.md](drivers.md#unexpected-behaviour)).
- `AGENTS.md` and `docs/drivers.md` against the code: merge what is said twice, remove what no longer holds.
- `bench` with its check of every output frame (`bench/README.md`) on a Windows computer with another maker's GPU, built there or cross compiled with `tools/ci.sh windows`, and on an Android phone. It ends with an error at a wrong picture.
- The same on one card of every NVIDIA generation, rented where there is none at hand: Volta (V100), Ampere (A40 or A100), Ada (L40S or RTX 40), Hopper (H100); Turing and Blackwell likewise. Look at the
  pictures and not only at the times: H100 and L40S were fast and wrong. On each card, with a new `--cache` folder, for clips of 1080p with 480 and 720 lines and of 4K: `bench model.gguf clip.bin --seconds 0`
  twice (kernels compiled, kernels from the cache), and both again with `--plain`. A job that stops at the first error is right when it is completed.
- The library for apps on Android, on a phone with 64 bits and on one with 32: `gradle connectedDebugAndroidTest` (`android/README.md`). The workflow runs it on emulators with x86-64, of Android 7 and of one with pages of 16 KB, installs on each an app that R8 has shrunk (`android/consumer`), and checks that all libraries fit such pages.
- After a change of the kernels for browsers or of Slang: the workflow `webkit` of RIFE Kit with this engine, because Safari refuses WGSL that Chrome takes.

What no test shows:

- Films on screens of 60, 100, 120 and 144 Hz, with an idle GPU of one's own: `RIFE_GPU=<UUID> python tests/screen.py 2560 1440 <Hz> pytest -m screen`.
- The speed of every level, for every device that the README has numbers of: `rife device.benchmark` (includes warm-up) and `tools/compare_runs.py`, which puts the numbers beside the best ones
  so far and fails if one got more than 3% worse.
- Somebody who has read none of this gets the packages and the README, and tries what it promises.

## The library for apps on Android

The release holds `rife-android` and `rife-media3`, each as `.aar`, `.pom` and `-sources.jar`. They compute on the GPU or the processor, on arm64-v8a, armeabi-v7a and x86_64; the program for the DSP of a Snapdragon is only in `rife.cpp-<version>-program-android-arm64.tar.gz`. Apps get it from there by [JitPack](https://docs.jitpack.io/building/), which runs `android/jitpack.sh` when somebody asks for a tag or a commit the first time; the script takes the release of the version in `include/rife.h`.
No account is needed:

```
repositories { maven("https://jitpack.io") }
dependencies { implementation("com.github.playeriv65:rife.cpp:v<version>") }   // rife-android; `...:v<version>:media3@aar` is rife-media3
```

JitPack gets one package of the two: it cannot serve several of a repository with a dot in its name. It finds only what `mvn` installed and wrote into the log. After publishing a release, ask for
`https://jitpack.io/com/github/playeriv65/rife.cpp/v<version>/build.log`, which builds it.

Maven Central would also have it, for apps that take nothing else: **you** register at https://central.sonatype.com the name `com.playeriv65` (a TXT record of the domain) or `io.github.playeriv65` (by the login with GitHub) and make a GPG key. It asks for a signature of every
file and a `-javadoc.jar`, which may be a placeholder. What is published there stays for good.

# Signing

What the owner of the repository has to do is marked **you**. Until then the workflow leaves the steps for it out.

## Apply to SignPath Foundation

- **you**: two-factor authentication on GitHub (Settings, Password and authentication). SignPath requires it of everybody in the team.
- **you**: the form on https://signpath.org/apply. It wants the address of the repository, the download page, the license (Apache-2.0) and the policy (`docs/code_signing.md`).
- They may refuse a project that nobody knows yet: their terms ask for "a certain verifiable reputation" of programs that people download and start, and they do not discuss it. Stars, downloads and mentions help, so
  waiting some weeks can be better.

## When they accept

- **you**, at SignPath: two-factor login; a project `rife.cpp` with this repository, linked to the trusted build system GitHub.com; the artifact configuration `engine` from the folder
  `.signpath`; a signing policy `release-signing` with you as approver; a user for CI with the right to submit, and its token.
- **you**, on GitHub (Settings, Secrets and variables, Actions): the secret `SIGNPATH_API_TOKEN` and the variable `SIGNPATH_ORGANIZATION_ID`.
- Change the first paragraph of `docs/code_signing.md`.

## Every release after that

Start the workflow with `draft`. It asks SignPath for the programs; **you** confirm in SignPath within three hours, or the run fails and can be started again. Then publish
the draft. The configuration in `.signpath` follows SignPath's documentation and could not be tried without an account.

# The site

https://rifecpp.playeriv65.com is static: `/` the page of rife.cpp, which leads to RIFE Kit, `/kit/` RIFE Kit in the browser, `/files/` packages of RIFE Kit and models under the names of their releases (`kit-v...` for those of RIFE Kit). The workflow `site` needs a published RIFE Kit release with a web archive. It builds and copies the site, and runs only when somebody starts it;
without the secrets below it says so and does nothing. The page shows the part "What changed" / "变化" of the notes of RIFE Kit. A file under `/files/` never changes and is never deleted; pages and catalog come after the files, and the pages change in one step.

By hand, with Node 24 and `npm ci` in `site`:

```
for tag in $(jq -r '.models[].url | split("/")[-2]' models/models.json | sort -u); do
  gh release download "$tag" --dir "releases/$tag"
done
gh release download models-20261226 --dir releases/models-20261226   # the demo, in AV1 and in H.264 for browsers without that
for url in $(jq -r '.list | fromjson | .engines[].packages[].url' updates/engines.json); do
  tag=$(basename "$(dirname "$url")")
  gh release download "$tag" -p "$(basename "$url")" --dir "releases/$tag"
done
kit=$(gh release list -R playeriv65/rife-kit --exclude-drafts -L 1 --json tagName --jq '.[0].tagName')   # `view` would skip a test version
gh release download "$kit" -R playeriv65/rife-kit --dir "releases/kit-$kit"
node site/build.mjs releases out                       # all of it; a server may give out this folder as it is
site/publish.sh out server:/srv/rifecpp                # `server`: a name that ssh knows
```

Back to an earlier version, on the server: `ls /srv/rifecpp/versions`, then `ln -sfn versions/<time> /srv/rifecpp/current`. Five are kept.

RIFE Kit on a site of its own: `node site/build.mjs releases out https://rifekit.playeriv65.com/`, and its part of `site/Caddyfile`; it takes its files from `/files/` of the first site, which allows that (CORS).

## The server (**you**, once)

1. A DNS record for the name, ports 80 and 443 open, rsync 3.2.3 or later (it brings `rrsync`; Debian 12: `/usr/bin/rrsync`), and Caddy or nginx.
2. A user that owns only this folder and has no password. sshd starts a forced command with the user's shell, so it needs one, but no key opens it:

   ```
   sudo useradd --system --create-home --shell /bin/sh rifesite
   sudo install -d -o rifesite -g rifesite -m 755 /srv/rifecpp
   ```
3. A key for GitHub, made on your computer: `ssh-keygen -t ed25519 -N '' -C site -f site_key`. Its public half goes into `/home/rifesite/.ssh/authorized_keys` (folder 700, file 600, both of rifesite), limited to rsync in this folder:

   ```
   restrict,command="/usr/bin/rrsync /srv/rifecpp" ssh-ed25519 AAAA... site
   ```
4. `site/Caddyfile` or `site/nginx.conf`, then reload the web server.
5. On GitHub (Settings, Secrets and variables, Actions) the secrets `SITE_HOST`, `SITE_USER` (rifesite), `SITE_KEY` (the file `site_key`, then delete it), `SITE_HOST_KEY` (type and key, the first two words of `/etc/ssh/ssh_host_ed25519_key.pub` on the server) and, if it is not 22, `SITE_PORT`.
6. Start the workflow `site`.

# Reports

"Send report" in RIFE Kit goes to a program behind the same web server: [its docs](https://github.com/playeriv65/rife-kit/blob/main/docs/release.md#reports).
