// The kernels lie in the library compressed, by CMake in the format of xz (cmake/pack_kernels.cmake)
#pragma once
#include "kernels.h"

std::vector<uint32_t> unpacked(const uint8_t* xz, size_t size, size_t words);  // `words`: of the result
