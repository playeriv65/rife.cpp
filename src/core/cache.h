// The folder for what can be computed again: compiled kernels, and which GPUs compute right pictures.
#pragma once
#include <cstdlib>
#include <filesystem>
#include <string>

// `given`, else that of the user; empty if there is none
inline std::string cache_folder(const std::string& given) {
  if (!given.empty()) return given;
#ifdef _WIN32
  if (const wchar_t* local = _wgetenv(L"LOCALAPPDATA")) return (std::filesystem::path(local) / "rife.cpp").u8string();
#else
  if (const char* cache = std::getenv("XDG_CACHE_HOME")) return std::string(cache) + "/rife.cpp";
  if (const char* home = std::getenv("HOME")) return std::string(home) + "/.cache/rife.cpp";
#endif
  return "";
}
