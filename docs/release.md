# Releases

## A new model

RIFE Kit and `rife` read the catalog [models/models.json](../models/models.json) from the main branch, so a model is offered as soon as its entry is there, also to programs that are installed already.

1. Make the file, `tools/trained.py` or `tools/convert.py`. A better version of a model keeps its name and gets a later `--date`; else it is a new name. The description must not name runs, computers or people.
2. Its file is called `rife-<name>-<date of the weights>.gguf`; the name of the model in the catalog and for every program is `rife-<name>`. Put it into a release of its own that is never changed, as programs compare the checksum: `gh release create models-<date> --prerelease models/rife-<name>-<date>.gguf`.
3. `python tools/catalog.py models-<date> models/rife-<name>-<date>.gguf`. For a file that older versions cannot run add `--program <version>`: they show it as needing a newer one. In a new entry write name, tags, publisher and
   descriptions by hand; read those of an old one again.
4. Commit and push to main. GitHub serves the new list within minutes. Try it: `rife model.list which=all`, `rife model.download model=rife-<name>`.
5. Start the workflow `site`, which copies file and list to the site.

The packages bring the model `DEFAULT_MODEL` of `tools/package.py`, in the version of the catalog. Fields of the catalog may be added; `schema` rises only when older programs would read it wrongly, and those keep to the copy
that they brought along.

# Two kinds of releases

| | tag | version | workflow | notes |
|---|---|---|---|---|
| the engine: program, library, Python, mpv filter, ComfyUI | `v0.2.2` | `include/rife.h` | `release` | `docs/release_notes.md` |
| RIFE Kit: installer, portable folder, Linux folder, sources of its mpv | `kit-v0.1.0` | `app/pubspec.yaml`, `app/lib/src/ui/about.dart` | `kit` | `docs/kit_release_notes.md` |

They come out independently; the Kit brings the engine of its commit. GitHub's "latest" is always the engine, which the README links to. `tests/test_package.py` checks that the notes link to exactly the files that are made.

The archives of the engine have the version in their name only: folders and files in them are always called the same, the model too, and `files.json` lists every file with size and SHA-256. Programs of others pin them one by one.

