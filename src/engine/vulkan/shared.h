// Frames in video memory that another interface on the same GPU has made (rife_shared): CUDA, another Vulkan. Nothing is copied: the first
// kernel of a frame reads that memory, and the last one of an output writes it.
#pragma once
#include <memory>
#include <mutex>
#include <vector>

#include "network.h"

class SharedFrames {
 public:
  static constexpr int kJobs = 3;
  SharedFrames(Vulkan& vk, const Frames& frames);  // `frames` belong to `vk`
  ~SharedFrames();
  rife_memory* import(const rife_memory_info& s);  // stays here until `free`, or the end of this object
  void free(rife_memory* memory);
  bool owns(const rife_memory* memory) const;
  void wait(const rife_shared& use) const;  // until its fence is there; throws after two seconds
  void signal(const rife_shared& use) const;
  // Records: the planes of the frame in `slot`, or those in Frames::whole if it is scaled down after this. which: 0 or 1, a job may need two
  void read(VkCommandBuffer c, int job, int which, const rife_memory& m, int slot);
  void write(VkCommandBuffer c, int job, const rife_memory& m);  // records: the output frame

 private:
  void require_format(const rife_memory_info& s) const;
  void require_room(const rife_memory_info& s, Size n) const;
  void import_memory(rife_memory& m) const;
  void import_fence(rife_memory& m) const;
  void own(VkCommandBuffer c, const rife_memory& m, bool acquire) const;
  void run(VkCommandBuffer c, Launch& l, const Kernel& kernel, const std::vector<Bind>& binds, const void* args, size_t bytes, Size n) const;

  Vulkan& vk_;
  const Frames& frames_;
  mutable std::mutex mutex_;  // of the next
  std::vector<std::unique_ptr<rife_memory>> memory_;
  Launch launches_[kJobs][3][2];  // for the frames 0 and 1 and the output of a job, from or to a texture or rows. With the lock of whoever records
};
