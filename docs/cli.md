# The program `rife`

Every operation is an action, defined once in the program: an id, one sentence, typed parameters, a risk, a run function. The command line, the panel (`app/`) and agents use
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
| `ffmpeg_missing` | 2 | neither `ffmpeg` nor `ffprobe` may be missing |
| `model_missing` | 2 | no model file, or not one this version reads |
| `no_device` | 2 | no GPU with Vulkan, or not the one asked for |
| `no_encoder` | 2 | nothing on this computer encodes the codec |
| `input_missing` | 1 | |
| `input_unreadable` | 1 | not a video, or damaged |
| `rate_reached` | 1 | the video has the wanted frame rate already, or a higher one |
| `output_exists` | 1 | |
| `output_unwritable` | 1 | |
| `disk_full` | 1 | |
| `device_failed` | 1 | out of memory, or the driver stopped |
| `wrong_picture` | 1 | `device.benchmark`: this GPU with this driver computes wrong pictures |
| `ffmpeg_failed` | 1 | the message has ffmpeg's own reason |
| `cancelled` | 1 | |
| `internal` | 1 | |

## Progress and cancel

```json
{"progress": 0.42, "remaining_s": 12.5}
```

`progress` goes from 0 to 1, at most ten lines per second; `remaining_s` is left out until it can be estimated.

Ctrl+C, SIGTERM and, with `--watch-stdin`, the end of standard input cancel: the ffmpeg processes are stopped, the unfinished file is deleted, the result is `cancelled`.
Windows has no signal that a parent could send, and a closed pipe also covers a parent that crashed.

An output file is written under another name in the same folder and renamed when it is complete.

## `rife actions`

```json
{"ok": true, "version": "0.1.0", "actions": [
  {"id": "video.interpolate", "description": "Raises the frame rate of a video with new frames.", "risk": "write",
   "parameters": {"type": "object", "required": ["input"], "properties": {
     "input": {"type": "string", "description": "video file"},
     "fps": {"type": "string", "default": "60", "examples": ["60", "2x", "4x"], "description": "..."},
     "device": {"type": "string", "default": "0", "values_from": "device.list", "description": "..."}}}}]}
```

`parameters` is a JSON Schema (`type`, `enum`, `default`, `minimum`, `maximum`, `examples`, `required`), as MCP takes it. `risk` is `read` or `write`; a write creates a file
and replaces one only with `--yes`. `values_from` names the action whose items are the allowed values. The panel draws its options from this: `enum`, `values_from` and `examples` become buttons, a
number without them a field. A new parameter appears in the panel without a change there.

## Actions

Actions named `*.list` return `{"ok": true, "items": [{"id": "...", "name": "...", ...}]}`; `id` is the value a parameter takes.

| action | further fields of an item |
|---|---|
| `device.list` | GPUs with Vulkan, the best one first; `uuid` stays the same when the order changes; `kernels`: `matrix 16x16x16` (or `64x64x16`) where the driver has matrix units that the kernels are written for, else `plain`, 1.4 to 2 times slower |
| `model.list` | `date` (`2026-12-20`), `unfinished`, `description`, `license`, `quality`: the values of the parameter `quality` for this model, empty if it has one speed. Beside `items`: `unreadable`, messages about files that this version does not read |
| `codec.list` | codecs this computer can encode, tried with a short encode: `encoder`, `hardware` |

`device.benchmark` plays film with 24 frames per second at `fps` (60) in the size `width` x `height` (1920 x 1080) for `seconds` (5) at every speed of `model` on `device`, frame after frame at its
time, without a video or a player. Its items, the fastest speed first: `frames` (new ones), `mean_ms`, `p90_ms`, `p95_ms`, `p99_ms` and `max_ms` per new frame with the copies to and from the GPU, `late` (0 to 1: the share of
new frames that took longer than a frame is shown), `gpu_mean_ms` (the part of the GPU).
Before that it computes one picture whose right values are in the model file. `check_db` says how close this GPU comes, 60 and more are usual; under 50 the action fails with `wrong_picture`. A model
file without these values is not checked, and `check_db` is left out.

`video.probe input` returns `width`, `height` (as shown: rotated, square pixels), `fps`, `duration_s`, `frames`, `codec`, `bits`, `size_mb`, `sound`.

The four writing actions take `input` and `output`. Without `output` the file goes beside the input under the input's name with an addition that says what was done. The container is that of the
input where it can hold the result (mp4, mov, m4v), else mkv. All return `output`, `frames`, `fps`, `duration_s`, `codec`, `size_mb`; a dry run returns the same as estimates and `expected_s`,
the time the work will take.

| action | parameter | default | |
|---|---|---|---|
| `video.interpolate` | `fps` | `60` | frames per second (`60`, `24000/1001`) or a multiple (`2x`) |
| | `model`, `quality`, `device` | `4.25.lite-exits`, `best`, first | `quality`: `fastest`, `fast`, `balanced`, `high` or `best`. Where a model has fewer speeds for the size of the video, the best ones keep their names and the names below them mean the fastest one |
| `video.slow_motion` | `slowdown` | `2` | the video takes this many times as long; examples 2, 4, 8 |
| | `sound` | `slow` | `slow` (same pitch), `keep` (plays at its own speed and ends early), `none` |
| | `fps` | that of the input | as above |
| | `model`, `quality`, `device` | | as above |
| `video.compress` | `codec` | `h264` | values from `codec.list` |
| | `quality` | `medium` | `high`, `medium`, `low` |
| | `size_mb` | | the file is at most this large; decides instead of `quality` |
| `video.cut` | `start_s`, `end_s` | whole video | |

`video.interpolate` and `video.slow_motion` keep the codec, the bit depth and the colour tags where this computer can encode them; else 8 bits, else another codec, which the result names. A source with changing
frame durations is followed by its time stamps; the result has a constant rate. Sound, subtitles and chapters are copied; slow motion drops subtitles and chapters, whose times would be wrong.
Cuts are not interpolated, and repeated frames are not computed again.

`video.cut` copies without encoding when the first frame is a key frame. Otherwise the picture is encoded again; the result has the encoded length as `encoded_s`, 0 for a plain copy. It also returns `key_frame_s`, the
last key frame at or before `start_s`: starting there needs no encoding.

`video.frames input start_s fps width height output` gives pictures of a video. Picture n is the one shown at `start_s + n / fps`, so a rate above that of the video repeats pictures, and two videos read
at the same rate stay in step. `fps` defaults to that of the video, `width` and `height` to its size; with all three given the first picture comes sooner, because the video is not examined first. `output` is a folder for PNG files, or `-`: raw RGBA, `width * height * 4` bytes per picture,
on stdout until the video ends or the reader closes; the result is then written to stderr. The panel uses it for the comparison and for the preview of a cut.

## Programs and files

`rife` looks for `ffmpeg` in `RIFE_FFMPEG` (path of the program; `ffprobe` is expected beside it), then beside itself, then in the folders of `PATH`; for models in the folder `models` beside itself. The panel looks for `rife` in `RIFE_PROGRAM`, then beside itself.
