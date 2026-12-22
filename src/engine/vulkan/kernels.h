// The compiled kernels, written by cmake/shaders.cmake
#pragma once
#include <cstddef>
#include <cstdint>
#include <map>
#include <string>

struct Spirv {
  const uint32_t* code;
  size_t bytes;
};
const std::map<std::string, Spirv>& embedded_kernels();
