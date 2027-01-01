# Measuring

```
cmake -S . -B build -DRIFE_BENCH=ON && cmake --build build            bench and probe for this computer
cmake -S . -B build-win -DRIFE_BENCH=ON -DCMAKE_TOOLCHAIN_FILE=cmake/zig.cmake -DRIFE_TARGET=x86_64-windows-gnu      for Windows, on Linux
cmake -S . -B build-phone -DRIFE_BENCH=ON -DRIFE_CLI=OFF -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-35 \
      -DCMAKE_TOOLCHAIN_FILE=$ANDROID_NDK/build/cmake/android.toolchain.cmake

python bench/clip.py models/rife-4.25-lite-enhanced-20261223.gguf video.mp4 --size 1920x1080 --out clip.bin     two frames, and what PyTorch computes between them; --off 4 for bench --off correction
build/bench models/rife-4.25-lite-enhanced-20261223.gguf clip.bin --kernels       is the output right, how long does a frame take, where does the time go
build/bench_cuda models/rife-4.25-lite-enhanced-20261223.gguf clip.bin --kernels  built with -DRIFE_CUDA=ON: the same for the engine for CUDA
build/probe                                                           what the GPU can do: arithmetic, matrix steps, memory, sampler
build/bench model.gguf clip.bin --beside memc                        built with -DRIFE_OPPONENTS=ON: how long the methods take that RIFE Kit compares with, `dis` and `memc`
python bench/budget.py log --probe probe.log --cache 6                how busy each kernel keeps memory, cache, matrix units and sampler (6: MB of the last cache)
```

Use `--wall` for the same submission-to-completion timing on the GPU alone as with the DSP. `slow` counts frames taking at least 1.8 times the case median.
Use `--wall --gpu-only` for the baseline. A shared DSP submission reports its total wall time. For GPU-only and staged execution, `gpu_ms` sums GPU timestamp intervals, one per submission. `fence_ms` measures CPU time blocked in the waits,
including GPU execution during those waits. Do not add it to `gpu_ms`. `dsp_call_ms` includes `cpu_copy_ms`, DSP worker time through the final output DMA
(`dsp_ms`) and the remaining host and FastRPC overhead. These times are per timed frame, excluding warmup.
On Android, `--wall` reads the system GPU frequency once per frame, rotating through the submissions. Only samples with the GPU fence still pending
after the read count towards `mhz_samples`, `mhz` (median), `mhz_min` and `mhz_max`. Missing readings yield `mhz: null`.

Playback on an Android phone, GPU alone or with the DSP (build with `-DRIFE_HEXAGON=ON`, docs/hexagon.md):

```
./bench model.gguf clip.bin --play 24 --seconds 60            with librife_dsp_v*.so beside it; --gpu-only, --corner <0-6>
SCREEN=<package/activity of a black screen> setsid nohup sh ./energy.sh cases.txt 28 > energy.log &         waits until the charger is unplugged, 13 cases of 28 s take 15 minutes
python bench/energy.py energy.log
```

On the phone's screen, with its decoder, nothing installed (docs/android.md):

```
bench/screen/build.sh build-phone out && cp build-phone/librife_dsp_v*.so model.gguf film.mp4 out/ && adb push out/. /data/local/tmp/screen/
adb shell sh /data/local/tmp/screen/show.sh film.mp4 40 24 --model model.gguf --level 720-5 --mhz 700      --again: as many pictures, but no network
```

`./clock model.gguf` on the phone: does the GPU stay at the clock that it was asked for when another program uses it (docs/android.md, "The clock").

`./buffers model.gguf` on the phone: is a frame in a buffer of the system the one that the library puts into memory, upright and turned.

The list before a release, on the phone's battery: `python bench/check_phone.py build-phone out model.gguf clip.bin film.mp4 film4k.mp4`.

A phone or tablet that nobody has tried: `bench/test_device.sh pack` makes a folder with one command for its owner (docs/hexagon.md).

As an ordinary app, to see what a phone allows one (docs/android.md): `bench/app/build.sh build-phone model.gguf clip.bin bench.apk`; how to start it is in that file.

On an iPhone (`bench/iphone`): `.github/workflows/iphone.yml` makes an `.ipa` without a signature, which the owner of the phone signs with an own Apple ID. One screen, no network, no sound:

