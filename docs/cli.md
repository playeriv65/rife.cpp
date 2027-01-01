# The program `rife`

Every operation is an action, defined once in the program: an id, one sentence, typed parameters, a risk, a run function. The command line, [RIFE Kit](https://github.com/playeriv65/rife-kit) and agents use
the same list. The panel has no knowledge of ffmpeg, codecs or models; what it offers, the command line offers too.

```
rife <action> [name=value ...] [options]     rife video.interpolate input=clip.mp4 fps=60
rife actions                                 the actions with their parameters, as JSON
rife guide                                   the same for agents, as Markdown
```

| option | |
|---|---|
| `--progress` | progress on stderr, one JSON object per line and nothing else |
| `--dry-run` | returns the plan and writes nothing |
| `--yes` | an existing output may be replaced |
| `--watch-stdin` | cancels when standard input ends; for programs that start `rife` |

People have a [short form](#short-form) for the plain cases.

A value is everything after the first `=`, in UTF-8. The program never asks a question and keeps nothing between calls except caches.

## Result

One JSON object on stdout, also with `--dry-run`:

```json
{"ok": true, "output": "/home/a/clip_60fps.mp4", "frames": 600}
{"ok": false, "error": {"code": "output_exists", "message": "/home/a/clip_60fps.mp4 exists; use --yes to replace it"}}
```

Exit status: 0 done; 1 the action failed; 2 not run (wrong arguments, a program, model or device is missing). Codes stay the same between versions, messages do not:

| code | status | |
|---|---|---|
| `bad_argument` | 2 | unknown action, unknown or missing parameter, value outside its range |
| `curl_missing` | 2 | downloads need the program `curl` |
| `ffmpeg_missing` | 2 | neither `ffmpeg` nor `ffprobe` may be missing |
| `model_missing` | 2 | no model file, or not one this version reads; `model.download`: the catalog has no such model |
| `no_device` | 2 | no GPU with Vulkan (or CUDA) and no processor that can take its place, or not the one asked for |
| `no_encoder` | 2 | nothing on this computer encodes the codec |
| `input_missing` | 1 | |
| `input_unreadable` | 1 | not a video, or damaged |
| `dolby_vision_only` | 1 | the picture has only colours of Dolby Vision and would be wrong without its data: profile 5, and 10 and 20 without a compatible picture; nothing is written |
| `rate_reached` | 1 | the video has the wanted frame rate already, so every frame would stay as it is |
| `output_exists` | 1 | |
| `output_unwritable` | 1 | |
| `disk_full` | 1 | |
| `device_failed` | 1 | out of memory, or the driver stopped |
| `device_busy` | 1 | `device.tune`: other programs use the GPU, or its clock does not settle; nothing is changed |
| `wrong_picture` | 1 | the GPU that `device` names computes wrong pictures with its driver, or crashed at the check, with every kind of kernels. Without `device` the processor takes its place, if it can |
| `ffmpeg_failed` | 1 | the message has ffmpeg's own reason |
| `no_connection` | 1 | the server cannot be reached, refused, or stopped sending; the message has curl's own reason |
| `download_damaged` | 1 | what arrived is not the file of the catalog; it is deleted |
| `program_too_old` | 1 | the model needs a newer version of this program |
| `model_built_in` | 1 | the model came with the program and cannot be removed |
| `player_missing` | 2 | no player that this program knows is in the folder |
| `player_unsuitable` | 2 | the player cannot be set up; the message has the `reason` of `player.list` |
| `parts_missing` | 2 | what goes into players is not beside this program |
| `player_running` | 1 | a program of the player runs; it has to be closed first, nothing is changed |
| `not_set_up` | 1 or 2 | this program has changed nothing in the player |
| `setup_damaged` | 1 | the record of the setup or a copy of an earlier file is not what it was; nothing is changed |
| `player_failed` | 1 | `player.check`: the player did not start |
| `plugin_not_loaded` | 1 | `player.check`: the player has not loaded `rifecpp.dll`, which may be blocked or damaged |
| `no_new_frames` | 1 | `player.check`: the player made none; the message has its own reason |
| `cancelled` | 1 | |
| `internal` | 1 | |

## Players

New frames in a video player of the user (Windows). `player` is the folder of the player, the `id` of an item of `player.list`.

| action | |
|---|---|
| `player.list` | players in the usual folders, those that are installed and those that run; with `folder` only the ones in it. `name`, `kind` (`mpv_lazy`, `mpv`, `potplayer`, `mpc_hc`, `mpc_be`), `state`, `running`, `others`: scripts for new frames that its settings start with every video. Set up: `version` of this program that did it, and `setup` with `model`, `level`, `start`, `key`, `status_key` |
| `player.setup` | plugin, model, script, options and keys; for PotPlayer also VapourSynth and Python, and its settings. `known`: the `sizes` of `device.presets`, then a preset is the level that was measured on this computer |
| `player.restore` | the files are again what they were, byte for byte, and the settings of PotPlayer too |
| `player.check` | the player plays 12 made-up frames without a window: `new_frames`, `mean_ms`. PotPlayer cannot do that, so its script runs in the Python in its folder; that PotPlayer itself uses it shows only when a video plays |

`state`: `ready`; `set_up`; `update`, set up by an older version; `unfinished`, interrupted, `player.restore` takes it back; `needs` and `impossible`, with a `reason`: `vapoursynth` (this build has none), `plugin_folder` (no `vs-plugins`),
`settings` (no `portable_config`), `scripts_off` (`load-scripts=no`), `settings_in_file` (PotPlayer with an INI file), `setup_damaged`, `program_too_old`, `no_safe_way` ([players.md](players.md)).

With `--dry-run` `player.setup` and `player.restore` write nothing. Both return `changes`: `file`, `change` (`add`, `replace`, `edit`, `remove`, `restore`, `settings`: `file` is the key in the registry), of `edit` and `settings` the lines `added` and `removed`, and `changed_since` where somebody else has changed a file of ours, which is lost.

Only files in the folder of the player change, and of PotPlayer three values under `HKEY_CURRENT_USER\Software\DAUM\PotPlayerMini64\Settings`: `VapoursynthScript`, `VapoursynthUse`, and `AvisynthUse` if it is on. A script that the user has chosen there since stays. `RIFE_PLAYER_SETTINGS` names a JSON file to use instead of the registry. Before the first change a record and copies of the files of before go to `rife-kit`, of mpv in `portable_config`. In the file with the keys our lines stand between `# >>> RIFE Kit` and `# <<< RIFE Kit`; a key that has a function there is not taken. If a file cannot be written, everything is taken back.

## Progress and cancel

```json
{"progress": 0.42, "remaining_s": 12.5}
```

`device.presets` adds fields, each of which stays in all lines after the one that first has it:

| | |
|---|---|
| `kernels` | how far the driver is with compiling, counted: `{"360-4": [34, 34], "720-4": [20, 35], "720-5": [20, 39]}` are those done and needed for the levels that the presets are where nobody has timed the GPU. While the test picture is computed there is `test_picture` instead. A cached kernel is done at once |
| `timing` | the level that is being timed, or was the last one: `{"lines": 1080, "level": "720-4"}` |
| `sizes` | what is known so far, like `sizes` of the result: the levels that were timed, and a preset only when no other level can change it. A size with all its presets is over |

Where the result will not have everything of the video, the first line says so, before any work:

```json
{"progress": 0, "not_kept": ["alpha", "4:4:4", "12 bit"]}
```

`progress` goes from 0 to 1, at most ten lines per second; `remaining_s` is left out until it can be estimated.

Ctrl+C, SIGTERM and, with `--watch-stdin`, the end of standard input cancel: the ffmpeg processes are stopped, the unfinished file is deleted, the result is `cancelled`.
Windows has no signal that a parent could send, and a closed pipe also covers a parent that crashed.

An output file is written under another name in the same folder and renamed when it is complete.

## `rife actions`

```json
{"ok": true, "version": "0.2.4", "actions": [
  {"id": "video.interpolate", "description": "Gives a video another frame rate, higher or lower, with new frames for the times that it has none for.", "risk": "write",
   "parameters": {"type": "object", "required": ["input"], "properties": {
     "input": {"type": "string", "description": "video file"},
     "fps": {"type": "string", "default": "60", "examples": ["23.976", "24", "25", "29.97", "30", "50", "59.94", "60", "2x", "4x"], "description": "..."},
     "device": {"type": "string", "default": "0", "values_from": "device.list", "description": "..."}}}}]}
```

`parameters` is a JSON Schema (`type`, `enum`, `default`, `minimum`, `maximum`, `examples`, `required`), as MCP takes it. `risk` is `read` or `write`; a write creates a file
and replaces one only with `--yes`. `values_from` names the action whose items are the allowed values. The panel draws its options from this: `enum`, `values_from` and `examples` become buttons.
A new parameter with such values appears in the panel without a change there, unless it is
`"advanced": true`: `off`, `output_filter` and `arithmetic` of the actions that make frames, for people who study the engine ([levels.md](levels.md)), and `backend`: `vulkan`, or `cuda` for NVIDIA GPUs
([cuda.md](cuda.md)), also a parameter of `device.list` and `device.describe`; `device` then is a GPU of that list.
The advanced option `npu_wait` controls how the GPU waits for the [NPU](hexagon.md) when they share memory. Use `event` (default) for speed or `semaphore` to let other GPU work run between batches.

## Actions

Actions named `*.list` return `{"ok": true, "items": [{"id": "...", "name": "...", ...}]}`; `id` is the value a parameter takes.

| action | further fields of an item |
|---|---|
| `device.list` | GPUs with Vulkan, the best one first, and the processor as `cpu` if it can compute ([cpu.md](cpu.md)). The first item is what is taken where no `device` is given: the processor only comes first if no GPU runs the engine, and a line on stderr then says so. Or with `backend=cuda` those of CUDA in its order; `uuid` stays the same when the order changes; `kernels`: `matrix 16x16x16` (or `16x8x16`, `64x64x16`) where the driver has matrix units that the kernels are written for, else `plain`, which takes 1.2 to 1.5 times as long; `plain fp32` without fp16; also the slower ones where faster ones have failed ([vulkan.md](vulkan.md#is-the-picture-right)) |
| `model.list` | `date` (`2026-12-20`), `unfinished`, `description`, `license`, `levels`: what this model has, a list of `lines` (1080, 1440, 2160: frames up to this size), `all` levels, the `automatic` ones among them that are taken without being named, and `smooth`, `balanced`, `quality`: the levels that the presets are without a speed test; more [below](#models). Beside `items`: `unreadable`, messages about files that this version does not read |

`device.describe device=0` says what a GPU is and how the engine runs there: the fields of its item in `device.list` and

| | |
|---|---|
| `kind`, `vulkan`, `memory_gb` | `discrete`, `integrated`, `virtual`, `cpu` or `other`; version; of a GPU in the processor what the system lets it have |
| `runs`, `missing` | whether the engine runs there, and if not, the exact features that its driver lacks |
| `features` | `id`, `name` in plain words, `technical` name, `value` (size or kind), `present`, and `use` by this version on this GPU: `needed` (does not run without), `used`, `on_request` (with an option such as `arithmetic=int8`), `not_used`. The ids: `fp16`, `fp16_storage`, `matrix`, `matrix_int8`, `cubic`, `on_chip`, `subgroups`, `timestamps`; on Android also `dsp`, the NPU, with `why` where it has failed and the GPU computes alone |
| `checks` | the test pictures that this version has computed there with the present driver, the oldest first; left out if there are none. `model` with its date, `kernels`, `result`: `right`, `wrong`, `failed` (the driver gave an error) or `unfinished` (the program ended meanwhile, perhaps by a crash of the driver, or it still runs); with a DSP beside the GPU, `matrix 64x64x16 + Hexagon v81 1f3a5c7e`, also `not started` and `lost` (it stopped while it computed); `db`, and `detail`: the error, or from which part of the network on it is wrong: `wrong from block.1 on: picture 72.8, features 58.3, block.0 57.8, block.1 3.1, ...`, the right values in dB of the errors, usually above 33 |
| `tuned` | `current`: whether what `device.tune` has found is used, `false` after another driver or version; `items`: as `device.tune` returned them. Left out before it has run |

`device.try device=0` computes the test picture of `model` where it is new to the GPU, and finds the fastest kernels with which it is right ([vulkan.md](vulkan.md#is-the-picture-right)). Nobody has to call it: every action that computes frames does so
first, in a process of its own. The driver may crash or hang meanwhile: then this program ends without a result, after `seconds` (120) at the latest, and the next call goes on from there. It returns the item of the GPU as in `device.list`.

`device.tune device=0` finds the fastest way for every layer of `model` on this GPU, for 1080p and 4K, and keeps it: every program of this user computes with it, until driver or version change ([vulkan.md](vulkan.md#tuning)). The
pictures are then rounded differently than before, 63 to 74 dB between both ([measured](vulkan.md#tuning)). It keeps the GPU busy, so close games and videos before, and plug a laptop in; if other programs use the GPU all the same it fails with `device_busy`. Whoever fails or is cancelled has changed nothing. Its
items: `width`, `height`, `level`, and `before_ms` and `after_ms`, the work of the GPU for a new frame without copies; both are the same where nothing is gained. `device.untune` forgets the result.

`device.rates device=0` measures for a few seconds what the GPU reaches in kernels that do one thing only (those of `bench/probe`); what it does not have is left out.

| | |
|---|---|
| `read_gb_s`, `write_gb_s`, `copy_gb_s` | its memory, 64 MB; a copy counts both directions |
| `fp16_tflops`, `fp32_tflops` | multiply-adds in plain arithmetic, two operations each |
| `matrix_tflops`, `matrix_int8_tops` | the matrix step of the engine with its operands in registers |
| `gsamples_s` | billion bilinear samples per second, RGBA with 8 bits |
| `megahertz` | clock in the plain fp16 arithmetic, where the driver tells it |

`device.benchmark` measures new frames per second at each level of `model` on `device`, at `width` × `height` (1920 × 1080). It warms up for `seconds` (5), then counts finished frames for that long. For runs of 5 seconds or longer it finishes at least 240 frames per level. Each call makes one frame halfway between two prepared 8-bit 4:4:4 pictures. The GPU keeps both inputs and the result. The benchmark prepares the commands before warm-up. Each timed call submits them and waits for completion. With Hexagon this test requires direct shared memory and the default event wait. The clock runs continuously from before the first call through completion of the last, including gaps between calls.

A separate test runs 24 fps film at the requested output `fps` (60) for `seconds` per level, with copies and without a player. The fastest level comes first in `items`.

| field | meaning |
|---|---|
| `level` | its name, such as `720-5` |
| `fps` | new frames per second at full speed |
| `full_speed` | `fps`, completed `frames` and elapsed `seconds` in the timed interval. FPS is rounded to an integer, seconds and milliseconds to two decimal places |
| `frames` | new frames in the playback test |
| `mean_ms`, `p90_ms`, `p95_ms`, `p99_ms`, `max_ms` | per new frame, with the copies to and from the GPU |
| `late` | 0 to 1: the share of new frames that took longer than a frame is shown |
| `cpu_mean_ms` | the part of these times that is not work of the GPU: copies and waiting. Large on a busy computer |
| `gpu_mean_ms`, `gpu_p95_ms`, `gpu_p99_ms` | work of the GPU for a new frame when it never waits. Measured before the rest for half of `seconds`, in five rounds with the levels in turn, so that a change of the clock meets all of them. It is the mean over the new frames between the same two source frames, because the first of them pays for what the others share |

`first_picture_ms` beside `items` is what the first use costs: from opening the network until the first new picture of the best level is there, with an empty cache of kernels; left out where the fastest kernels have failed. A driver may have a cache of its own; NVIDIA's
is off with `__GL_SHADER_DISK_CACHE=0`.

The GPU timing for presets and the `gpu_*_ms` fields keeps the GPU busy until its times stay the same, and only then begins to count: after a pause the clock rises in steps. `settled` beside `items` is false
where they never did, because other programs used the GPU; the times may be too long then. In the result of `device.presets` it is false only if that may have changed a preset: a level's times did not stay the same,
two looks at it found the same, and one of the limits for the presets lies between the times of its quick new frames (10%) and its slow ones (P99). With `extent=brief` it is as beside `items`.

`gpu_mhz` holds an Adreno GPU at a clock, as a player on a phone does (`rife_options.gpu_megahertz`); other GPUs take no notice of it.

A level keeps up if `gpu_p95_ms` is well below the time per new frame, 20.8 ms for the 48 new ones per second of 24 to 60. The other times do not tell that: a GPU that rests between frames lowers its clock, and
then even the fastest level takes long.

`device.presets` finds out what the presets `smooth`, `balanced` and `quality` are for `model` on `device` ([levels.md](levels.md)), in ten to thirty seconds. It times only the levels that it has to, at full load. With `extent=brief` it looks
at 1080p only and for a shorter time, two seconds with kernels that are compiled: enough to see whether the GPU is still as fast as it was.

| | |
|---|---|
| `cpu_mean_ms` | as above, for 1080p; not with `brief` |
| `settled` | as above |
| `rates` | `read_gb_s`, `fp16_tflops` and `megahertz` as above, at this moment; not with CUDA |
| `sizes` | for frames of 1080, 1440 and 2160 lines, each with `lines`, `items` and `presets` |
| `items` | the levels that were timed, in that order: `level`, `gpu_mean_ms`, `gpu_p99_ms` of a new frame |
| `presets` | for film shown at `fps` 60 and 120: the levels `smooth`, `balanced` and `quality`, and `keeps_up`: false if even the fastest level has not enough time |

With `known`, `sizes` of an earlier result as JSON, nothing is timed: the result has these `sizes` with the presets that the times in their `items` lead to. A level that was not timed then is not considered.

A player hands the level on as `max-720-5`: from this one down, whatever the GPU keeps up with.

Without `device`, `device.benchmark` and `device.presets` use what every other action would: `device` of the result is its name, and `processor` says whether it is the processor.

Whatever makes frames computes one picture first when a model is new to a GPU, its driver or this version of the program; its right values are in the model file. `check_db` says how close this GPU came, 60 and more are
usual. Under 50 the kernels without matrix units are tried, which `kernels` of the result then names, and if those are wrong too the processor computes, or, with `device` given, the action fails with `wrong_picture` ([vulkan.md](vulkan.md)). A model file without these values is
not checked, and `check_db` is left out.

### Models

`model.list` asks nobody and lists the models on this computer. With `which=all` it also has those of the catalog, [models/models.json](../models/models.json), which it reads from https://rifecpp.playeriv65.com, else from GitHub. Where both
fail it takes the copy in the program and says why in `not_refreshed`. Nothing else goes on the network but `model.download`.

| field of an item | |
|---|---|
| `state` | `built_in`: beside the program; `installed`: downloaded; `update`: on this computer, and there is a later one; `available`; `needs_newer_program`: can be downloaded by a later version of this program only |
| `file`, `levels` | of models on this computer |
| `removable` | the user downloaded it |
| `size_mb`, `tags` | tags as in the catalog: `recommended`, `unfinished` |
| `name` | as the catalog has it, else as in the file |
| `descriptions` | by language, `en-US` and `zh-CN` |
| `available_date` | of the later one |
| `needs_version` | of this program, for what it cannot run |

`model.download model` takes an `id` and returns `output`, `date` and `size_mb`. The file is compared with size and SHA-256 of the catalog before it gets its name; the site, GitHub and the mirrors of the entry are tried in turn, each when the one before does not answer for 5 seconds or has another file. A later version of a model has the same
id and a later date; the later one of two is used, so an update of the model that came with the program lies beside it. With `--yes` an older download is replaced.
`model.remove model` deletes a download and returns its path as `output`; it needs no `--yes`.

Downloads go to the folder of the user that all programs with rife.cpp share: `%LOCALAPPDATA%\RIFE Kit\models` or `$XDG_DATA_HOME/rife-kit/models` (`~/.local/share`); in the portable folder of RIFE Kit to `user/models`. `RIFE_CATALOG` has other addresses for the catalog, separated by spaces; copies of the files of releases are looked for beside the first. They use the
program `curl`, on Windows that of the system with the proxy of the system settings (not a script for it); elsewhere `https_proxy` counts.

`video.probe input` returns `width`, `height` (as shown: rotated, square pixels), `fps`, `duration_s`, `frames`, `codec`, `bits` (per sample, as the file has it), `size_mb`, `sound`.

The writing actions take `input` and `output`. Without `output` the file goes beside the input under the input's name with an addition that says what was done. The container is that of the
input where it can hold the result (mp4, mov, m4v), else mkv. All return `output`, `frames`, `fps`, `duration_s`, `codec`, `size_mb`; a dry run returns the same as estimates and `expected_s`,
the time the work will take. `video.interpolate`, `video.compare` and `video.slow_motion` also name what was used: `level` (`720-5`), `device`, `processor` (whether that is the processor and no GPU) and `encoder` of ffmpeg. `not_kept` lists what of the video the result does not have: `alpha`, `4:4:4` or `4:2:2` (the result has less colour), the depth such as `12 bit`, `HDR metadata` (mastering display, MaxCLL and MaxFALL: ffmpeg writes them from 9.0 on), `HDR10+` and `Dolby Vision` (data that change with the picture; what is left is the HDR10, HLG or SDR picture that they belong to), `subtitles`. Without `--progress` a line
on stderr says it before the work begins.

| action | parameter | default | |
|---|---|---|---|
| `video.interpolate` | `fps` | `60` | frames per second (`60`, `24000/1001`; `23.976`, `29.97` and `59.94` mean the exact ones) or a multiple (`2x`). Higher or lower than that of the video: every frame of the result is the one of its time, new where the video has none, and the length stays |
| | `format` | `source` | `source`: below; `editing`: ProRes 422 HQ with 10 bits in a `.mov` file (or `.mkv`, if `output` says so), compressed sound as PCM with 24 bits, PCM as it is. Large, about 220 Mbit/s for 1080p with 30 frames per second |
| | `model`, `level`, `device` | `rife-4.25-lite-enhanced`, `quality`, first | `level`: `smooth`, `balanced` or `quality`, at 1080p 360-4, 720-4 and 720-5; or the most lines that the network sees and how many of its blocks run: `720-5`, `full-5` ([levels.md](levels.md)). A size of video without that level takes the best one that is no larger |
| `video.compare` | as above, and `right` | `film` | the left half as `video.interpolate` makes it, a line, and in the right half at every moment the nearest frame of the video (`film`), or new frames by optical flow (`dis`) or motion compensation in blocks (`memc`; [vulkan.md](vulkan.md), "Two other methods beside the network"). Without visible loss, so about 45 Mbit/s at 1080p; 8 bits as H.264. RIFE Kit makes its demo with it |
| `video.slow_motion` | `slowdown` | `2` | the video takes this many times as long; examples 2, 4, 8 |
| | `sound` | `slow` | `slow` (same pitch), `keep` (plays at its own speed and ends early), `none` |
| | `fps`, `format` | that of the input, `source` | as above |
| | `model`, `level`, `device` | | as above |
| `video.speed` | `curve` | | [below](#speed-curves) |
| | `from`, `to` | the whole video | seconds of the video, between which the result lies |
| | `sound` | `follow` | `follow` (with the picture, same pitch), `none` |
| | `fps`, `format`, `model`, `level`, `device` | as `video.slow_motion` | |

The result has the codec, the colour tags and the HDR metadata (mastering display, MaxCLL and MaxFALL) of the video. More than 8 bits become 10: where nothing on this computer encodes them with that codec, with H.264, HEVC, AV1 or VP9, and if none does, as ProRes. Only then, or
where the file named by `output` cannot hold ProRes, are they 8. ProRes, DNxHD, CineForm and uncompressed 4:2:2 become ProRes 422 HQ. A source with changing
frame durations is followed by its time stamps; the result has a constant rate. Sound, subtitles and chapters are copied (mp4 and mov hold only subtitles that come from such a file); `video.slow_motion` and `video.speed` drop subtitles and chapters, whose times would be wrong.
Cuts are not interpolated, and repeated frames are not computed again.

### Speed curves

```
rife video.speed input=jump.mp4 curve="0:1 2:0.25 4:1" fps=60     normal speed, a quarter of it after 2 s, normal again from 4 s on
rife video.speed input=jump.mp4 curve=hero from=12 to=16
rife video.speed input=jump.mp4 curve=curve.json                  {"points": [[0, 1], ["50%", 0.25], ["100%", 1]]}
```

A point is `time:speed`. The time is one of the video, in seconds from `from` on or in percent of the part that is used; `0.25` is a quarter of the normal speed, `2` twice, from 0.05 to 20. Before the first point and after the last one the speed stays. Between
two points it changes smoothly and never leaves their range; to hold a speed, give it two points. The curve is that of the logarithm: from 1 to 1/4 as from 1 to 4.

| shape | points |
|---|---|
| `hero`, into slow motion and back | `30%:1 42%:0.25 58%:0.25 70%:1` |
| `bullet`, the same between fast parts | `25%:3 42%:0.25 58%:0.25 75%:3` |
| `jump`, over a part in the middle | `40%:1 50%:6 60%:1` |
| `ease_in`, out of slow motion | `0%:0.25 50%:1` |
| `ease_out`, into slow motion | `50%:1 100%:0.25` |

Where the speed is above 1, frames of the video are left out, and one that is at most a tenth of a frame from the wanted time is shown as it is. Everywhere else frames are new.
The video is read from its beginning, also with `from`.

Sound is put together from pieces of 21 ms and is at most 19 ms of the video away from the picture. Down to about half speed little is lost. At a quarter, speech is drawn out and sounds metallic, and a short sound such as a drum or a clap is heard several times; below that it is
an effect rather than sound, and `sound=none` with music is usually better. Above twice the speed syllables are missing. AAC with 192 kbit/s, or PCM with 24 bits where the video becomes ProRes; 48 kHz.

Programs that build on this repository find the curve in `src/core/speed_curve.h`, which needs only the standard library.

| action | parameter | default | |
|---|---|---|---|
| `images.interpolate` | `input`, `output` | | folders. Of the input the files that end in png, jpg, jpeg or webp count, in the order of their names; the output is made if it does not exist |
| | `count` | twice as many | pictures to write. Picture i, from 0 on, is the one at i * N / count between the N of the input; from the last one on it stays the same |
| | `names` | `%08d.png` | the number starts at 1; the end says the format |
| | `webp_quality` | `100` | of WebP files; 100 is without loss |
| `images.between` | `first`, `second`, `output` | | files of the same size |
| | `time` | `0.5` | |

They take `webp_quality`, `model`, `level` and `device` too, return `output` (and `frames`), and need no ffmpeg. Pictures are RGB with 8 bits. In a folder nothing is computed across a cut.

`video.frames input start_s fps width height output` gives pictures of a video. Picture n is the one shown at `start_s + n / fps`, so a rate above that of the video repeats pictures, and two videos read
at the same rate stay in step. `fps` defaults to that of the video, `width` and `height` to its size; with all three given the first picture comes sooner, because the video is not examined first. `output` is a folder for PNG files, or `-`: raw RGBA, `width * height * 4` bytes per picture,
on stdout until the video ends or the reader closes; the result is then written to stderr. The panel uses it for the comparison.

## Short form

```
rife -i clip.mp4 -o out.mp4            twice the frames per second; -r 60: 60 frames per second
rife -i frames/ -o out/                twice the pictures
rife -0 a.png -1 b.png -o middle.png   the picture between two
```

The letters are those of [rife-ncnn-vulkan](https://github.com/nihui/rife-ncnn-vulkan) with the same meaning, so that a program that starts that one can start this one: the same file names, numbers, times, lines
(`-v`: `a b time -> c done` on stderr) and exit status, 0 or 255. `tests/test_letters.py` compares both on the same folder. `rife -h` lists them; `--help` does it on stdout with status 0, `--version` prints the version.

| | rife-ncnn-vulkan | here |
|---|---|---|
| `-i` with a video, `-r rate` | - | new |
| `-m` | folder with files for ncnn | a name from `model.list` or a GGUF file. `rife-v4.25-lite` means `rife-4.25-lite-enhanced`; any other name too, with a line on stderr |
| `-n`, `-s` | only with models of version 4 | always |
| `-g` | `-1` is the CPU, `0,1` are two GPUs | `-1` is the processor too ([cpu.md](cpu.md)); of several the first one is used, with a line on stderr |
| `-j` | threads | no effect |
| `-u` | motion at half the size | `level=1080-5`: a smaller picture for the network where the video is larger than that |
| `-x`, `-z` | averages of several runs | no effect, with a line on stderr |
| `-q`, `-l` | in TNTwise's fork: quality of WebP, list of GPUs | the same |
| `-o` with a folder that does not exist | 255 | the folder is made |
| other files in the folder, damaged pictures | crash | left out; 255 |
| cuts in a folder | mixed | the picture before the cut stays |

It is another way to write the actions `video.interpolate`, `images.interpolate` and `images.between`, with one difference: it replaces files that exist. The source itself is never replaced, also not with `--yes`.

## Programs and files

`rife` looks for `ffmpeg` in `RIFE_FFMPEG` (path of the program; `ffprobe` is expected beside it), then beside itself, then in the folders of `PATH`; for models in `RIFE_MODELS` or the folder `models` beside itself, and in that of the user ([above](#models)). The panel looks for `rife` in `RIFE_PROGRAM`, then in the folder `tools` beside itself.
