#include "tuned.h"

#include <filesystem>
#include <fstream>
#include <sstream>

#include "core/cache.h"
#include "core/failure.h"

namespace fs = std::filesystem;

namespace {

fs::path file_of(const std::string& gpu_id, const char* cache) {
  const std::string folder = cache_folder(cache ? cache : "");
  return folder.empty() ? fs::path() : fs::u8path(folder + "/tuned-" + gpu_id + ".txt");
}

}  // namespace

// The "blocks" header distinguishes counts from the zero-based block indices written by 0.2.3.
Remembered remembered(const std::string& gpu_id, const std::string& driver, const char* cache) {
  Remembered r;
  std::ifstream f(file_of(gpu_id, cache), std::ios::binary);
  std::string line, format, text, version;
  if (!std::getline(f, line)) return r;
  std::istringstream head(line);
  std::getline(head, format, '\t'), std::getline(head, text, '\t'), std::getline(head, version, '\t'), std::getline(head, r.kernels, '\t');
  if (format != "blocks" || text != on_one_line(driver) || version != rife_version()) {
    r.old = true, r.kernels.clear();
    return r;
  }
  while (std::getline(f, line)) {
    std::istringstream s(line);
    std::getline(s, text, '\t');
    if (text == "cut") {
      int places = 0;
      Cuts::Cut c = {};
      std::getline(s, text, '\t');
      if (s >> places >> c[0] >> c[1] >> c[2] && places > 0) r.tuning.cuts.layers[text][places] = c;
    } else if (rife_gain g = {}; s >> g.width >> g.height >> g.before_ms >> g.after_ms >> g.lines >> g.blocks) {
      r.tuning.gains.push_back(g);
    }
  }
  return r;
}

void remember(const Engine::Gpu& gpu, const char* cache, const std::string& kernels, const Tuning& tuning) {
  const fs::path file = file_of(gpu.id, cache), part = fs::path(file).concat(".part");
  std::error_code wrong;
  fs::create_directories(file.parent_path(), wrong);
  std::ofstream f(part, std::ios::binary);
  f << "blocks\t" << on_one_line(gpu.driver) << '\t' << rife_version() << '\t' << kernels << '\n';
  for (const auto& [layer, cuts] : tuning.cuts.layers)
    for (const auto& [places, c] : cuts) f << "cut\t" << layer << '\t' << places << '\t' << c[0] << '\t' << c[1] << '\t' << c[2] << '\n';
  for (const rife_gain& g : tuning.gains)
    f << "gain\t" << g.width << '\t' << g.height << '\t' << g.before_ms << '\t' << g.after_ms << '\t' << g.lines << '\t' << g.blocks << '\n';
  f.close();
  if (f) fs::rename(part, file, wrong);
  if (!f || wrong) throw Failure(RIFE_FAILED, "cannot write " + file.u8string());
}

void forget(const std::string& gpu_id, const char* cache) {
  std::error_code wrong;
  fs::remove(file_of(gpu_id, cache), wrong);
  if (wrong) throw Failure(RIFE_FAILED, "cannot delete the file of the tuning: " + wrong.message());
}
