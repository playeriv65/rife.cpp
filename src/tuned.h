// What rife_tune has found on a GPU: a file beside the compiled kernels, one per GPU. Whoever deletes it has the usual cuts again.
#pragma once
#include <string>

#include "engine/engine.h"

struct Remembered {
  Tuning tuning;
  std::string kernels;  // that it is for
  bool old = false;     // from another driver or version of the library: empty
};
Remembered remembered(const std::string& gpu_id, const std::string& driver, const char* cache);  // cache: rife_options
void remember(const Engine::Gpu& gpu, const char* cache, const std::string& kernels, const Tuning& tuning);
void forget(const std::string& gpu_id, const char* cache);

inline Tuning tuned(const Engine::Gpu& gpu, const char* cache, const std::string& kernels) {
  const Remembered r = remembered(gpu.id, gpu.driver, cache);
  return r.kernels == kernels ? r.tuning : Tuning{};
}
