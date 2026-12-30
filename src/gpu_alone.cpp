// In place of engine/loaded.cpp, engine/cpu/ and tuned.cpp in a library that only computes on the GPU itself, with Vulkan: the one for apps on Android
// (cmake/android.cmake)
#include "core/failure.h"
#include "engine/engine.h"
#include "tuned.h"

namespace {
[[noreturn]] void refuse() { throw Failure(RIFE_NO_DEVICE, "this library computes on the GPU with Vulkan only"); }
}  // namespace

std::unique_ptr<Engine> open_other(const rife_options&, const rife_video&) { refuse(); }
const rife_gpu* describe_other_gpu(int) { refuse(); }
int count_other_gpus() { refuse(); }
std::unique_ptr<Engine> open_cpu(const Model&, const rife_options&, const rife_video&) { refuse(); }
const Engine::Gpu& describe_cpu() { refuse(); }

Remembered remembered(const std::string&, const std::string&, const char*) { return {}; }
