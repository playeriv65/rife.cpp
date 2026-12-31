// Write the actual packed modules and the code Vulkan::compile would submit, without a driver.
#include <fstream>
#include <iostream>

#include "../src/engine/vulkan/vulkan.cpp"  // NOLINT(bugprone-suspicious-include): adapted is private to this file.

const std::map<std::string, Spirv>& measuring_kernels();
const std::map<std::string, Spirv>& opponent_kernels();
const std::map<std::string, Spirv>& sample_kernels();
const std::map<std::string, Spirv>& search_kernels();

namespace {
void write_module(const std::string& path, const uint32_t* data, size_t words) {
  std::ofstream file(path, std::ios::binary);
  file.exceptions(std::ios::failbit | std::ios::badbit);
  file.write(reinterpret_cast<const char*>(data), static_cast<std::streamsize>(words * 4));
}
}  // namespace

int main() {
  std::map<std::string, Spirv> kernels;
  for (const auto* set : {&embedded_kernels(), &measuring_kernels(), &opponent_kernels(), &sample_kernels(), &search_kernels()})
    for (const auto& [key, s] : *set) {
      if (!kernels.emplace(key, s).second) throw std::runtime_error("duplicate kernel " + key);
      write_module(key + ".spv", s.all().data() + s.at, s.words);
    }
  std::cout << kernels.size() << '\n' << std::flush;
  std::string name, path;
  int fp16, round, count;
  while (std::cin >> name >> path >> fp16 >> round >> count) {
    std::vector<int> values(count);
    for (int& v : values) std::cin >> v;
    uint32_t group[3];
    uint64_t shared = 0;
    const auto code = adapted(kernels.at(name), values, fp16, round, group, shared);
    write_module(path, code.data(), code.size());
  }
}
