#include "hexagon.h"

#include <dlfcn.h>

#include <cstdio>
#include <cstdlib>
#include <string>

#include "../../../core/failure.h"
#include "remote.h"
#include "rife_dsp.h"

namespace {

// The driver's library is opened when it is needed, so that this one also loads on phones without it
template <class F>
F driver(const char* name) {
  static void* const library = dlopen("libcdsprpc.so", RTLD_NOW);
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
// The driver looks for librife_dsp_skel.so in this variable's folders: that of this library, unless the caller has set it
void find_program() {
  Dl_info me;
  char path[4096];
  if (std::getenv("ADSP_LIBRARY_PATH") || !dladdr(reinterpret_cast<void*>(&find_program), &me) || !realpath(me.dli_fname, path)) return;
  const std::string file = path;
  setenv("ADSP_LIBRARY_PATH", file.substr(0, file.rfind('/')).c_str(), 0);
}

}  // namespace

// What the generated side of the call (rife_dsp_stub.c) expects from the driver's library
extern "C" {
int remote_handle64_open(const char* name, remote_handle64* h) {
  const auto f = driver<decltype(&remote_handle64_open)>("remote_handle64_open");
  return f ? f(name, h) : -1;
}
int remote_handle64_invoke(remote_handle64 h, uint32_t scalars, remote_arg* args) {
  static const auto f = driver<decltype(&remote_handle64_invoke)>("remote_handle64_invoke");
  return f ? f(h, scalars, args) : -1;
}
int remote_handle64_close(remote_handle64 h) {
  const auto f = driver<decltype(&remote_handle64_close)>("remote_handle64_close");
  return f ? f(h) : -1;
}
}

bool Hexagon::present() {
  const auto ask = driver<decltype(&remote_handle_control)>("remote_handle_control");
  const auto of = [&](uint32_t attribute) {
    remote_dsp_capability c = {CDSP_DOMAIN_ID, attribute, 0};
    return ask(DSPRPC_GET_DSP_INFO, &c, sizeof(c)) ? 0 : c.capability;
  };
  constexpr uint32_t kChip = 8 << 20;
  // not asked: HMX_SUPPORT_DEPTH, which is 0 on the OnePlus 15 although the unit is there
  return ask && (of(ARCH_VER) & 0xff) == RIFE_HEXAGON_ARCH && of(UNSIGNED_PD_SUPPORT) && of(VTCM_PAGE) * of(VTCM_COUNT) >= kChip;
}

Hexagon::Hexagon(size_t bytes, int corner) : size((bytes + 4095) / 4096 * 4096) {
  constexpr int kSystemHeap = 25, kCached = 1;
  memory = static_cast<char*>(needed<void* (*)(int, uint32_t, size_t)>("rpcmem_alloc2")(kSystemHeap, kCached, size));
  if (!memory) throw Failure(RIFE_FAILED, std::to_string(size >> 20) + " MB of shared memory");
  dma_buf = needed<int (*)(void*)>("rpcmem_to_fd")(memory);
  find_program();
  remote_rpc_control_unsigned_module own = {CDSP_DOMAIN_ID, 1};
  check(needed<decltype(&remote_session_control)>("remote_session_control")(DSPRPC_CONTROL_UNSIGNED_MODULE, &own, sizeof(own)),
        "it takes no programs of others");
  check(rife_dsp_open(rife_dsp_URI "&_dom=cdsp", &session_),
        "librife_dsp_skel.so does not start; it belongs into the folder of this library, or into one that ADSP_LIBRARY_PATH names");
  remote_rpc_control_latency latency = {RPC_ADAPTIVE_QOS, 100};
  check(needed<decltype(&remote_handle64_control)>("remote_handle64_control")(session_, DSPRPC_CONTROL_LATENCY, &latency, sizeof(latency)), "latency");
  uint32_t info[5];
  check(rife_dsp_start(session_, 0, static_cast<uint32_t>(corner), 0, info, 5), "its units do not start");
  check(needed<int (*)(int, int, void*, int, size_t, int)>("fastrpc_mmap")(CDSP_DOMAIN_ID, dma_buf, memory, 0, size, FASTRPC_MAP_FD), "shared memory");
  check(rife_dsp_map(session_, static_cast<uint32_t>(dma_buf), static_cast<uint32_t>(size)), "shared memory");
}

Hexagon::~Hexagon() {
  if (session_) rife_dsp_close(session_);
  if (memory) needed<void (*)(void*)>("rpcmem_free")(memory);
}

int Hexagon::load(size_t description) {
  int network = -1;
  check(rife_dsp_load(session_, static_cast<uint32_t>(dma_buf), static_cast<uint32_t>(description), &network), "the network does not fit");
  return network;
}

std::vector<double> Hexagon::run(int network, int first, int last, int slot) const {
  std::vector<double> us(size_t{3} * (last - first + 1));
  check(rife_dsp_run(session_, network, static_cast<uint32_t>(first), static_cast<uint32_t>(last), static_cast<uint32_t>(slot), us.data(),
                     static_cast<int>(us.size())),
        "it stopped");
  return us;
}
