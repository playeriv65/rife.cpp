// Textures of a program that uses Direct3D 11 or 12, as they are: with or without flags for sharing, a slice of an array, NV12 as a decoder leaves it. What
// Vulkan cannot open is copied inside of the GPU to textures of ours that it can, on the device of the caller.
#pragma once
#include <cstdint>
#include <functional>
#include <memory>
#include <string>

#include "rife.h"

namespace direct3d {

// Whether two adapters are GPUs of the same model
bool same_gpu(const std::string& luid, const void* other);

struct Caller;  // its device, with a fence and a queue of ours
struct Handle {
  void* handle = nullptr;  // for Vulkan to open; closed by whoever has got it
  bool twelve = false;     // of Direct3D 12
};

class Texture {
 public:
  // From rife_memory_info: kind, handle and fence. Gives the format and the size back
  explicit Texture(rife_memory_info& info);
  ~Texture();
  Handle open() const;  // a handle that Vulkan can open, or none
  bool writable() const;
  int slices() const;
  bool is_on(const std::string& luid) const;  // a GPU, or one like it
  void wait(uint64_t value) const;            // until the fence of the caller is there
  std::function<void()> begin() const;        // with Direct3D 11: what the context of the caller has got so far. The result waits for it
  void signal(uint64_t value) const;          // the picture is there; the GPU has done everything

 private:
  friend class Copies;
  struct State;
  std::unique_ptr<State> state_;
};

// Textures like one of the caller, which Vulkan can open: the same format in one, or one for every plane
class Copies {
 public:
  Copies(const Texture& like, int width, int height, bool written,
         bool apart);  // apart: the planes. Always with Direct3D 12, which copies no plane to another NV12
  ~Copies();
  bool fits(const Texture& t) const;  // whether they serve this one too
  int count() const;
  Handle open(int plane) const;
  std::function<void()> waiting() const;  // waits for the last copy
  void in(const Texture& from, int slice);
  void out(const Texture& to, int slice, uint64_t value) const;  // does not wait, but gives the caller's fence the value then

 private:
  struct State;
  std::unique_ptr<State> state_;
};

}  // namespace direct3d
