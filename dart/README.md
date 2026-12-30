# rife_cpp

More pictures per second for a film, an animation or a burst of photos, computed by the network RIFE on the GPU: the engine [rife.cpp](https://github.com/playeriv65/rife.cpp) for Dart and Flutter. The library comes with the build, there is nothing to compile.

```sh
dart pub add rife_cpp --git-url=https://github.com/playeriv65/rife.cpp --git-path=dart
curl -Lo model.gguf https://github.com/playeriv65/rife.cpp/releases/download/models-20261230/rife-4.25-lite-enhanced-20261223.gguf
```

```dart
import 'package:rife_cpp/rife_cpp.dart';

Stream<Picture> film() async* {
  for (var i = 0; i < count; i++) {
    yield Picture(await rgba(i), width, height, time: i / 24); // seconds; `order` and `stride` for others than RGBA
  }
}

final between = Interpolator('model.gguf');
await for (final picture in between.frames(film(), fps: 60)) {
  show(picture.bytes, picture.time);
}
await between.close();
```

[The example](example/rife_cpp_example.dart) does it with a folder of PNG files.

- `frames` takes a film, an animation or a burst of photos; the times may lie at any distance. The picture before a cut to another scene stays, unless `cuts: false`.
- It reads one picture ahead while the GPU computes and holds a few at a time, however long the film is. While you pause the stream it reads nothing, and cancelling frees everything.
- The work runs on other isolates: a window goes on drawing. `Picture` copies the pixels once, and `picture.bytes` is the memory that the engine has written.
- One picture between two: `await between.interpolate(a, b, 0.5)`.
- The first picture on a new GPU or of a new size takes seconds, as the driver compiles.
- `level: 'smooth'` and `'balanced'` are faster than the default `'quality'`: [docs/levels.md](https://github.com/playeriv65/rife.cpp/blob/main/docs/levels.md).
- `await devices()` lists the GPUs, and last the processor. `Interpolator(model, device: ...)` takes one of them, else the first that runs the engine.
- `modelUrl` and `modelSha256` name the model for an app that downloads it. On Android also give a folder of the app as `cache`.
- `package:rife_cpp/bindings.dart` has the whole C interface.

## The library

Windows x64, Linux x64 and Linux ARM64 (glibc 2.28 or later): the build downloads the one of the release and checks its SHA-256. For Android ARM64, or a library of your own, name the file in the `pubspec.yaml` of the app:

```yaml
hooks:
  user_defines:
    rife_cpp:
      android_arm64: native/librife.so # or linux_x64, linux_arm64, windows_x64
```

The one for Android is built from the source code of rife.cpp, with the NDK:

```sh
cmake -S . -B build-android -DCMAKE_BUILD_TYPE=Release -DRIFE_CLI=OFF -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-31 \
  -DCMAKE_TOOLCHAIN_FILE=$ANDROID_NDK/build/cmake/android.toolchain.cmake
cmake --build build-android
```

Apache-2.0; the model is MIT, from [Practical-RIFE](https://github.com/hzwer/Practical-RIFE) with copyright by hzwer.
