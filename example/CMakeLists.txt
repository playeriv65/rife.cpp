# A program with rife.cpp, on its own: cmake -S example -B build -DCMAKE_PREFIX_PATH=<folder of the library>
# Without CMake: cc between.c -o between $(PKG_CONFIG_PATH=<folder of the library>/lib/pkgconfig pkg-config --cflags --libs rifecpp) -Wl,-rpath,<folder of the library>/lib
cmake_minimum_required(VERSION 3.20)
project(between LANGUAGES C)
find_package(rifecpp 0.2 REQUIRED)
add_executable(between between.c)
target_link_libraries(between PRIVATE rifecpp::rifecpp)
