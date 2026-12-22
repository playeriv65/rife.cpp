# Toolchain file: Windows programs built on Linux with zig, which `uv` fetches. cmake -DCMAKE_TOOLCHAIN_FILE=cmake/zig-windows.cmake ...
set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_SYSTEM_PROCESSOR AMD64)
find_program(UVX uvx REQUIRED)
set(CMAKE_CXX_COMPILER ${UVX} --from ziglang==0.17.1 python-zig c++ -target x86_64-windows-gnu)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
