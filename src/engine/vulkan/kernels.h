// The compiled kernels, written by cmake/shaders.cmake
#pragma once
#include <cstddef>
#include <cstdint>
#include <map>
#include <string>
#include <vector>

struct Spirv {
  const std::vector<uint32_t>& (*all)();  // unpacks at the first call
  size_t at, words;                       // of this kernel in `all`
};
const std::map<std::string, Spirv>& embedded_kernels();
