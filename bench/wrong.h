// Called after the submission that first gave a wrong picture. Read the maps it left, without running the network again.
#pragma once
#include <fstream>

#include "../src/core/check.h"
#include "../src/engine/vulkan/network.h"

inline void wrong_map(Vulkan& vk, const Network& net, const Frames& frames, int lines, int last, int older, const char* path) {
  // tools/check.py samples for each direction of a shared run. A header of four integers precedes each array of floats.
  std::ifstream input("stages.bin", std::ios::binary);
  std::vector<float> reference[2];
  const auto names = Check::stages(last + 1, false);
  size_t count = 0;
  for (const auto& s : names) count += s.channels * Check::kPlaces;
  for (int h, k, slot, n; input >> h >> k >> slot >> n;) {
    if (input.get() != '\n' || slot < 0 || slot > 1 || n < 0) throw std::runtime_error("bad stages header");
    if (h != lines || k != last) {
      input.seekg(static_cast<std::streamoff>(n) * sizeof(float), std::ios::cur);
      continue;
    }
    if (static_cast<size_t>(n) != count) throw std::runtime_error("wrong number of stage samples");
    reference[slot].resize(count);
    if (!input.read(reinterpret_cast<char*>(reference[slot].data()), static_cast<std::streamsize>(count * sizeof(float))))
      throw std::runtime_error("incomplete stages");
  }
  if (reference[older].empty()) throw std::runtime_error("missing stage reference");
  size_t first = names.size();
  int which = older;
  std::vector<float> made;
  for (const int slot : {older, 1 - older}) {
    if (reference[slot].empty()) continue;
    // Only the two input stages change slots. Flow, masks and correction follow the actual order of the pair.
    auto stages = net.stages(slot, last);
    if (slot != older) stages.resize(2);
    size_t at = 0;
    for (const auto& stage : stages) {
      const Buf& b = *stage.front().memory;
      std::vector<uint16_t> data(b.size / 2);
      vk.download(b, data.data(), b.size);
      for (int i = 0; i < Check::kPlaces; ++i)
        for (const auto& m : stage) {
          const Img& map = *m.map;
          const auto [y, x] = Check::place(i, map.h, map.w);
          for (int c = 0; c < map.texel / 2; ++c) {
            const float value = half_to_float(data[(map.at + y * map.pitch + static_cast<size_t>(x) * map.texel) / 2 + c]);
            if (slot == older)
              made.push_back(value);
            else
              made.at(at) = value;
            ++at;
          }
        }
    }
    auto expected = reference[older];
    if (slot != older) std::copy_n(reference[slot].begin(), at, expected.begin());
    size_t failed = 0;
    const std::string detail = Check::compare(last + 1, false, made, expected, &failed);
    if (detail.empty()) throw std::runtime_error("unexpected stage layout");
    std::printf("{\"slot\": %d, \"stages\": \"%s\"}\n", slot, detail.c_str());
    if (failed < first) first = failed, which = slot;
  }
  std::ofstream dump(path, std::ios::binary);
  const auto plane = [&](const std::string& name, int part, const Buf& b, size_t offset, size_t pitch, int w, int h, int texel) {
    std::vector<char> data(b.size);
    vk.download(b, data.data(), b.size);
    dump << name << ' ' << which << ' ' << part << ' ' << w << ' ' << h << ' ' << texel << '\n';
    for (int y = 0; y < h; ++y) dump.write(data.data() + offset + y * pitch, static_cast<std::streamsize>(w) * texel);
  };
  int part = 0;
  if (first == names.size()) {
    for (const auto& p : frames.plane) plane("output", part++, frames.output, p.at * 4, p.row_words * 4, p.size.w, p.size.h, p.bytes);
  } else {
    const auto stages = net.stages(which, last);
    for (const auto& m : stages[first]) {
      const Img& im = *m.map;
      plane(names[first].name, part++, *m.memory, im.at, im.pitch, im.w, im.h, im.texel);
    }
  }
  dump.close();
  if (!dump) throw std::runtime_error("cannot write the first wrong map");
  std::printf("{\"first_wrong_map\": \"%s\", \"slot\": %d}\n", first == names.size() ? "output" : names[first].name.c_str(), which);
}
