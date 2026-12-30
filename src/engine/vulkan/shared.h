// Frames in video memory that another interface on the same GPU has made (rife_shared): Direct3D, CUDA, another Vulkan. The first kernel of a frame reads that
// memory, and the last one of an output writes it, where the driver lets Vulkan open it. Textures of Direct3D that it cannot open are copied inside of the
// GPU, by direct3d.h.
#pragma once
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include "../../core/failure.h"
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
  // Records: the planes of the frame in `slot`, or those in Frames::whole if it is scaled down after this. which: 0 or 1, a job may need two
  void read(VkCommandBuffer c, int job, int which, const rife_shared& use, int slot);
  void write(VkCommandBuffer c, int job, const rife_shared& use);  // records: the output frame
  void arrive(int job);                                            // waits for the copies that `read` has begun: before the GPU gets what was recorded
  void deliver(int job, const rife_shared& use);                   // when the GPU has done that: to the caller, with the signal

  struct Texture;  // of another interface, opened by Vulkan

 private:
  struct Copied;
  void require_format(const rife_memory_info& s) const;
  void require_room(const rife_memory_info& s, Size n) const;
  void import_rows(rife_memory& m) const;
  void import_fence(rife_memory& m) const;
  // What the kernels read or write, none of rows: twice the caller's texture, or a copy for every plane
  void textures(int job, int which, const rife_shared& use, const Texture* two[2]);
  static Img plane_of(const Texture* const two[2], int p);
  void own(VkCommandBuffer c, const Texture* const two[2], const rife_memory& m, bool acquire) const;
  void run(VkCommandBuffer c, Launch& l, const Kernel& kernel, const std::vector<Bind>& binds, const void* args, size_t bytes, Size n) const;

  Vulkan& vk_;
  const Frames& frames_;
  mutable std::mutex mutex_;  // of the next
  std::vector<std::unique_ptr<rife_memory>> memory_;
  std::unique_ptr<Copied> copied_[kJobs][3];           // for the frames 0 and 1 and the output of a job, made when they are first needed
  std::vector<std::function<void()>> pending_[kJobs];  // for `arrive`. With the lock of whoever records, like the next
  Launch launches_[kJobs][3][2];                       // the same, from or to a texture or rows. With the lock of whoever records
};

template <class F>
F function(const Vulkan& vk, const char* name) {  // of an extension
  auto f = vk.function(name);
  if (!f) f = vk.function((std::string(name) + "KHR").c_str());  // before it became a part of Vulkan
  if (!f) throw Failure(RIFE_FAILED, "the driver of " + vk.d.name + " cannot share memory: it has no " + name);
  return reinterpret_cast<F>(f);
}