- Set the version and the links of the notes, commit, and start the workflow with `draft`: it builds and tests the packages and makes a draft in place of an earlier one. Nobody else sees that; the tag comes into being when it is published.
- Publish the engine: `gh release edit v0.2.2 --draft=false --latest`. The Kit: `gh release edit kit-v0.1.0 --draft=false --latest=false`.
- When the engine is published, the workflow `release` runs once more and sends the three wheels of that release to PyPI as `rife-cpp`, by [trusted publishing](https://docs.pypi.org/trusted-publishers/): owner `playeriv65`, repository
  `rife.cpp`, workflow `release.yml`, environment `pypi`. A version on PyPI can never be replaced. A run that broke off can be started again: it sends only what is missing.
- The Dart package takes its libraries from a published release: after it put version and hashes (`sha256sum.txt`) into `dart/lib/src/release.dart`, `dart/pubspec.yaml` and `dart/CHANGELOG.md`. It is not on pub.dev yet; when it is, `dart/README.md` says `dart pub add rife_cpp`.
- No release publishes the site: start the workflow `site` afterwards. Its page shows the part "What changed" / "变化" of the Kit's notes.

# From here to signed releases

What the owner of the repository has to do is marked **you**. Nothing here has been done yet.

## 1. Before the first release

- **you**: two-factor authentication on GitHub (Settings, Password and authentication). SignPath requires it of everybody in the team.
- Try both packages on a real computer: graphics card, high DPI, HDR, dropping a file.

## What to look at before every release

The tests in CI compute no network: there the stand-in for it takes its place. Only the finished packages of the engine compute one small picture, on Mesa's Vulkan for the CPU. Everything else with the network runs on computers of one's own, and all of it must have passed for the
commit that is released:

- `RIFE_GPU=<UUID> tools/ci.sh engine` on a computer with an NVIDIA card; while none is free, the same on Mesa's Vulkan for the CPU.
- The same with the engine for CUDA: `RIFE_BACKEND=cuda` and `tests/test_engine.py tests/test_cuda.py`, and `bench_cuda` on one card of every NVIDIA generation from Turing on.
- `bench` with its check of every output frame (`bench/README.md`) on a Windows computer with another maker's GPU, built there or cross compiled with `tools/ci.sh windows`, and on an Android phone. It ends with an error at a wrong picture.
- The same on one card of every NVIDIA generation, rented where there is none at hand: Volta (V100), Ampere (A40 or A100), Ada (L40S or RTX 40), Hopper (H100); Turing and Blackwell likewise. Look at the
  pictures and not only at the times: H100 and L40S were fast and wrong. On each card, with a new `--cache` folder, for clips of 1080p with 480 and 720 lines and of 4K: `bench model.gguf clip.bin --seconds 0`
  twice (kernels compiled, kernels from the cache), and both again with `--plain`. A job that stops at the first error is right when it is completed.
- For RIFE Kit: the installer test with a GPU, which also wants new frames: `app/window_test/test_package.py` without `--no-gpu`.

What no test shows:

- A GPU in a computer of one's own: `tools/nightly.py` runs the engine's tests and the films on it, and shows them on screens of 60 to 144 Hz. Its last table must be of the commit that is released, without failures.
- The speed of every level, for every device that the README has numbers of: `rife device.benchmark` twice, the first time only wakes the GPU up, and `tools/compare_runs.py`, which puts the numbers beside the best ones
  so far and fails if one got more than 3% worse.
- Somebody who has read none of this gets the packages and the README, and tries what it promises.

## 2. The first release, unsigned

- The engine first, with the workflow `release`. RIFE Kit follows with the workflow `kit` when it is ready.
- **you**: read the draft (Releases) and publish it.

An APK of the Kit is made on a computer of one's own (`docs/android.md`): put it, with `RIFE-Kit-<version>-mpv-sources-android.tar.xz`, into the draft as `RIFE-Kit-<version>-android-arm64.apk`, both with their lines in `sha256sum.txt`.

## 3. Apply to SignPath Foundation

- **you**: the form on https://signpath.org/apply. It wants the address of the repository, the download page, the license (Apache-2.0) and the policy (`docs/code_signing.md`).
- They may refuse a project that nobody knows yet: their terms ask for "a certain verifiable reputation" of programs that people download and start, and they do not discuss it. Stars, downloads and mentions help, so
  waiting some weeks after the first release can be better than applying on the first day.
- One question to put to them: the Visual C++ runtime in the packages (`docs/windows.md`).

## 4. When they accept

- **you**, at SignPath: two-factor login; a project `rife.cpp` with this repository, linked to the trusted build system GitHub.com; the artifact configurations `engine`, `kit` and `installer` from the folder
  `.signpath`; a signing policy `release-signing` with you as approver; a user for CI with the right to submit, and its token.
- **you**, on GitHub (Settings, Secrets and variables, Actions): the secret `SIGNPATH_API_TOKEN` and the variable `SIGNPATH_ORGANIZATION_ID`.
- Change the first paragraph of `docs/code_signing.md`, and take `unsigned` out of `site/src`.

## 5. Every release after that

Start the workflow with `draft`. It asks SignPath for the programs, and in the workflow `kit` a second time for the installer made from them; **you** confirm in SignPath within three hours, or the run fails and can be started again. Then publish
the draft. The portable zip is made from the signed programs. The configurations in `.signpath` follow SignPath's documentation and could not be tried without an account.

## The library for apps on Android

The release holds `rife-android` and `rife-media3`, each as `.aar`, `.pom` and `-sources.jar`. Apps get it from there by [JitPack](https://docs.jitpack.io/building/), which runs `android/jitpack.sh` when somebody asks for a tag or a commit the first time; the script takes the release of the version in `include/rife.h`.
No account is needed:

```
repositories { maven("https://jitpack.io") }
dependencies { implementation("com.github.playeriv65:rife.cpp:v<version>") }   // rife-android; `...:v<version>:media3@aar` is rife-media3
```

JitPack gets one package of the two: it cannot serve several of a repository with a dot in its name. It finds only what `mvn` installed and wrote into the log. After publishing a release, ask for
`https://jitpack.io/com/github/playeriv65/rife.cpp/v<version>/build.log`, which builds it, and put the new version into `android/README.md`.

Maven Central would also have it, for apps that take nothing else: **you** register at https://central.sonatype.com the name `com.playeriv65` (a TXT record of the domain) or `io.github.playeriv65` (by the login with GitHub) and make a GPG key. It asks for a signature of every
file and a `-javadoc.jar`, which may be a placeholder. What is published there stays for good.

# The site

https://rifecpp.playeriv65.com is static: `/` the page of rife.cpp, which leads to RIFE Kit, `/kit/` RIFE Kit in the browser, `/files/` packages and models under the names of their releases. The workflow `site` builds and copies it, and runs only when somebody starts it;
without the secrets below it says so and does nothing. Before the first release of RIFE Kit the page offers no packages. A file under `/files/` never changes and is never deleted; pages and catalog come after the files, and the pages change in one step.

By hand, with Flutter, Node 24, uv, web/dist (`web/README.md`) and `npm ci` in `site`:

```
gh release download models-20261223 --dir releases/models-20261223
gh release download models-20261226 --dir releases/models-20261226   # the demo, in AV1 and in H.264 for browsers without that
gh release download kit-v0.1.0 --dir releases/kit-v0.1.0   # once it is published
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

"Send report" in RIFE Kit sends to `server/reports.py`: one file for Python 3.11 or later without packages, behind the web server of the site. What is in a report and what people are told about it: [code_signing.md](code_signing.md#privacy).
A program that is built without an address has no button, so nothing is offered before the server answers.

## On the server (**you**, once)

1. A user without a password, a shell or rights, and the three files:

   ```
   sudo useradd --system --shell /usr/sbin/nologin rifereports
   sudo install -D -m 644 server/reports.py /opt/rife-reports/reports.py
   sudo install -m 644 server/rife-reports.service server/rife-reports.socket /etc/systemd/system/
   sudo systemctl daemon-reload && sudo systemctl enable --now rife-reports.socket rife-reports.service
   ```

   A web server in a container does not see this address of the computer. Give both a file in a folder that the container has, not one that is served, and `reverse_proxy unix//<the same file in the container>` in the Caddyfile:

   ```
   # sudo systemctl edit rife-reports.socket
   [Socket]
   ListenStream=
   ListenStream=<folder>/socket
   SocketMode=0600
   ```
2. Take the comment signs from the part `/report` of `site/Caddyfile` (or `site/nginx.conf`) and reload the web server. It must not write addresses down: Caddy keeps no log of requests unless told to.
3. Try it. The answer has a number, and `show` has the report:

   ```
   echo '{"format":1,"log":"a try"}' | gzip | curl --data-binary @- https://rifecpp.playeriv65.com/report
   ```
4. On GitHub (Settings, Secrets and variables, Actions, Variables) `RIFE_REPORTS_ADDRESS` with `https://rifecpp.playeriv65.com/report`. The next packages of the Kit and the next site have the button. `app/tool/build_android.sh` and
   `tools/ci.sh panel` take the same name from the environment, and the extension needs it for `app/tool/build_page.sh` and for `web/extension/build.mjs`.

A new `reports.py`: copy it again, `sudo systemctl restart rife-reports`. The reports are in `/var/lib/rife-reports`; leave the folder out of backups that are kept for longer than 180 days.

## Reading them

`alias reports='sudo -u rifereports python3 -I /opt/rife-reports/reports.py'` on the server (`env TZ=<zone>` before `python3` for times of another place); from elsewhere the same behind `ssh`.

| | |
|---|---|
| `reports list 50` | the newest 50, else 20: number, time, computer with browser, GPU, program, where it was sent, what the person wrote, the first error, milliseconds of every level that was timed |
| `reports speeds 50` | what speed tests found, apart from the reports, a line for each: time, GPU, driver, computer with browser, version, milliseconds of every level, whether the computer was quiet |
| `reports show K7Q2MX` | all of it; `reports show K7Q2MX log` the log alone |
| `reports table` | a line for every GPU with its driver: milliseconds per new frame at every level, 1080p and 4K, and whether the picture is right |
| `reports delete K7Q2MX` | when somebody asks for it |

It takes 10 reports per hour from an address, 500 per day and 1 GB in all, 512 KB each, and deletes what is older than 180 days: the numbers are at the top of the file.
