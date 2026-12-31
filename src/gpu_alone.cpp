// In place of engine/loaded.cpp and tuned.cpp in a library that computes with Vulkan and on the processor only: the one for apps on Android
// (cmake/android.cmake)
#include "core/failure.h"
#include "engine/engine.h"
#include "tuned.h"

namespace {
[[noreturn]] void refuse() { throw Failure(RIFE_NO_DEVICE, "this library computes on the GPU with Vulkan, or on the processor"); }
}  // namespace

std::unique_ptr<Engine> open_other(const rife_options&, const rife_video&) { refuse(); }
const rife_gpu* describe_other_gpu(int) { refuse(); }
int count_other_gpus() { refuse(); }

Remembered remembered(const std::string&, const std::string&, const char*) { return {}; }
