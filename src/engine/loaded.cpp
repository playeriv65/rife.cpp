// The other engine: a second library with the same C interface, for CUDA (cuda/), on a Mac for Vulkan. It is opened when somebody asks for it, and lies beside
// the library or the program that this code is part of, or where the system looks for libraries.
#include <string>
#ifdef _WIN32
#include <windows.h>
#else
#include <dlfcn.h>
#endif

#include "../core/benchmark.h"
#include "../core/failure.h"
#include "engine.h"

namespace {

#ifdef _WIN32
const char* const kFile = "rife-cuda.dll";
using Handle = HMODULE;
Handle open_library() {
  HMODULE own = nullptr;
  GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, reinterpret_cast<LPCWSTR>(&open_library), &own);
  std::wstring path(32768, L'\0');
  path.resize(GetModuleFileNameW(own, path.data(), static_cast<DWORD>(path.size())));
  path = path.substr(0, path.find_last_of(L"\\/") + 1) + L"rife-cuda.dll";
  if (const Handle beside = LoadLibraryW(path.c_str())) return beside;
  return LoadLibraryW(L"rife-cuda.dll");
}
void* find(Handle library, const char* name) { return reinterpret_cast<void*>(GetProcAddress(library, name)); }
#else
#ifdef RIFE_METAL
const char* const kFile = "librife-vulkan.dylib";
#else
const char* const kFile = "librife-cuda.so";
#endif
using Handle = void*;
Handle open_library() {
  Dl_info own = {};
  if (dladdr(reinterpret_cast<void*>(&open_library), &own) && own.dli_fname) {
    const std::string path = own.dli_fname;
    if (const Handle beside = dlopen((path.substr(0, path.rfind('/') + 1) + kFile).c_str(), RTLD_NOW | RTLD_LOCAL)) return beside;
  }
  return dlopen(kFile, RTLD_NOW | RTLD_LOCAL);
}
void* find(Handle library, const char* name) { return dlsym(library, name); }
#endif

#define NETWORK(X) \
  X(open) X(close) X(level_ready) X(level_kernels) X(interpolate_one_of) X(prepare) X(release) X(pass) X(level_milliseconds) X(pick_level) X(set_gap)
#define FUNCTIONS(X) NETWORK(X) X(benchmark_frame) X(compare_on_gpu) X(gpu_count) X(describe_gpu) X(error_code) X(error)

struct Library {
#define X(name) decltype(&rife_##name) name = nullptr;
  FUNCTIONS(X)
#undef X
  Library() {
    const Handle library = open_library();
    if (!library) throw Failure(RIFE_NO_DEVICE, std::string("the engine for ") + kOther + " is a file of its own, " + kFile + ", which is not beside this one");
    const auto version = reinterpret_cast<decltype(&rife_version)>(find(library, "rife_version"));
    if (!version || std::string(version()) != rife_version())
      throw Failure(RIFE_NO_DEVICE, std::string(kFile) + " is of version " + (version ? version() : "?") + ", and this is " + rife_version());
#define X(name) name = reinterpret_cast<decltype(name)>(find(library, "rife_" #name));
    FUNCTIONS(X)
#undef X
  }
  void require(bool done) const {
    if (!done) throw Failure(error_code(), error());
  }
};
const Library& library() {
  static const Library one;
  return one;
}

class Loaded : public Engine {
 public:
  Loaded(const rife_options& options, const rife_video& video) : there_(library().open(&options, &video)) { library().require(there_); }
  ~Loaded() override { library().close(there_); }
  Loaded(const Loaded&) = delete;
  Loaded& operator=(const Loaded&) = delete;

  double interpolate(const rife_frame& a, const rife_frame& b, float t, int level, int outputs, const rife_output& out, const Beside* beside) override {
    if (beside) throw Failure(RIFE_BAD_ARGUMENT, "the picture in two halves is only made with Vulkan");
    rife_output o = out;
    library().require(library().interpolate_one_of(there_, &a, &b, t, level, outputs, &o) == RIFE_OK);
    return o.milliseconds;
  }
  void benchmark_frame(int level) override {
    if (!library().benchmark_frame) throw Failure(RIFE_NO_DEVICE, std::string(kFile) + " does not support benchmarking");
    library().require(library().benchmark_frame(there_, level) == RIFE_OK);
  }
  void prepare(const rife_frame& f, int level) override { library().require(library().prepare(there_, &f, level) == RIFE_OK); }
  void release(uint64_t id) override { library().release(there_, id); }
  double pass(const rife_frame& a, const rife_output& out) override {
    rife_output o = out;
    library().require(library().pass(there_, &a, &o) == RIFE_OK);
    return o.milliseconds;
  }
  rife_change compare(const rife_frame& a, const rife_frame& b) override {
    rife_change change = {};
    library().require(library().compare_on_gpu(there_, &a, &b, &change) == RIFE_OK);
    return change;
  }
  bool ready(int level) override {
    const int is = library().level_ready(there_, level);
    library().require(is >= 0);
    return is;
  }
  Kernels kernels(int level) const override {
    Kernels k = {};
    library().require(library().level_kernels(there_, level, &k.done, &k.needed) == RIFE_OK);
    return k;
  }
  double milliseconds(int level) const override { return library().level_milliseconds(there_, level); }
  int pick(double most, int best) override { return library().pick_level(there_, most, {best, 0}); }
  bool stop() override { return false; }  // its rife_close does not wait
  void set_gap(float gap) override { library().require(library().set_gap(there_, gap) == RIFE_OK); }
  std::vector<float> stages(int, uint64_t) override { return {}; }  // that library checks itself

 private:
  rife* const there_;
};

}  // namespace

std::unique_ptr<Engine> open_other(const rife_options& options, const rife_video& video) { return std::make_unique<Loaded>(options, video); }

int count_other_gpus() {
  const int n = library().gpu_count();
  library().require(n >= 0);
  return n;
}

const rife_gpu* describe_other_gpu(int gpu) {
  const rife_gpu* const g = library().describe_gpu(gpu);
  library().require(g);
  return g;
}
