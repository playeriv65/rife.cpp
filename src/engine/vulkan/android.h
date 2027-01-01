// Frames in buffers of Android (AHardwareBuffer), as its video decoders make them and its screen shows them: no copy passes through the CPU.
#pragma once
#include <map>
#include <memory>
#include <set>
#include <tuple>

#include "network.h"

struct VkAndroidHardwareBufferFormatPropertiesANDROID;

// All of this process, for whatever it uses the GPU
std::set<DriverContext> driver_contexts();

class SystemBuffers {
 public:
  static constexpr int kJobs = 3;  // that the GPU has at the same time
  // Of a video with 4:2:0, or whose samples lie side by side as RGBA; `frames` belong to `vk`
  SystemBuffers(Vulkan& vk, const Frames& frames);
  ~SystemBuffers();
  // Records: the planes of the frame in `slot`, or those in Frames::whole if it is scaled down after this. which: 0 or 1, a job may need two. full_range: also
  // if the buffer does not say so
  void read(VkCommandBuffer c, int job, int which, AHardwareBuffer* from, int slot, bool full_range);
  bool full_range(int slot) const { return colours_[slot].full_range; }              // of the frame that was read into it
  void from_memory(int slot, bool full_range) { colours_[slot] = {0, full_range}; }  // the frame in it: no buffer says its matrix, so that of BT.709
  // Records: the output frame as RGB, by the matrix and the range of the frame in `slot`. A buffer with width and height exchanged gets it turned by 90
  // degrees clockwise: a phone that is held sideways can show it as it is
  void write(VkCommandBuffer c, int job, AHardwareBuffer* to, int slot, int chroma_location);
  // Records, with RGBA: between a buffer and Frames::packed or packed_output. Its texels R8G8B8A8 are the bytes of the samples in their order, so a pixel of
  // more than 8 bits takes two of them
  void read_samples(VkCommandBuffer c, int job, int which, AHardwareBuffer* from);
  void write_samples(VkCommandBuffer c, int job, AHardwareBuffer* to);

 private:
  struct Imported;
  struct Layout {  // in which a decoder writes its buffers, and what reads it
    int number;
    VkSamplerYcbcrConversion conversion;
    VkSampler sampler;
  };
  const Layout& layout(const VkAndroidHardwareBufferFormatPropertiesANDROID& format);
  const Imported& import(AHardwareBuffer* buffer, int job, int which);
  VkBufferImageCopy samples(Size n, int pitch) const;  // pitch: words per row
  void own(VkCommandBuffer c, const Imported& b, bool acquire, bool output) const;

  Vulkan& vk_;
  const Frames& frames_;
  std::shared_ptr<Imported> held_[kJobs][3];  // two inputs and the output kept in the cache until this job runs again
  std::map<AHardwareBuffer*, std::shared_ptr<Imported>>
      buffers_;  // those of the last calls. They are kept from being freed, so a pointer is always the same buffer
  uint64_t calls_ = 0;
  // By what the decoder has written a buffer. Another film may come in the same buffers, so it is asked for every frame
  struct Colours {
    int matrix = 0;
    bool full_range = false;
  };
  Colours colours_[Frames::kSlots];
  std::map<std::tuple<int, int, int>, Launch> read_;          // by job, which of its frames, and layout
  std::map<std::tuple<int, bool, int, bool>, Launch> write_;  // by job, whether it is turned, matrix and range
  std::map<uint64_t, Layout> layouts_;                        // another film may come from another decoder
};
