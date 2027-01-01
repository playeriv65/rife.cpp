# rife-android

More frames per second for films, animations and bursts of pictures: [rife.cpp](../README.md) as a library for apps, for Kotlin and Java. It adds 0.9 MB to an APK for one processor, compressed, 2.5 MB to one for all three, and runs from
Android 7 on (`minSdk` 24): on the GPU from Android 12 on, where its driver serves, else on the processor, tens of times slower. `Rife.isSupported` says whether a device can, `Rife.bestDevice` with what.

Processors: arm64-v8a, armeabi-v7a (with NEON and VFPv4), and x86_64 for emulators and Chromebooks (the processor engine needs AVX2). An app bundle gives every device its own; an app that needs fewer names them in `ndk.abiFilters`.
The libraries fit memory pages of 16 KB. A version from before these lines has arm64 and the GPU only.

```kotlin
val model = File(filesDir, "rife.gguf")                                 // downloaded by the app: Rife.MODEL_URL, MODEL_SHA256, 11 MB
if (Rife.isSupported) Rife.open(model, File(codeCacheDir, "rife")).use { rife ->
    rife.frames(pictures, fps = 60.0).collect { frame ->                // Flow<Rife.Frame>: a Bitmap, or a decoder's HardwareBuffer, with its time
        encoder.add(frame.bitmap, frame.timeUs)
    }
}
```

```java
if (Rife.isSupported()) {
    try (Rife rife = Rife.open(model, new File(getCodeCacheDir(), "rife")); Rife.Frames frames = rife.frames(pictures, 60)) {
        while (frames.hasNext()) encoder.add(frames.next());            // waits; not on the main thread
    }
}
```

- The frames that go in have any times, such as the delays of an animation, and those that come out have the wanted rate, or the times that you name (`timesUs`). A given frame comes out as it was, and a cut to another scene stays a cut.
- Finish or cancel Kotlin collection, or close the Java `Rife.Frames` iterator, then close `Rife`.
- Release inputs and each new bitmap after their last use (`Frame.done` for the three inputs held at a time with unbuffered Kotlin collection), leaving borrowed output buffers to the library.
- Bitmaps of any configuration, transparent ones too. Buffers of a decoder with 8 or 10 bits, or RGBA; no pixels pass through the CPU then. Buffers need the GPU.
- `Rife.Level`: `QUALITY` (default on a GPU), `BALANCED` (default on the processor) or `SMOOTH`, [docs/levels.md](../docs/levels.md). `Rife.Device`: `GPU` or `PROCESSOR`, chosen for you unless you name one.
- The first new frame on a GPU waits for its driver, which compiles the kernels; they stay in the folder that you name. `Rife.warmUp(model, folder)` after the download of the model has that done in the background.
- `rife.interpolate(first, second, t)` is the one frame between two, for a player or an encoder with a pace of its own. With `outputs = 1` you say that it is the only one between the two: it is computed for its own time then, a little sharper; several share work.

## Adding it

It asks for no permission. A Kotlin app needs Kotlin 2.1 or later.

By [JitPack](https://jitpack.io):

```kotlin
repositories { maven("https://jitpack.io") }
dependencies {
    implementation("com.github.playeriv65:rife.cpp:v0.2.4")               // rife-android
    // rife-media3, if you want it: the two lines together
    implementation("com.github.playeriv65:rife.cpp:v0.2.4:media3@aar")
    implementation("androidx.media3:media3-effect:1.11.2")
}
```

The files are the ones of the release of that tag. 0.2.2 is asked for by the commit `f8abfa76fa`, not by its tag.

## Media3

[media3/](media3/README.md) is `RifeEffect`, an effect for Media3's Transformer, and an example of how to bring the library into a player.

## Build and test

Android SDK with NDK 29.0.14206865, JDK 17 and Gradle 9.3.1:

```
gradle assembleRelease                              # build/outputs/aar
gradle publishAllPublicationsToFolderRepository     # build/maven, a folder that Gradle takes as a repository
gradle testDebugUnitTest
gradle connectedDebugAndroidTest -Pmodel=$PWD/../models/rife-4.25-lite-enhanced-20261223.gguf   # on the phone or emulator that adb sees
python3 ../tools/package.py pages build/outputs/aar/*.aar                                       # whether the libraries fit pages of 16 KB
```

The tests of the engine behind it need the library for the computer itself, on Mesa's Vulkan for the CPU; `RIFE_STEP` names the kind of phone (`emulated` in `src/engine/vulkan/vulkan.cpp`):

```
cmake -S .. -B ../build-jni -DRIFE_ANDROID=ON -DRIFE_CLI=OFF && cmake --build ../build-jni --target rife_jni
RIFE_STEP="plain texels" gradle testDebugUnitTest -PhostLibrary=$PWD/../build-jni -Pmodel=$PWD/../models/rife-4.25-lite-enhanced-20261223.gguf
```
