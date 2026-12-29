# rife-android

New pictures between two pictures or video frames, on the GPU of the phone: [rife.cpp](../README.md) as a library for apps, for Kotlin and Java. It adds 0.6 MB to an APK for arm64 and runs from Android 12 on; it can be
part of apps that go back to Android 7, and `Rife.isSupported` says whether a phone can use it.

```kotlin
val model = File(filesDir, "rife.gguf")                                 // downloaded by the app: Rife.MODEL_URL, MODEL_SHA256, 11 MB
if (Rife.isSupported) Rife.open(model, File(codeCacheDir, "rife")).use { rife ->
    val half = rife.interpolate(first, second)                          // Bitmap; suspends, can be cancelled
    val quarter = rife.interpolate(first, second, 0.25f)
}
```

```java
if (Rife.isSupported()) {
    try (Rife rife = Rife.open(model, new File(getCodeCacheDir(), "rife"))) {
        Bitmap half = rife.interpolate(first, second);                  // waits; not on the main thread
    }
}
```

- Pictures of any size and configuration, transparent ones too. In a sequence give the same `Bitmap` again as the first one of the next call: it stays on the GPU.
- `Rife.Level`: `QUALITY` (default), `BALANCED` or `SMOOTH`, [docs/levels.md](../docs/levels.md).
- Video: `Rife.Frame` takes the `HardwareBuffer` of a frame from `MediaCodec`, and the new frame goes to a `HardwareBuffer` of yours.
- The first new picture on a phone waits for its driver, which compiles the kernels; they stay in the folder that you name. `Rife.warmUp(model, folder)` after the download of the model has that done in the background.
- Kotlin calls the function that waits `interpolateBlocking`.

## Build and test

Android SDK with NDK 29.0.14206865, JDK 17 and Gradle 9.3.1:

```
gradle assembleRelease                              # build/outputs/aar
gradle publishAllPublicationsToFolderRepository     # build/maven, a folder that Gradle takes as a repository
gradle testDebugUnitTest
```

The tests of the engine behind it need the library for the computer itself, on Mesa's Vulkan for the CPU; `RIFE_STEP` names the kind of phone (`emulated` in `src/engine/vulkan/vulkan.cpp`):

```
cmake -S .. -B ../build-jni -DRIFE_ANDROID=ON -DRIFE_CLI=OFF && cmake --build ../build-jni --target rife_jni
RIFE_STEP="plain texels" gradle testDebugUnitTest -PhostLibrary=$PWD/../build-jni -Pmodel=$PWD/../models/rife-4.25.lite-exits.gguf
```
