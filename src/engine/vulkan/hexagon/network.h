// With a shared buffer the GPU and DSP exchange words in one submission. Otherwise each DSP stage runs between two GPU submissions.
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

  // HexagonNetwork::share set up the DMA buffer or staged transfers.
  HexagonNetwork(Vulkan& vk, Hexagon& dsp, PackedWeights& weights, const Frames& frames, Size picture, int off);

  ~HexagonNetwork() override;
  Program encode(int slot, bool full_range, int chroma_location) override;
  Program flow_at(int i, int j, float run, int last) override;
  bool only_gpu() const override { return false; }
  void meanwhile() override;
  void replay(int slot, int last);  // reset the handshake for a recorded benchmark frame

 protected:
  void features(Program& p, int slot) override;
  void coarse_block(Program& p, int k, bool last, int slot0, int slot1) override;
  void full_resolution_block(Program& p, int k, int slot0, int slot1) override;

 private:
  size_t description(Size picture);  // writes the network into shared memory and returns its offset
  void stage(Program& p, int number, int slot, const Buf& in, const Buf& out);
  Buf luma[Frames::kSlots], encoded[Frames::kSlots], result[kMaxBlocks];
  static void wait(Program& p, uint32_t blocks);
  void tell(Program& p, int word, uint32_t value) const;
  uint32_t* word(int at) const;

  Hexagon& dsp;
  NetDesc* description_ = nullptr;  // in the shared memory
  std::vector<Buf> words;           // the page behind it, a buffer from each word on
  ConvMap cat[kMaxBlocks];
  Buf rows;                  // input of the full-resolution block
  const int index;           // of the network on the DSP
  std::vector<int> encodes;  // slots whose frames are new since the last call of `meanwhile`
  int last_ = -1;            // last block of the run that has begun; -1: none

  struct Events;
  std::unique_ptr<Events> events;
  void wait_for_result(Launch& l, uint32_t result) const;
  DspRelay relay;
};
