// What the engine needs to know about a GPU, read from the driver.
#pragma once
#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>

#include <cstdint>
#include <string>
#include <vector>

struct Device {
  std::string name, driver;
  // Groups of 64 lanes that a launch needs to keep the whole GPU busy: measured, 144 on a Radeon 780M and about 1000 on an RTX PRO 6000 with 188 processors.
  // A layer that has fewer is cut into more and shorter waves: three share the taps of a tile, so that each waits for the memory a third as often
  int busy = 140;
  // Matrix step C[M][N] += A[M][16] B[16][N] on fp16, held by one wave of `lanes`
  int M = 0, N = 0, lanes = 0;
  bool fp32_sums = false;  // the sums are fp32, else fp16
  bool bytes = false;      // kernels can read and write buffers of 8-bit integers
  bool integers = false;   // there is the same step on 8-bit integers with signs, sums in 32 bits (AMD; NVIDIA's has 32 input channels)
  bool matrix = false;     // the driver has the step; false in tests: it is written out in the kernels (EMULATE)
  bool plain = false;      // no matrix step: plain.slang and planes.slang
  int pixel_lanes = 0;     // wave of the kernels that work per pixel; 0: as the driver likes (Intel's decides by the registers a kernel needs)
  bool fp32 = false;       // the kernels that work per pixel sum up in fp32 (FP32 in common.slang)
  // Bytes of a filter in a uniform buffer. On an Adreno 732 with the driver 762.36 the four kernels with more than 8192 write nothing, and nothing reports it
  size_t constants = SIZE_MAX;
  bool cubic = false;       // the sampler has a Catmull-Rom filter, for some formats (Vulkan::filters)
  size_t group_memory = 0;  // bytes per work-group
  size_t chip_memory = 0;   // on-chip memory that buffers and images can be placed in (Adreno)
  float tick_ns = 0;
  // For people who ask what the GPU has (Vulkan::gpus)
  std::vector<VkCooperativeMatrixPropertiesKHR> steps;  // all that its driver has
  int least_lanes = 0, most_lanes = 0;                  // of a wave
  VkPhysicalDeviceType kind = VK_PHYSICAL_DEVICE_TYPE_OTHER;
  uint32_t version = 0;          // of Vulkan
  size_t memory = 0;             // bytes of its largest one
  uint32_t places = 0x76543210;  // which sums a lane holds (matrix.slang)

  std::string shape() const { return std::to_string(M) + "x" + std::to_string(N); }      // in the names of the kernels
  std::string kernels() const { return plain ? "plain" : "matrix " + shape() + "x16"; }  // for people
  // Every lane of a square 64-wide step holds one row of C, so that it can write a whole pixel; else a lane finds out which values it holds
  bool lane_is_row() const { return M == 64; }
  bool fused_encoder() const { return M == 16 && !plain; }      // encoder.slang is written for that step
  bool whole_pixels() const { return lane_is_row() || plain; }  // the lanes of the convolutions write all channels of a pixel
};

// The steps with fp16 inputs and 16 input channels that the kernels are written for: the largest one, with fp32 sums where it has them, and its waves. Intel's
// have as many lanes as the step has columns
bool choose_matrix(const std::vector<VkCooperativeMatrixPropertiesKHR>& list, bool intel, Device& d);
