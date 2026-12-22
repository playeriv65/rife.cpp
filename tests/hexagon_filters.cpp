// The filters for the DSP as the tests load them.
#include <cstring>

#include "../src/engine/vulkan/hexagon/filters.h"

#ifdef _WIN32
#define EXPORT extern "C" __declspec(dllexport)
#else
#define EXPORT extern "C" __attribute__((visibility("default")))
#endif

// Their number; they are written if `out` has room for it
EXPORT size_t hexagon_filters_of(const char* model, uint16_t* out, size_t room) {
  const std::vector<uint16_t> all = hexagon_filters(Model(model));
  if (all.size() <= room) std::memcpy(out, all.data(), all.size() * 2);
  return all.size();
}
