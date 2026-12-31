// The network on GPU and DSP together. The GPU samples: luma picture, inputs of the blocks (that of the full-resolution one with its first convolution), output
// frame. The DSP computes every other convolution. Both take turns inside one submission: the GPU writes a word when an input is there, which the DSP polls;
// the DSP writes a word when its output is there, on which a thread of the host sleeps to set the event that the GPU waits for.
#pragma once
#include <memory>
#include <vector>

#include "../network.h"
#include "hexagon.h"
#include "relay.h"

struct NetDesc;

class HexagonNetwork : public Network {
 public:
  static bool fits(const Hexagon& dsp, const Model& model, Size picture);
  static void share(Vulkan& vk, Hexagon& dsp, size_t bytes, const std::vector<uint16_t>& filters);
  static size_t memory(const Model& model, Size picture);  // bytes that one takes of the shared memory

  // `dsp.memory` is what `vk` shares, and it is sharing (Vulkan::share)
  HexagonNetwork(Vulkan& vk, Hexagon& dsp, PackedWeights& weights, const Frames& frames, Size picture, int off);
  ~HexagonNetwork() override;

  Program encode(int slot, bool full_range, int chroma_location) override;
  Program flow_at(int i, int j, float run, int last) override;
  bool only_gpu() const override { return false; }
  void meanwhile() override;

 protected:
  void features(Program& p, int slot) override;
  void coarse_block(Program& p, int k, bool last, int slot0, int slot1) override;
  void full_resolution_block(Program& p, int k, int slot0, int slot1) override;

 private:
  size_t description(Size picture);  // writes the network into shared memory and returns its offset
  void wait(Program& p, std::vector<VkEvent> events) const;
  void tell(Program& p, int word, uint32_t value) const;
  uint32_t* word(int at) const;

  Hexagon& dsp;
  NetDesc* d;              // in the shared memory
  std::vector<Buf> words;  // the page behind it, a buffer from each word on
  ConvMap cat[kMaxBlocks];
  Buf rows;                  // input of the full-resolution block
  const int index;           // of the network on the DSP
  std::vector<int> encodes;  // slots whose frames are new since the last call of `meanwhile`
  int last_ = -1;            // last block of the run that has begun; -1: none
  struct Events;
  std::unique_ptr<Events> events;
  DspRelay relay;
};
