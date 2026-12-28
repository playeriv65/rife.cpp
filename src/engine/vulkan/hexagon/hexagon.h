// The compute DSP of a Snapdragon with its matrix unit: a process there without root (FastRPC, unsigned), and memory that CPU, GPU and DSP share.
#pragma once
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

struct NetDesc;

class Hexagon {
 public:
  struct Unit {            // what the driver says about it
    int generation = 0;    // 81: Hexagon v81; 0: there is none
    uint32_t on_chip = 0;  // bytes of memory
    bool open = false;     // to programs without root
  };
  static Unit unit();
  // Whether the engine uses that of this device. untested: also of the generations that dsp/ is built for but that nobody has tried yet, for bench
  // (docs/hexagon.md)
  static bool usable(bool untested = false);
  static std::string program();     // the file with the program for this device's DSP
  static std::string program_id();  // a number made of its content; empty: it is not where the driver would look for it
  static constexpr int kEconomical = 2;

  // corner: voltage level (dsp/rife_dsp.idl), 0 is the fastest. on_chip: bytes of its memory, as if it had no more, for bench; 0: all
  explicit Hexagon(int corner = kEconomical, uint32_t on_chip = 0);
  ~Hexagon();
  Hexagon(const Hexagon&) = delete;
  Hexagon& operator=(const Hexagon&) = delete;

  bool fits(const NetDesc& network) const;  // whether it has room for it; the description (dsp/net.h) needs no addresses for that
  void allocate(size_t bytes);              // the shared memory, once
  int load(size_t description);             // a NetDesc at this byte of the memory: the number of the network
  // Stages first .. last of it: 0 is the encoder for the frame in `slot`, k + 1 block k. Returns when they are done; us: dsp/net.h
  std::vector<double> run(int network, int first, int last, int slot) const;

  // It has stopped, or does not answer: nothing more is given to it, and its process ends, so that a call that hangs there comes back
  void lose(const std::string& why);
  void require() const;  // throws DspFailure if it was lost

  char* memory = nullptr;
  size_t size = 0;
  int dma_buf = -1;

 private:
  uint64_t session_ = 0;
  std::string why_;
  std::atomic<bool> lost_{false};
};
