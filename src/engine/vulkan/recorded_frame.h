// A benchmark repeats one frame with the same inputs, buffers and time.
#pragma once
#include <stdexcept>
#include <vector>

#include "network.h"
#ifdef RIFE_HEXAGON
#include "hexagon/network.h"
#endif

class RecordedFrame {
 public:
  RecordedFrame(Vulkan& vk, [[maybe_unused]] Network& net, const Program& p, [[maybe_unused]] int slot, [[maybe_unused]] int last, int submissions = 1)
      : vk_(vk), done_(vk.fence()) {
    if (submissions < 1 || static_cast<size_t>(submissions) > p.size()) throw std::runtime_error("invalid number of submissions");
#ifdef RIFE_HEXAGON
    if (!net.only_gpu()) {
      if (vk.staged() || vk.dsp_timeline() || submissions != 1) throw std::runtime_error("DSP replay needs shared memory, events and one submission");
      dsp_ = static_cast<HexagonNetwork*>(&net);
      slot_ = slot;
      last_ = last;
    }
#endif
    for (int i = 0; i < submissions; ++i) {
      const auto c = vk.commands();
      vk.begin(c, false);
      vk.barrier(c);
      for (size_t j = p.size() * i / submissions; j < p.size() * (i + 1) / submissions; ++j) vk.record(c, p[j]);
      vk.end(c);
      commands_.push_back(c);
    }
  }

  void run() {
#ifdef RIFE_HEXAGON
    if (dsp_) dsp_->replay(slot_, last_);
#endif
    for (const auto c : commands_) {
      vk_.submit(c, done_);
#ifdef RIFE_HEXAGON
      if (dsp_) {
        try {
          dsp_->meanwhile();
        } catch (...) {
          vk_.wait(done_);
          throw;
        }
      }
#endif
      vk_.wait(done_);
    }
  }

 private:
  Vulkan& vk_;
  VkFence done_;
  std::vector<VkCommandBuffer> commands_;
#ifdef RIFE_HEXAGON
  HexagonNetwork* dsp_ = nullptr;
  int slot_ = 0, last_ = 0;
#endif
};
