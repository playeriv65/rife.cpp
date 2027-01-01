// The compute DSP of a Snapdragon with its matrix unit: a process there without root (FastRPC, unsigned), and memory that CPU, GPU and DSP share.
#pragma once
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

struct NetDesc;

class DspRelay;
class Hexagon {
 public:
  struct Unit {            // what the driver says about it
    int generation = 0;    // 81: Hexagon v81; 0: there is none
    uint32_t on_chip = 0;  // bytes of memory
    bool open = false;     // to programs without root
    std::string program() const;
    std::string program_id() const;  // empty when unavailable or closed to apps
  };
  static Unit unit();
  static constexpr int kEconomical = 2;

  // corner: voltage level (dsp/calls.h), 0 is the fastest. on_chip: bytes of its memory, as if it had no more, for bench; 0: all
  explicit Hexagon(int corner = kEconomical, uint32_t on_chip = 0);
  ~Hexagon();
  Hexagon(const Hexagon&) = delete;
  Hexagon& operator=(const Hexagon&) = delete;

  bool fits(const NetDesc& network) const;  // whether it has room for it; the description (dsp/net.h) needs no addresses for that
  enum class Heap { cached, uncached };
  void allocate(size_t bytes, Heap heap);
  void map();
  void probe(unsigned round) const;
  void release();
  int load(size_t description);  // a NetDesc at this byte of the memory: the number of the network
  // Stages first .. last of it: 0 is the encoder for the frame in `slot`, k + 1 block k. Returns when they are done; us: dsp/net.h
  std::vector<double> run(int network, int first, int last, int slot) const;

  // It has stopped, or does not answer: nothing more is given to it, and its process ends, so that a call that hangs there comes back
  void lose(const std::string& why);
  void require() const;  // throws DspFailure if it was lost

  void write(size_t at, const void* from, size_t bytes);
  void copy(DspRelay& relay, size_t at, char* host, size_t bytes, bool to_dsp);
  size_t size = 0;
  std::string shared_diagnostic;
  uint64_t copied_bytes = 0;
  double dsp_ms = 0;
  double copy_ms = 0;  // time copying maps, including DMA buffer synchronization
  int dma_buf = -1;
  uint32_t weights = 0, weight_bytes = 0;  // one set of filters shared by all picture sizes

 private:
  friend class HexagonNetwork;  // control words in the imported buffer
  std::string stage_latency();
  char* memory = nullptr;
  void sync(uint64_t flags);
  bool mapped_ = false;
  uint64_t session_ = 0;
  std::string why_;
  std::atomic<bool> lost_{false};
};
