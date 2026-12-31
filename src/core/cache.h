// The folder for what can be computed again: compiled kernels, and which GPUs compute right pictures.
#pragma once
#include <filesystem>
#include <string>

#include "environment.h"

// `given`, else that of the user; empty if there is none
inline std::string cache_folder(const std::string& given) {
  if (!given.empty()) return given;
#ifdef _WIN32
  if (const auto local = environment("LOCALAPPDATA")) return (std::filesystem::u8path(*local) / "rife.cpp").u8string();
#else
  if (const auto cache = environment("XDG_CACHE_HOME")) return *cache + "/rife.cpp";
  if (const auto home = environment("HOME")) return *home + "/.cache/rife.cpp";
#endif
  return "";
}

// For files with a line for each fact: Qualcomm's name of a driver has line breaks
inline std::string on_one_line(std::string text) {
  for (char& c : text)
    if (c == '\t' || c == '\n' || c == '\r') c = ' ';
  return text;
}
