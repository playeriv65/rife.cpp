// The compute DSP of a Snapdragon with its matrix unit: a process there without root (FastRPC, unsigned), and memory that CPU, GPU and DSP share.
#pragma once
#include <cstddef>
#include <cstdint>
#include <vector>

class Hexagon {
 public:
  // Whether this device has one that dsp/ is built for, with enough on-chip memory, and open to programs without root (docs/hexagon.md)
  static bool present();
  static constexpr int kEconomical = 2;

  // bytes: of the shared memory. corner: voltage level (dsp/rife_dsp.idl), 0 is the fastest
  explicit Hexagon(size_t bytes, int corner = kEconomical);
  ~Hexagon();
  Hexagon(const Hexagon&) = delete;
  Hexagon& operator=(const Hexagon&) = delete;

  int load(size_t description);  // a NetDesc (dsp/net.h) at this byte of the memory: the number of the network
  // Stages first .. last of it: 0 is the encoder for the frame in `slot`, k + 1 block k. Returns when they are done; us: dsp/net.h
  std::vector<double> run(int network, int first, int last, int slot) const;

  char* memory = nullptr;
  size_t size;
  int dma_buf = -1;

 private:
  uint64_t session_ = 0;
};
