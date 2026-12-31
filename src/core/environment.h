// Variables of the environment as UTF-8, like every other text here: Windows gives getenv the letters of its own code page only.
#pragma once
#include <cstdlib>
#include <filesystem>
#include <optional>
#include <string>

inline std::optional<std::string> environment(const std::string& name) {
#ifdef _WIN32
  if (const wchar_t* const value = _wgetenv(std::wstring(name.begin(), name.end()).c_str())) return std::filesystem::path(value).u8string();
#else
  if (const char* const value = std::getenv(name.c_str())) return value;
#endif
  return std::nullopt;
}
