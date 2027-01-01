#include "hexagon.h"

#include <dlfcn.h>
#include <linux/dma-buf.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include <cerrno>
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <sstream>
#include <string>

#include "../../../core/failure.h"
#include "AEEStdErr.h"
#include "dsp/calls.h"
#include "dsp/net.h"
#include "relay.h"
#include "remote.h"
#include "rpcmem.h"

namespace {

void* open_driver() {
  constexpr char kName[] = "libcdsprpc.so";
  if (void* const library = dlopen(kName, RTLD_NOW)) return library;
  // A program that an app starts from its own folder is not in the app's linker namespace but in that of the system's programs, which get to the libraries of
  // the phone's maker with this function of the system
  void* const system = dlopen("libvndksupport.so", RTLD_NOW);
  const auto load = system ? reinterpret_cast<void* (*)(const char*, int)>(dlsym(system, "android_load_sphal_library")) : nullptr;
  return load ? load(kName, RTLD_NOW) : nullptr;
}
// The driver's library is opened when it is needed, so that this one also loads on phones without it
template <class F>
F driver(const char* name) {
  static void* const library = open_driver();
  return library ? reinterpret_cast<F>(dlsym(library, name)) : nullptr;
}
template <class F>
F needed(const char* name) {
  const F f = driver<F>(name);
  if (!f) throw Failure(RIFE_NO_DEVICE, "the driver of the DSP has no " + std::string(name));
  return f;
}
void check(int error, const char* what) {
  if (!error) return;
  char code[24];
  std::snprintf(code, sizeof(code), " (0x%x)", static_cast<unsigned>(error));
  throw Failure(RIFE_NO_DEVICE, "the DSP does not work: " + std::string(what) + code);
}

int latency(uint64_t session, remote_rpc_control_latency request) {
  return needed<decltype(&remote_handle64_control)>("remote_handle64_control")(session, DSPRPC_CONTROL_LATENCY, &request, sizeof(request));
}

constexpr remote_rpc_control_latency kAdaptive = {RPC_ADAPTIVE_QOS, 100};

// The driver looks for that program in this variable's folders, with ; between them: that of this library, unless the caller has set it
std::string folders() {
  if (const char* const given = std::getenv("ADSP_LIBRARY_PATH")) return given;
  Dl_info me;
  char path[4096];
  if (!dladdr(reinterpret_cast<void*>(&folders), &me) || !realpath(me.dli_fname, path)) return "";
  const std::string file = path;
  return file.substr(0, file.rfind('/'));
}

void end_process() {
  remote_rpc_process_clean_params own = {CDSP_DOMAIN_ID};
  if (const auto control = driver<decltype(&remote_session_control)>("remote_session_control")) control(FASTRPC_REMOTE_PROCESS_KILL, &own, sizeof(own));
}

// One of dsp/calls.h: at most one block of bytes there and one back
int call(uint64_t session, int method, const void* in, size_t in_bytes, void* out = nullptr, size_t out_bytes = 0) {
  static const auto invoke = needed<decltype(&remote_handle64_invoke)>("remote_handle64_invoke");
  remote_arg args[2] = {};
  int n = 0;
  if (in) args[n++].buf = {const_cast<void*>(in), in_bytes};
  if (out) args[n++].buf = {out, out_bytes};
  const auto run = [&] { return invoke(session, REMOTE_SCALARS_MAKE(method, in ? 1 : 0, out ? 1 : 0), args); };
  if (method == CALL_RUN) return run();  // the submitter bounds the wait for each stage
  DspReturn returned;
  bool expired = false;
  std::thread watchdog([&] {
    returned.wait(std::chrono::seconds(1), [&] {
      expired = true;
      end_process();
    });
  });
  const int error = run();
  returned.finish();
  watchdog.join();
  if (expired) throw DspFailure("DSP setup call " + std::to_string(method) + " timed out");
  return error;
}
void end_session(uint64_t session) {
  if (const auto f = driver<decltype(&remote_handle64_close)>("remote_handle64_close")) f(session);
}

}  // namespace

Hexagon::Unit Hexagon::unit() {
  Unit u;
  const auto ask = driver<decltype(&remote_handle_control)>("remote_handle_control");
  if (!ask) return u;
  const auto of = [&](uint32_t attribute) {
    remote_dsp_capability c = {CDSP_DOMAIN_ID, attribute, 0};
    return ask(DSPRPC_GET_DSP_INFO, &c, sizeof(c)) ? 0 : c.capability;
  };
  const uint32_t version = of(ARCH_VER) & 0xff;  // 0x81
  u.generation = static_cast<int>(version / 16 * 10 + version % 16);
  u.on_chip = of(VTCM_PAGE) * of(VTCM_COUNT), u.open = of(UNSIGNED_PD_SUPPORT);
  return u;  // HMX_SUPPORT_DEPTH says nothing: it is 0 on the OnePlus 15, which has the matrix unit
}