- "Speed test": 720-5, 720-4, 480-4 and 360-4 at 1080p, 300 frames each after the times have settled, the picture against PyTorch, and how long the kernels take the first time and again.
- "Variants": sums in fp16 against fp32, layer by layer, six ways to cut the convolutions, then `--tune`.
- "Open kernels", "Paste kernels", or the share sheet of another app: a text in Metal's language, whose kernels take the places of those of the same name. To begin with there is `kernels.metal` in the app (`conv.metal` and
  `encoder.metal` with their headers). Lines `// bench 720 --source text.metal --level 720-5 --end-to-end 200 --cut 4,2,4` in it say what to run: the clip (720, 480 or 360) and options of `bench`; without such lines all four levels are timed with it and without.
- "Share" and "Copy" give a summary and the lines of `bench`.

In a device farm, on iPhones of somebody else: `bench/iphone/tests.sh` packs the same app with tests that Xcode runs in it (`tests.mm`), as a `.zip` for Firebase Test Lab. The workflow makes it too, artifact `tests`, and tries it in
the simulator. It is signed without an account, ad hoc: Test Lab signs again. A run takes 40 minutes (`RIFE_MINUTES` in the environment of the tests), has the pictures of all levels first, then their times, the variants, and a steady load last,
and says everything three times: in the output of the test, lines with `RIFE` in front, in the log of the system, and in attachments. A case that crashes or takes too long costs only itself.

    gcloud firebase test ios run --type xctest --test rife-test.zip --device model=iphonese3,version=26.3 --xcode-version 26.2 --timeout 45m --no-record-video

## A phone that is far away

`bench/lab` is an app that works through a list of cases by itself, for a phone in somebody else's hands or in a farm such as Firebase Test Lab. It never uses the GPU: every case is a program of its own with a limit of time, so that a
driver that crashes or hangs costs one case, and after each one its output is on the disk and in the system's log. `bench/lab/cases.txt` is the list: facts about the GPU; the picture and the time of every level; if a picture is wrong,
which kernel and what helps, and the first other way that is right stands in for the usual one from there on; then other ways to compute the same; the time to compile; the same first case again; and frames without a pause until 40 minutes are over.
`prove.txt` has cases that crash and hang on purpose, to try the app itself. `search.txt` times the levels, and lets the GPU look for faster ways to compute them, in 40 minutes.

`bench MODEL CLIP --plain --search 780 --found f` is that search, for any GPU without matrix units (`bench/lab/search.h`): maps in buffers or images, read directly or through images over the buffers, and the size of the waves for the whole network first; then layer by layer, the most
expensive one first, the shape of the kernel (rows and channels per lane, `bench/lab/shaders/any.slang`), its arithmetic, the order of its loops, groups and waves. A way that writes another map than the engine's own is left out. The same work again and
again tells how much slower the GPU has become by its heat, and the search waits for it. In the end the network made of the best ways runs in turn with the usual one. `f` has what was found, for `--found f` in every other
measurement, and `f.jsonl` all that was tried: started again, a search that the driver ended goes on behind the way at which it did. The search ends itself (status 3) when a driver takes more than 30 s for one way, and leaves that way out when it is started again. `in_images` is what a layer would take with its maps in images, which the engine has for the full-resolution block only.

```
cmake -S . -B build-phone ... -DRIFE_BENCH=ON -DRIFE_CLI=ON -DANDROID_PLATFORM=android-28      as above, for Android 9 and later
python bench/lab/scene.py scene                                                                   two made-up frames
python bench/clip.py model.gguf 'scene/%d.ppm' --lines 720 --cases bench/lab/cases.txt --out data/hd720.bin                   hd360: --lines 360 --blocks 4; hd720_off, hd360_off: also --off 4
bench/lab/build.sh build-phone data lab.apk                                                       data: these four and model.gguf
                                                                                                  with web/dist in data/web (web/README.md) also the engine for browsers, in a WebView
adb install lab.apk && adb shell am start -n rifecpp.lab/.Lab --ei scenario 1                     2: prove.txt, 3: search.txt; --es only 'facts|time_.*': these cases only
adb pull /sdcard/Android/data/rifecpp.lab/files/lab && python bench/lab/table.py lab
gcloud firebase test android run --type game-loop --app lab.apk --scenario-numbers 1 --timeout 45m --device model=...,version=... --no-record-video --no-performance-metrics \
  --directories-to-pull /sdcard/Android/data/rifecpp.lab/files/lab
```

The limits are for the picture of that scene. A clip with thin lines or a fine grid falls below 55 dB with the rounding of fp16 alone.

### Checking every output

