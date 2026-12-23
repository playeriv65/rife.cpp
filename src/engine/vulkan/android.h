// Frames in buffers of Android (AHardwareBuffer), as its video decoders make them and its screen shows them: no copy passes through the CPU.
#pragma once
#include <map>
#include <memory>

#include "network.h"

// The GPU stays at or below this clock while it works for this process, if its kernel driver is that of an Adreno. Only the first call of a process counts
void limit_clock(int megahertz);

class SystemBuffers {
 public:
  static constexpr int kJobs = 3;  // that the GPU has at the same time
  // Of a video with 4:2:0; `frames` belong to `vk`
  SystemBuffers(Vulkan& vk, const Frames& frames);
  ~SystemBuffers();
  // Records: the planes of the frame in `slot`, or those in Frames::whole if it is scaled down after this. which: 0 or 1, a job may need two
  void read(VkCommandBuffer c, int job, int which, AHardwareBuffer* from, int slot);
  // Records: the output frame as RGB, by the matrix and the range of the frames that were read. A buffer with width and height exchanged gets it turned by 90
  // degrees clockwise: a phone that is held sideways can show it as it is
  void write(VkCommandBuffer c, int job, AHardwareBuffer* to, int chroma_location);

 private:
  struct Imported;
  const Imported& import(AHardwareBuffer* buffer, bool output);
  void own(VkCommandBuffer c, const Imported& b, bool acquire, bool output) const;

  Vulkan& vk_;
  const Frames& frames_;
  std::map<AHardwareBuffer*, std::unique_ptr<Imported>>
      buffers_;  // those of the last calls. They are kept from being freed, so a pointer is always the same buffer
  uint64_t calls_ = 0;
  Launch read_[kJobs][2], write_[kJobs][2];
  // How the decoder's buffers are read; the same for all of a video
  uint64_t layout_ = 0;
  int matrix_ = 0, full_range_ = 0;
  VkSamplerYcbcrConversion conversion_ = VK_NULL_HANDLE;
  VkSampler sampler_ = VK_NULL_HANDLE;
};