std::string Hexagon::Unit::program() const { return "librife_dsp_v" + std::to_string(generation) + ".so"; }

std::string Hexagon::Unit::program_id() const {
  if (!open || !generation) return {};
  std::istringstream all(folders());
  for (std::string folder; std::getline(all, folder, ';');) {
    std::ifstream file(folder + "/" + program(), std::ios::binary);
    if (!file) continue;
    uint32_t h = 2166136261u;  // FNV-1a
    for (std::istreambuf_iterator<char> c(file), end; c != end; ++c) h = (h ^ static_cast<unsigned char>(*c)) * 16777619u;
    char text[9];
    std::snprintf(text, sizeof(text), "%08x", static_cast<unsigned>(h));
    return text;
  }
  return "";
}

Hexagon::Hexagon(int corner, uint32_t on_chip) {
  setenv("ADSP_LIBRARY_PATH", folders().c_str(), 0);
  remote_rpc_control_unsigned_module own = {CDSP_DOMAIN_ID, 1};
  check(needed<decltype(&remote_session_control)>("remote_session_control")(DSPRPC_CONTROL_UNSIGNED_MODULE, &own, sizeof(own)),
        "it takes no programs of others");
  const std::string file = unit().program();
  check(needed<decltype(&remote_handle64_open)>("remote_handle64_open")(("file:///" + file + "?rife_dsp_skel_handle_invoke&_modver=1.0&_dom=cdsp").c_str(),
                                                                        &session_),
        (file + " does not start; it belongs into the folder of this library, or into one that ADSP_LIBRARY_PATH names").c_str());
  try {
    check(latency(session_, kAdaptive), "latency");
    const StartCall start = {static_cast<uint32_t>(corner), on_chip};
    const int error = call(session_, CALL_START, &start, sizeof(start));
    const unsigned code = static_cast<unsigned>(error) - DSP_AEE_EOFFSET;
    check(error, code == AEE_EUNSUPPORTED ? "cannot query hardware threads or 128-byte HVX units"
                 : code == AEE_EBADITEM   ? "need at least five hardware threads for HVX, DMA and HMX"
                 : code == AEE_EBADMETRIC ? "cannot read the DSP timer frequency"
                 : code == AEE_ENOMEMORY  ? "cannot get on-chip memory"
                                          : "its units do not start, or another program has them");
    int32_t works = 0;
    check(call(session_, CALL_MATRIX, nullptr, 0, &works, sizeof(works)), "matrix check failed");
    if (!works) throw Failure(RIFE_NO_DEVICE, "the DSP returned a wrong fp16 matrix product");
  } catch (...) {
    end_session(session_);
    throw;
  }
}

// Most staged calls finish within two milliseconds. After that the CPU sleeps until the driver wakes it.
std::string Hexagon::stage_latency() {
  const int error = latency(session_, {RPC_POLL_QOS, 2000});
  if (!error) return ", RPC_POLL_QOS requested for 2000 us";
  check(latency(session_, kAdaptive), "restoring adaptive latency");
  return ", RPC_POLL_QOS refused (" + std::to_string(error) + "), RPC_ADAPTIVE_QOS 100 us";
}

bool Hexagon::fits(const NetDesc& network) const {
  int32_t yes = 0;
  check(call(session_, CALL_FITS, &network, sizeof(network), &yes, sizeof(yes)), "the size of the network");
  return yes != 0;
}

void Hexagon::allocate(size_t bytes, Heap heap) {
  const auto alloc2 = driver<decltype(&rpcmem_alloc2)>("rpcmem_alloc2");
  // Check before rounding up: the old allocator takes an int and MapCall carries a uint32_t.
  const long page = sysconf(_SC_PAGESIZE);
  if (page <= 0) throw Failure(RIFE_FAILED, "cannot get the page size for shared memory");
  const auto alignment = static_cast<size_t>(page);
  if (alignment > UINT32_MAX || bytes > UINT32_MAX - (alignment - 1)) throw Failure(RIFE_FAILED, "the shared memory is too large to map on the DSP");
  size = (bytes + alignment - 1) / alignment * alignment;
  const auto flags = heap == Heap::cached ? RPCMEM_DEFAULT_FLAGS : RPCMEM_FLAG_UNCACHED;
  if (!alloc2 && size > INT_MAX) throw Failure(RIFE_FAILED, "the shared memory size exceeds INT_MAX for rpcmem_alloc");
  memory = static_cast<char*>(alloc2 ? alloc2(RPCMEM_HEAP_ID_SYSTEM, flags, size)
                                     : needed<decltype(&rpcmem_alloc)>("rpcmem_alloc")(RPCMEM_HEAP_ID_SYSTEM, flags, static_cast<int>(size)));
  if (!memory) throw Failure(RIFE_FAILED, std::to_string(size >> 20) + " MB of shared memory");
  dma_buf = needed<decltype(&rpcmem_to_fd)>("rpcmem_to_fd")(memory);
  if (dma_buf < 0) throw Failure(RIFE_FAILED, "rpcmem_to_fd failed");
}

