// Files that are read and written as a whole. Not with the streams of the standard library: they bring its languages and formats of numbers along, 190 KB
#pragma once
#include <cstdio>
#include <filesystem>
#include <memory>
#include <optional>
#include <vector>

struct CloseFile {
  void operator()(std::FILE* f) const { std::fclose(f); }
};
inline std::unique_ptr<std::FILE, CloseFile> open_file(const std::filesystem::path& path, bool to_write) {
#ifdef _WIN32
  return std::unique_ptr<std::FILE, CloseFile>(_wfopen(path.c_str(), to_write ? L"wb" : L"rb"));
#else
  return std::unique_ptr<std::FILE, CloseFile>(std::fopen(path.c_str(), to_write ? "wbe" : "rbe"));
#endif
}

// Nothing where it cannot be opened or read
inline std::optional<std::vector<char>> read_file(const std::filesystem::path& path) {
  const auto file = open_file(path, false);
  std::error_code wrong;
  const auto size = std::filesystem::file_size(path, wrong);
  if (!file || wrong) return std::nullopt;
  std::vector<char> all(static_cast<size_t>(size));
  all.resize(std::fread(all.data(), 1, all.size(), file.get()));
  if (std::ferror(file.get())) return std::nullopt;
  return all;
}

inline bool write_file(const std::filesystem::path& path, const std::vector<char>& all) {
  auto file = open_file(path, true);
  const bool whole = file && std::fwrite(all.data(), 1, all.size(), file.get()) == all.size();
  return whole && !std::fclose(file.release());
}
