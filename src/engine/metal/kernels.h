// The kernels for Metal as one library and where those that come from Slang expect what a launch binds, written by build.py
#pragma once
#include <cstddef>
#include <cstdint>
#include <map>
#include <string>
#include <vector>

struct MetalKernel {
  int lanes[3];             // of a group
  std::vector<int> places;  // of the bindings 0, 1, ... among the buffers, or among the textures and samplers; -1: the kernel does not read it
};
const std::map<std::string, MetalKernel>& metal_kernels();
extern const uint64_t metal_library[];
extern const size_t metal_library_bytes;