Make the clips again with the exact model being tested. `clip.py` writes full fp32 reference pictures for both directions and the times used at 24 and 30 fps.
`--cases` also covers the different filters and sizes of the lab's end-to-end cases. A reference check requires 55 dB on **each** plane.
With old clips or other settings a missing reference is reported as `repeats only`. DIS and MEMC have no network reference.

Outside `--end-to-end`, the Vulkan benchmark samples 128 words in each plane after every output, before the next one overwrites it. All samples of a submission are read at its existing fence.
This catches changes at the sampled positions. A local error elsewhere can go unseen. A fixed GPU program must repeat those bytes exactly for the same ordered pair, time and level.
The DSP and newly tuned kernels may round differently, so those runs allow one 8-bit code of difference (scaled for higher bit depths).
`checked` includes warmup. `first_wrong` is one-based, zero for no error. Each inclusive span in `wrong_runs` gives its largest code difference and whether the following
output recovered (`null` if the run ends with the last output). On a failed first picture, `--soak` rechecks the full picture when the samples change.

For `--wall` and `--play`, a failed reference or repeat check marks the timing with `picture_wrong: true`. The case still runs to completion and returns failure.
For a shared run of an fp16 luma model, set `RIFE_WRONG_MAP` to the destination file and put `stages.bin` in the working directory to save the first wrong map.
Each reference in `stages.bin` has a line `lines last_block older_slot count` and that many fp32 values from `tools/check.py`'s `Watched.stages()`, for the clip's input
pair in that order. The bench compares both encoder slots and the stages of the flow at the same 48 places as the model check. The dump contains the first stage
below 25 dB or the output planes if every sampled stage passed. Each plane starts with a line `name slot component width height bytes_per_texel` followed by tightly
packed rows (fp16 for network maps, the clip's sample format for output planes). A block holds flow then mask. The bench reads the submission that failed, without a replay.

### A borrowed Android phone

Build the arm64 benchmark with Hexagon enabled. Put the model and its 1080p clips `hd360.bin` and `hd720.bin` in `data`.

```
bench/lab/build.sh build-phone data soak.apk --soak
adb install --no-incremental soak.apk
adb shell am start -W -n rifecpp.soak/rifecpp.lab.Lab
# After the black activity closes
adb pull /sdcard/Android/data/rifecpp.soak/files/lab soak-results
python bench/lab/table.py soak-results
adb uninstall rifecpp.soak
```

The app allows ten minutes. The GPU runs 360-4, 720-4 and 720-5 for 120 seconds each at full speed in plain fp16, then the GPU and Hexagon run 360-4 together
where available. Finally 60 fresh processes each run ten GPU frames at 360-4. Check `results.jsonl` for skipped or timed-out cases.
GPU-only `check_percent` divides the sum of the sampling dispatch time and CPU comparison time by network GPU time. It excludes the initial full reference download and comparison.

`bench` without arguments lists its options. `phone.sh` and `pc.sh` copy the programs to a phone or a Windows computer, run them there and bring the log back; their settings
are in `.env.example`.

- `bench MODEL CLIP --levels 60` prints a line for every level that the network can have at the size of the clip.
- `bench MODEL CLIP --end-to-end 100000 --at-most 5 --level 720-5` checks the full picture before warm-up and after timing. Include the reference at t = 0.5 for this level.
  Both inputs and the older frame’s features are on the GPU. The benchmark records the commands once. Each submission encodes the newer input and produces one new frame.
  After 5 s of warm-up, it submits and waits for one frame at a time. It stops after 100000 frames or after both 5 s and 240 frames, whichever comes first.
  `fps` divides completed `frames` by elapsed `seconds`, including gaps between submissions. `end_to_end` gives the mean and percentiles in ms from submission to completion.
  On the GPU alone, a separate run of 20 frames supplies GPU timestamps. With Hexagon, replay needs shared memory and events. Each submission resets the events and words
  used to signal between the GPU and the DSP.
- `mhz` is the GPU clock. Where there is no cycle trace, Android frame timings use a system reading just after the last frame of each interval
  ([docs/android.md](../docs/android.md)). Interleaved exits share that reading. Individual samples without a trace have no clock.
  If the shell or app cannot read it, `mhz` is null and `probe_tflops` is the rate of a separate kernel after the interval, outside the frame times.
  It runs 64 rounds of 128 multiply-adds per lane on 393216 lanes, two operations each. `probe_bits` is 16 or 32. Compare rates at the same precision on the same device.
- To compare two versions of a kernel build two `bench` and run them in turn (`ROUNDS=4 pc.sh run ...`): the clock drifts more than kernels differ.
