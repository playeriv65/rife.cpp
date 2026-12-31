// What the engine needs to know about a GPU, read from the driver.
#pragma once
#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>

#include <algorithm>
#include <array>
#include <cstdint>
#include <string>
#include <vector>

#include "../../core/cuts.h"
#include "../engine.h"
#include "steps.h"

enum Vendor : uint32_t { AMD = 0x1002, NVIDIA = 0x10de, QUALCOMM = 0x5143, INTEL = 0x8086, SAMSUNG = 0x144d, ARM = 0x13b5, IMAGINATION = 0x1010 };

// Its matrix steps are on fp16, held by one wave of `lanes`
struct Device : MatrixSteps {
  std::string name, driver;
  std::string uuid, luid;  // luid: of Windows, 8 bytes; empty elsewhere
  // Groups of 64 lanes that a launch needs to keep the whole GPU busy: measured, 144 on a Radeon 780M and about 1000 on an RTX PRO 6000 with 188 processors.
  // A layer that has fewer is cut into more and shorter waves: 3 to 8 share the steps of a tile, so that each waits for the memory less often
  int busy = 140;
  int lanes = 0;
  Cuts cuts;              // found by rife_tune
  bool bytes = false;     // kernels can read and write buffers of 8-bit integers
  bool integers = false;  // there is the same step on 8-bit integers with signs, sums in 32 bits (AMD; NVIDIA's has 32 input channels): needed for int8
  bool matrix = false;    // the driver has the step; false in tests: it is written out in the kernels (EMULATE)
  bool plain = false;     // no matrix step: plain.slang
  bool fp16 = true;       // it computes with 16 bits; else the plain kernels do so in fp32, on maps that are fp16 all the same (NO_FP16 in common.slang)
  int pixel_lanes = 0;    // wave of the kernels that work per pixel; 0: as the driver likes (Intel's decides by the registers a kernel needs)
  // Without matrix steps the driver chooses the waves of every kernel, unless this is set: on a Xclipse 940 it takes 64 lanes, and 32 are 2.4 times as fast
  bool sets_lanes = false;
  bool fp32 = false;  // the kernels that work per pixel sum up in fp32 (FP32 in common.slang)
  // Adreno's hold a part of a filter: large maps (Encoder, full-resolution block) are images, and their layers launches of 8 or 16 output channels
  // (planes.slang)
  bool constant_registers = false;
  // plain.slang reads its buffers through pointers: NVIDIA's driver puts the checks of the bounds into the code of a kernel, 8% of a frame on a V100. On AMD
  // and Adreno the loads from buffers that are bound are the faster ones, by up to 25% of a layer
  bool addresses = false;
  // plain.slang reads map and filter through images over their buffers (TEXELS): an Arm core loads 16 bytes of a buffer per clock, for one lane, or several
  // texels of 16. 20 times as fast on a Mali-G720
  bool texels = false;
  int image_size = 0;  // the most texels of an image in a row and in a column: a larger map is read as a buffer
  // The driver cuts off what becomes fp16, unless a kernel asks it to round: NVIDIA's. That doubled the error of the flow
  bool asks_to_round = false;
  bool cubic = false;                    // the sampler has a Catmull-Rom filter, for some formats (Vulkan::filters)
  size_t group_memory = 0;               // bytes per work-group
  int group_lanes = 128;                 // the most that one may have
  bool shared_in_buffer = false;         // what the lanes of a group share in correct.slang and plain.slang lies in a buffer
  bool code_images = false;              // images of frames with 16 bits per sample hold the codes in fp16, not in UNORM: WebGPU does not filter that
  bool asked = false;                    // which values a lane holds (Network::ask_places, ask_rows)
  bool filter_rows = false;              // of the steps 16 x 8 it holds B by rows too, else by columns (matrix.slang)
  std::array<int, 128> filter_places{};  // the four places of every lane in B, input * 8 + output (places.slang)
  int second_pixel = 0;                  // SECOND in conv_shared.slang; 0: not for these lanes
  bool timelines = false;                // semaphores that count, as other programs share them (shared.h)
  bool planes_alike = false;             // an image with two planes lies in memory as Direct3D's texture does (shared.cpp)
  bool in_order = false;                 // WebGPU: every launch waits for the one before it, also those that write other parts of a buffer
  bool copies_beside = false;            // two queues only copy, and do so while the first one computes. Tested on NVIDIA's cards
  bool ahead = false;                    // the network computes the next interval while outputs of this one are still to come: they read a copy of the mask
  // CUDA (../cuda): a map has all channels of a pixel side by side, and conv.cu computes the convolutions
  bool interleaved = false;
  int generation = 0, units = 0;  // 75, 80, ...: major and minor number of its kernels; multiprocessors
  size_t chip_memory = 0;         // on-chip memory that buffers and images can be placed in (Adreno)
  float tick_ns = 0;
  // For people who ask what the GPU has (Vulkan::gpus)
  std::vector<VkCooperativeMatrixPropertiesKHR> steps;  // all that its driver has
  int least_lanes = 0, most_lanes = 0;                  // of a wave
  VkPhysicalDeviceType kind = VK_PHYSICAL_DEVICE_TYPE_OTHER;
  uint32_t version = 0, vendor = 0;  // of Vulkan; Vendor
  uint64_t memory = 0;               // bytes of its largest one
  uint32_t places = 0x76543210;      // which sums a lane holds (matrix.slang)

  // What no driver tells and is measured per vendor; the members say why
  void made_by(uint32_t vendor, int widest_wave, bool can_round) {
    addresses = fp32 = vendor == NVIDIA, constant_registers = vendor == QUALCOMM || vendor == IMAGINATION, asks_to_round = vendor == NVIDIA && can_round;
    if (vendor == ARM) texels = true, busy = 32;  // two cores with 1024 lanes each: describe() asks the newer drivers
    pixel_lanes = vendor == INTEL ? 0 : std::min(vendor == SAMSUNG ? 32 : 64, widest_wave), sets_lanes = vendor == SAMSUNG;
  }
  // For a GPU without 16-bit arithmetic there are the kernels on buffers, with filters in fp32
  void only_fp32() { fp16 = constant_registers = texels = false, fp32 = true; }
  std::string shape() const { return std::to_string(M) + "x" + std::to_string(N); }                          // in the names of the kernels
  std::string kernels() const { return !plain ? "matrix " + shape() + "x16" : fp16 ? kPlain : kPlainFp32; }  // Engine::Gpu::kernels
  // 16 x 8 x 16 and 16 x 8 x 8: NVIDIA's. Their kernels want the values where its lanes have them (ROWS in matrix.slang)
  bool rows() const { return M == 16 && N == 8; }
  // Every lane of a square 64-wide step holds one row of C, so that it can write a whole pixel; else a lane finds out which values it holds
  bool lane_is_row() const { return M == 64 && !plain; }
  bool fused_encoder() const { return M == 16 && !plain; }  // encoder.slang is written for that step
};