// DMA_BUF_IOCTL_SYNC handles CPU cache ownership. The caller waits for the producer separately.
void Hexagon::sync(uint64_t flags) {
  dma_buf_sync request = {flags};
  for (;;) {
    if (ioctl(dma_buf, DMA_BUF_IOCTL_SYNC, &request) == 0) return;
    if (errno != EINTR && errno != EAGAIN) throw DspFailure(std::string("DMA_BUF_IOCTL_SYNC: ") + std::strerror(errno));
  }
}

void Hexagon::write(size_t at, const void* from, size_t bytes) {
  sync(DMA_BUF_SYNC_START | DMA_BUF_SYNC_WRITE);
  if (from)
    std::memcpy(memory + at, from, bytes);
  else
    std::memset(memory + at, 0, bytes);
  sync(DMA_BUF_SYNC_END | DMA_BUF_SYNC_WRITE);
}

void Hexagon::copy(DspRelay& relay, size_t at, char* host, size_t bytes, bool to_dsp) {
  const auto access = to_dsp ? DMA_BUF_SYNC_WRITE : DMA_BUF_SYNC_READ;
  sync(DMA_BUF_SYNC_START | access);
  if (to_dsp)
    relay.copy(memory + at, host, bytes);
  else
    relay.copy(host, memory + at, bytes);
  sync(DMA_BUF_SYNC_END | access);
}

void Hexagon::map() {
  check(needed<decltype(&fastrpc_mmap)>("fastrpc_mmap")(CDSP_DOMAIN_ID, dma_buf, memory, 0, size, FASTRPC_MAP_FD), "shared memory");
  mapped_ = true;
  const MapCall map = {static_cast<uint32_t>(dma_buf), static_cast<uint32_t>(size)};
  check(call(session_, CALL_MAP, &map, sizeof(map)), "shared memory");
}

void Hexagon::probe(unsigned round) const {
  const ProbeCall c = {static_cast<uint32_t>(dma_buf), round};
  check(call(session_, CALL_PROBE, &c, sizeof(c)), "GPU to DSP probe");
}

Hexagon::~Hexagon() {
  if (session_) end_session(session_);
  release();
}

void Hexagon::release() {
  if (mapped_) {
    if (const auto unmap = driver<decltype(&fastrpc_munmap)>("fastrpc_munmap")) unmap(CDSP_DOMAIN_ID, dma_buf, memory, size);
    mapped_ = false;
  }
  if (memory) {
    if (const auto free = driver<decltype(&rpcmem_free)>("rpcmem_free")) free(memory);
  }
  memory = nullptr, dma_buf = -1, size = 0;
}

void Hexagon::lose(const std::string& why) {
  if (lost_) return;
  why_ = why, lost_ = true;
  end_process();
}

void Hexagon::require() const {
  if (lost_) throw DspFailure(why_);
}

int Hexagon::load(size_t description) {
  const LoadCall c = {static_cast<uint32_t>(dma_buf), static_cast<uint32_t>(description)};
  int32_t network = -1;
  check(call(session_, CALL_LOAD, &c, sizeof(c), &network, sizeof(network)), "the network does not fit");
  return network;
}

std::vector<double> Hexagon::run(int network, int first, int last, int slot) const {
  const auto stages = static_cast<size_t>(last - first + 1);
  std::vector<double> us(3 * stages);
#ifdef RIFE_FAULTS
  // To see on a phone what follows: RIFE_DSP_ENDS is the number of calls after which its process there ends
  static std::atomic<int> calls{0};
  if (const char* const most = std::getenv("RIFE_DSP_ENDS"); most && ++calls > std::atoi(most)) end_process();
#endif
  const RunCall c = {network, static_cast<uint32_t>(first), static_cast<uint32_t>(last), static_cast<uint32_t>(slot)};
  check(call(session_, CALL_RUN, &c, sizeof(c), us.data(), us.size() * sizeof(double)), "it stopped");
  return us;
}
