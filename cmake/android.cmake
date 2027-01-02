# The library of android/ for apps, librife_jni.so: the engines for Vulkan and for the processor and their interface for Kotlin and Java in one file, small because
# everybody downloads it with the app. What no function of rife_jni.c reaches the linker leaves out. Left out here is what only an option would reach: the engine for CUDA and
# the results of rife_tune (gpu_alone.cpp), and the kernels that no phone gets: for the matrix units of AMD, NVIDIA and Intel (Samsung's Xclipse has AMD's and runs the
# plain ones, see `tested` in vulkan.cpp), for 8 bits, for pointers and sums in fp32 beside fp16 (NVIDIA) and for the DSP. What each step brings: docs/android.md
#
# On another system than Android the same library for the tests of android/, on Mesa's Vulkan for the CPU and with stand-ins for Android's headers.
if(NOT ANDROID)
  set(emulate EMULATE=1)
endif()
rife_kernels(rife_phone_kernels ${PROJECT_SOURCE_DIR}/src/engine/shaders embedded_kernels ${emulate}
             WITHOUT "^places_int8$|^conv_shared_|^(conv|encoder|input|reduce)8_|^encoder_|head8_|_conv_fp32$|_(16x16|16x8|8x8|8x16|pointers|rows)$")
add_library(rife_jni SHARED android/src/main/cpp/rife_jni.c src/rife.cpp src/checked.cpp src/core/model.cpp src/core/check.cpp src/core/compare.cpp
            src/gpu_alone.cpp src/engine/vulkan/compiler.cpp src/engine/vulkan/engine.cpp src/engine/vulkan/network.cpp src/engine/vulkan/rates.cpp
            src/engine/vulkan/unpack.cpp src/engine/vulkan/vulkan.cpp src/engine/vulkan/weights.cpp $<TARGET_OBJECTS:rife_phone_kernels> $<TARGET_OBJECTS:rife_cpu>)
target_include_directories(rife_jni PRIVATE include)
target_link_libraries(rife_jni PRIVATE Threads::Threads)
target_compile_options(rife_jni PRIVATE -Wno-unused-parameter)
rife_uses_vulkan(rife_jni)
rife_alone(rife_jni)
if(ANDROID)
  target_sources(rife_jni PRIVATE src/engine/vulkan/android.cpp)
  target_link_libraries(rife_jni PRIVATE android jnigraphics log EGL GLESv2)
  # Built for Android 7 (ANDROID_PLATFORM=android-24), where bitmaps are computed on the processor. What is newer is a weak symbol, so that its absence is no
  # obstacle to loading, and the compiler refuses a call to it. Except in what only computes on a GPU, which is on Android 12 and later (Native.kt)
  target_compile_options(rife_jni PRIVATE -Oz -flto)
  set_source_files_properties(src/engine/vulkan/android.cpp src/engine/vulkan/vulkan.cpp PROPERTIES COMPILE_OPTIONS -Wno-unguarded-availability)
  # No build id: it depends on the folder of the build, and the file is to be the same for everybody who builds it (F-Droid)
  target_link_options(rife_jni PRIVATE -flto -Wl,--icf=safe -Wl,-z,max-page-size=16384 -Wl,--build-id=none)
else()
  find_package(JNI REQUIRED)
  target_sources(rife_jni PRIVATE src/engine/vulkan/cuda_memory.cpp src/engine/vulkan/shared.cpp)
  target_include_directories(rife_jni PRIVATE ${JAVA_INCLUDE_PATH} ${JAVA_INCLUDE_PATH2} android/src/test/cpp)
  target_compile_definitions(rife_jni PRIVATE RIFE_EMULATED RIFE_FAULTS _GLIBCXX_ASSERTIONS)
  target_compile_options(rife_jni PRIVATE -ffunction-sections)
  target_link_options(rife_jni PRIVATE -Wl,--gc-sections)
endif()
