#include "processor.h"

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cstdint>
#include <fstream>
#include <set>
#include <thread>
#include <vector>

#include "pool.h"

#if defined(__x86_64__) || defined(_M_X64)
#define RIFE_X86
#include <xmmintrin.h>
#ifdef _MSC_VER
#include <intrin.h>
#else
#include <cpuid.h>
#endif
#elif (defined(__aarch64__) && (defined(_WIN32) || defined(__linux__))) || (defined(__arm__) && defined(__ANDROID__))  // Windows on ARM asks for NEON itself
#define RIFE_NEON
#ifdef __arm__
#include <sys/auxv.h>
#endif
#endif
#ifdef _WIN32
#include <windows.h>
#elif defined(__linux__)
#include <sched.h>
#include <unistd.h>
#endif

namespace cpu {
namespace {

#ifdef RIFE_X86
struct Registers {
  uint32_t a = 0, b = 0, c = 0, d = 0;
};
Registers ask(uint32_t leaf, uint32_t part = 0) {
  Registers r;
#ifdef _MSC_VER
  int v[4];
  __cpuidex(v, static_cast<int>(leaf), static_cast<int>(part));
  r.a = v[0], r.b = v[1], r.c = v[2], r.d = v[3];
#else
  __cpuid_count(leaf, part, r.a, r.b, r.c, r.d);
#endif
  return r;
}
uint64_t kept_registers() {  // by the system when it changes from one program to another
#ifdef _MSC_VER
  return _xgetbv(0);
#else
  uint32_t low = 0, high = 0;  // NOLINT(misc-const-correctness): the instruction below writes them
  __asm__("xgetbv" : "=a"(low), "=d"(high) : "c"(0));
  return static_cast<uint64_t>(high) << 32 | low;
#endif
}
bool has_avx2() {
  if (ask(0).a < 7) return false;
  constexpr uint32_t kFma = 1u << 12, kSaved = 1u << 27, kAvx = 1u << 28, kF16c = 1u << 29, kFirst = kFma | kSaved | kAvx | kF16c, kAvx2 = 1u << 5;
  constexpr uint64_t kXmmAndYmm = 6;
  return (ask(1).c & kFirst) == kFirst && (kept_registers() & kXmmAndYmm) == kXmmAndYmm && (ask(7).b & kAvx2);
}
std::string brand() {
  constexpr uint32_t kFrom = 0x80000002;
  if (ask(0x80000000).a < kFrom + 2) return "";
  std::string name;
  for (uint32_t leaf = kFrom; leaf < kFrom + 3; ++leaf) {
    const Registers r = ask(leaf);
    for (const uint32_t v : {r.a, r.b, r.c, r.d})
      for (int i = 0; i < 4; ++i) name += static_cast<char>(v >> 8 * i & 255);
  }
  name = name.c_str();  // it ends with zeros
  for (const char* const noise : {"(R)", "(TM)", "(tm)", " Processor", " CPU"})
    for (size_t at = name.find(noise); at != std::string::npos; at = name.find(noise)) name.erase(at, std::string(noise).size());
  name.erase(std::unique(name.begin(), name.end(), [](char a, char b) { return a == ' ' && b == ' '; }), name.end());
  name.erase(0, name.find_first_not_of(' ')), name.erase(name.find_last_not_of(' ') + 1);
  return name;
}
#endif

uint64_t memory() {
#ifdef _WIN32
  MEMORYSTATUSEX s = {};
  s.dwLength = sizeof(s);
  return GlobalMemoryStatusEx(&s) ? s.ullTotalPhys : 0;
#elif defined(__linux__)
  const long pages = sysconf(_SC_PHYS_PAGES), bytes = sysconf(_SC_PAGE_SIZE);
  return pages > 0 && bytes > 0 ? static_cast<uint64_t>(pages) * static_cast<uint64_t>(bytes) : 0;
#else
  return 0;
#endif
}

}  // namespace

int cores() {
#ifdef _WIN32
  DWORD_PTR mine = 0, all = 0;
  DWORD bytes = 0;
  GetLogicalProcessorInformation(nullptr, &bytes);
  std::vector<SYSTEM_LOGICAL_PROCESSOR_INFORMATION> list(bytes / sizeof(SYSTEM_LOGICAL_PROCESSOR_INFORMATION));
  if (GetProcessAffinityMask(GetCurrentProcess(), &mine, &all) && !list.empty() && GetLogicalProcessorInformation(list.data(), &bytes)) {
    const auto n = std::count_if(list.begin(), list.end(), [&](const auto& i) { return i.Relationship == RelationProcessorCore && (i.ProcessorMask & mine); });
    if (n) return static_cast<int>(n);
  }
#elif defined(__linux__)
  // The mask spans the kernel's possible CPUs, including offline ones.
  std::vector<cpu_set_t> mine(1);
  for (; mine.size() <= static_cast<size_t>(INT32_MAX / CPU_SETSIZE); mine.resize(2 * mine.size())) {
    if (sched_getaffinity(0, mine.size() * sizeof(cpu_set_t), mine.data())) {
      if (errno == EINVAL) continue;
      break;
    }
    std::set<std::string> found;
    for (int i = 0; i < static_cast<int>(mine.size()) * CPU_SETSIZE; ++i) {
      if (!CPU_ISSET(i % CPU_SETSIZE, &mine[i / CPU_SETSIZE])) continue;
      std::string threads;
      std::ifstream("/sys/devices/system/cpu/cpu" + std::to_string(i) + "/topology/thread_siblings_list") >> threads;
      found.insert(threads.empty() ? std::to_string(i) : threads);
    }
    return std::max(1, static_cast<int>(found.size()));
  }
#endif
  return static_cast<int>(std::max(1u, std::thread::hardware_concurrency()));
}

const Processor& processor() {
  static const Processor one = [] {
    Processor p;
#ifdef RIFE_X86
    p.x86 = true, p.name = brand(), p.avx2 = has_avx2();
#endif
#ifdef RIFE_NEON
#ifdef __arm__
    constexpr unsigned long kNeeded = HWCAP_NEON | HWCAP_VFPv4;  // Cortex-A8 and A9 have no VFPv4
    p.neon = (getauxval(AT_HWCAP) & kNeeded) == kNeeded, p.name = "ARM processor";
#else
    p.neon = true, p.name = "ARM processor";  // the system knows a number and no name
#endif
#endif
    if (p.name.empty()) p.name = "Processor";
    p.memory = memory();
    return p;
  }();
  return one;
}

const Kernels* kernels() {
#ifdef RIFE_X86
  if (processor().avx2) return &avx2();
#endif
#ifdef RIFE_NEON
  if (processor().neon) return &neon();
#endif
  return nullptr;
}

#ifdef RIFE_X86
void Pool::pause() { _mm_pause(); }
NoTiny::NoTiny() : before_(_mm_getcsr()) { _mm_setcsr(before_ | 0x8040); }
NoTiny::~NoTiny() { _mm_setcsr(before_); }
#elif defined(RIFE_NEON)
void Pool::pause() { __asm__ volatile("isb"); }  // about as long as the pause of x86; `yield` does nothing on most
#ifdef __arm__
// NEON does it anyway with 32 bits; this is for what is computed number by number
NoTiny::NoTiny() : before_(0) {
  __asm__ volatile("vmrs %0, fpscr" : "=r"(before_));
  __asm__ volatile("vmsr fpscr, %0" : : "r"(before_ | 1u << 24));
}
NoTiny::~NoTiny() { __asm__ volatile("vmsr fpscr, %0" : : "r"(before_)); }
#else
NoTiny::NoTiny() : before_(0) {
  uint64_t state = 0;  // NOLINT(misc-const-correctness): the instruction below writes it
  __asm__ volatile("mrs %0, fpcr" : "=r"(state));
  before_ = static_cast<unsigned>(state);
  constexpr uint64_t kTinyIsZero = 1u << 24;
  __asm__ volatile("msr fpcr, %0" : : "r"(state | kTinyIsZero));
}
NoTiny::~NoTiny() { __asm__ volatile("msr fpcr, %0" : : "r"(static_cast<uint64_t>(before_))); }
#endif
#else
void Pool::pause() { std::this_thread::yield(); }
NoTiny::NoTiny() : before_(0) {}
NoTiny::~NoTiny() = default;
#endif

// Yield for short delays. Sleep for longer ones so a lower-priority worker can finish too.
void Pool::wait_for_rows() {
  const auto until = std::chrono::steady_clock::now() + std::chrono::milliseconds(2);
  while (inside_ && std::chrono::steady_clock::now() < until) std::this_thread::yield();
  // Each worker finishes a finite range and still holds pointers to the caller's stack.
  while (inside_) std::this_thread::sleep_for(std::chrono::microseconds(1));
}

void Pool::live() {
  const NoTiny none;
  for (uint32_t seen = 0;;) {
    for (int i = 0; i < kLooks && turn_ == seen; ++i) pause();
    if (turn_ == seen) {
      std::unique_lock<std::mutex> lock(mutex_);
      wake_.wait(lock, [&] { return turn_ != seen; });
    }
    seen = turn_;
    {
      const std::lock_guard<std::mutex> lock(mutex_);
      if (ended_) return;
    }
    ++inside_;
    if (open_) work();
    --inside_;
  }
}

}  // namespace cpu
