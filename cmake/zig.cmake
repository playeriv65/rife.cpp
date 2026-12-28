# Toolchain file: programs for other computers than this one, compiled on Linux with zig, which `uv` fetches.
#   cmake -DCMAKE_TOOLCHAIN_FILE=cmake/zig.cmake -DRIFE_TARGET=x86_64-windows-gnu ...          Windows
#   cmake -DCMAKE_TOOLCHAIN_FILE=cmake/zig.cmake -DRIFE_TARGET=x86_64-linux-gnu.2.28 ...       Linux from glibc 2.28 (2018) on; aarch64-linux-gnu.2.28 for ARM
list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES RIFE_TARGET)
if(RIFE_TARGET MATCHES "windows")
  set(CMAKE_SYSTEM_NAME Windows)
  set(CMAKE_SYSTEM_PROCESSOR AMD64)
else()
  set(CMAKE_SYSTEM_NAME Linux)
  string(REGEX MATCH "^[^-]+" CMAKE_SYSTEM_PROCESSOR "${RIFE_TARGET}")
endif()
find_program(UVX uvx REQUIRED)
set(CMAKE_C_COMPILER ${UVX} --from ziglang==0.17.1 python-zig cc -target ${RIFE_TARGET})
set(CMAKE_CXX_COMPILER ${UVX} --from ziglang==0.17.1 python-zig c++ -target ${RIFE_TARGET})
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
