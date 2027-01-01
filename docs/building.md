# Building from source without downloads

By default CMake downloads what the computer does not have and checks each file by its hash. F-Droid and Linux distributions build without network: they name each of these instead, by a variable of CMake (`-DRIFE_...=...`) or of the environment with the same name, which Gradle and pip pass on.

| what | variable | | where from |
|---|---|---|---|
| Slang 2026.24.2, this version and no other: another one makes other kernels | `RIFE_SLANGC`, the file `slangc` | always | [its release](https://github.com/shader-slang/slang/releases/tag/v2026.24.2), or built from that tag; Apache-2.0 with LLVM exception. Debian and Fedora have no package of it (2026-12-31) |
| Vulkan-Headers 1.4.370 or later | `RIFE_VULKAN_HEADERS`, the folder `include` | always | the system or [Khronos](https://github.com/KhronosGroup/Vulkan-Headers). Those of Debian 13 (1.4.309) are too old |
| stb_image, stb_image_write | `RIFE_STB_INCLUDE`, their folder | the program `rife` | Debian: `libstb-dev`, `/usr/include/stb` |
| libwebp | `RIFE_SYSTEM_WEBP=ON`, found by pkg-config | the program `rife` | Debian: `libwebp-dev` |
| LLVM 23.1.6 for Hexagon | `RIFE_HEXAGON_LLVM` | `-DRIFE_HEXAGON=ON` | [github.com/qualcomm/toolchain_for_hexagon](https://github.com/qualcomm/toolchain_for_hexagon) |
| the interface of FastRPC | `RIFE_FASTRPC_INCLUDE`, the folder `inc` | `-DRIFE_HEXAGON=ON` | [github.com/qualcomm/fastrpc](https://github.com/qualcomm/fastrpc), the commit in `cmake/hexagon.cmake`, BSD |
| nvcc 12.9, not free software | `RIFE_NVCC` | `-DRIFE_CUDA=ON` | NVIDIA |

The source holds no compiled code: the kernels are compiled from `src/engine/shaders/*.slang` during the build, the program for the DSP from `src/engine/vulkan/hexagon/dsp`, and there is no `gradle-wrapper.jar`.

The C library opens the file you give it. Building a Python wheel also requires the model at build time (see [the Python README](../python/README.md)). `rife-4.25-lite-enhanced-20261223.gguf` (11 MB, MIT, copyright by hzwer, fine-tuned by us) is a separate file in the [release](https://github.com/playeriv65/rife.cpp/releases/latest). Pass its path in `rife_options.model`. Its size and SHA-256 are in [models/models.json](../models/models.json). A package can bring it as data of its own.

## Linux packager

CMake 3.21, a C++17 compiler, pkg-config, and what the table names:

```
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DRIFE_SLANGC=/path/to/slangc -DRIFE_VULKAN_HEADERS=/path/to/include \
      -DRIFE_STB_INCLUDE=/usr/include/stb -DRIFE_SYSTEM_WEBP=ON
cmake --build build
cmake --install build --component library --prefix /usr    # header, librife.so, CMake and pkg-config files
cmake --install build --component program --prefix /usr/libexec/rife   # the program `rife`, one file
```

At run time, the GPU needs the Vulkan loader. The [processor engine](cpu.md) works without it. Video files need ffmpeg.

## Android library (AAR)

As a git submodule of the app, built together with it:

```
git submodule add https://github.com/playeriv65/rife.cpp
```

```kotlin
// settings.gradle.kts
includeBuild("rife.cpp/android") {
    dependencySubstitution {
        substitute(module("com.playeriv65:rife-android")).using(project(":"))
        substitute(module("com.playeriv65:rife-media3")).using(project(":media3"))   // only for the effect of Media3
    }
}
// build.gradle.kts of the app
dependencies { implementation("com.playeriv65:rife-android") }
```

The build needs JDK 17, Gradle 9.3.1, the Android Gradle plugin 9.1.0 (the same as the app's), the SDK platform 36, the NDK 29.0.14206865, CMake 3.22.1 or later, and `RIFE_SLANGC` and `RIFE_VULKAN_HEADERS` in the environment. `slangc` is the one of the computer that builds. The dependencies of Gradle are those of `android/build.gradle.kts`, from Google's Maven and Maven Central. F-Droid fetches the submodule with `submodules: true`.

The ready packages of JitPack ([android/README.md](../android/README.md)) are not built by JitPack: they are the files of the release. F-Droid's [inclusion policy](https://f-droid.org/docs/Inclusion_Policy/) accepts free binaries from JitPack as a trusted Maven repository (read 2026-12-31).
