# Measuring

```
cmake -S . -B build -DRIFE_BENCH=ON && cmake --build build            bench and probe for this computer
cmake -S . -B build-win -DRIFE_BENCH=ON -DCMAKE_TOOLCHAIN_FILE=cmake/zig.cmake -DRIFE_TARGET=x86_64-windows-gnu      for Windows, on Linux
cmake -S . -B build-phone -DRIFE_BENCH=ON -DRIFE_CLI=OFF -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-35 \
      -DCMAKE_TOOLCHAIN_FILE=$ANDROID_NDK/build/cmake/android.toolchain.cmake

python bench/clip.py models/rife-4.25.lite-exits.gguf video.mp4 --size 1920x1080 --out clip.bin     two frames, and what PyTorch computes between them
build/bench models/rife-4.25.lite-exits.gguf clip.bin --kernels       is the output right, how long does a frame take, where does the time go
build/bench_cuda models/rife-4.25.lite-exits.gguf clip.bin --kernels  built with -DRIFE_CUDA=ON: the same for the engine for CUDA
build/probe                                                           what the GPU can do: arithmetic, matrix steps, memory, sampler
build/bench model.gguf clip.bin --beside memc                        built with -DRIFE_OPPONENTS=ON: how long the methods take that RIFE Kit compares with, `dis` and `memc`
python bench/budget.py log --probe probe.log --cache 6                how busy each kernel keeps memory, cache, matrix units and sampler (6: MB of the last cache)
```

Playback on an Android phone, GPU alone or with the DSP (build with `-DRIFE_HEXAGON_SDK=...`, docs/hexagon.md):

```
./bench model.gguf clip.bin --play 24 --seconds 60            with librife_dsp_v81.so beside it; --gpu-only, --corner <0-6>
SCREEN=<package/activity of a black screen> setsid nohup sh ./energy.sh cases.txt 28 > energy.log &         waits until the charger is unplugged, 13 cases of 28 s take 15 minutes
python bench/energy.py energy.log
```

On the phone's screen, with its decoder, nothing installed (docs/android.md):

```
bench/screen/build.sh build-phone out && cp build-phone/librife_dsp_v81.so model.gguf film.mp4 out/ && adb push out/. /data/local/tmp/screen/
adb shell sh /data/local/tmp/screen/show.sh film.mp4 40 24 --model model.gguf --level 3 --mhz 700
```

`./buffers model.gguf` on the phone: is a frame in a buffer of the system the one that the library puts into memory, upright and turned.

The list before a release, on the phone's battery: `python bench/check_phone.py build-phone out model.gguf clip.bin film.mp4 film4k.mp4`.

A phone or tablet that nobody has tried: `bench/test_device.sh pack` makes a folder with one command for its owner (docs/hexagon.md).

As an ordinary app, to see what a phone allows one (docs/android.md): `bench/app/build.sh build-phone model.gguf clip.bin bench.apk`; how to start it is in that file.

`bench` compares its output frames with the clip first and ends with an error when one is wrong (below 55 dB), before it measures anything; `--levels` and `--beside` do not compare.
`bench` without arguments lists its options. `phone.sh` and `pc.sh` copy the programs to a phone or a Windows computer, run them there and bring the log back; their settings
are in `.env.example`.

- `bench MODEL CLIP --levels 60` prints a line for every level that the network can have at the size of the clip.
- `bench MODEL CLIP --end-to-end 300` times the levels of README.md as a program meets them: every new frame from its submission to the end of the wait for the GPU.
- Every time comes with the clock of the GPU where that can be read: laptops and phones change it by a factor of two.
- To compare two versions of a kernel build two `bench` and run them in turn (`ROUNDS=4 pc.sh run ...`): the clock drifts more than kernels differ.
