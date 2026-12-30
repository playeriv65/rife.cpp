// Names of models and of their files: rife-4.25-lite-enhanced-20261223.gguf has the model rife-4.25-lite-enhanced with its weights of that day. The day may be
// missing
#pragma once
#include <algorithm>
#include <filesystem>
#include <string>

constexpr char kDefaultModel[] = "rife-4.25-lite-enhanced";

inline std::string name_of_model(const std::filesystem::path& file) {
  constexpr size_t kDay = 9;  // -20261223
  std::string name = file.stem().u8string();
  if (name.size() > kDay && name[name.size() - kDay] == '-' && name.find_first_not_of("0123456789", name.size() - kDay + 1) == std::string::npos)
    name.resize(name.size() - kDay);
  return name;
}

// The file of a model in `folder`, of several the one of the latest day, or the path itself (it has a slash or ends in .gguf)
inline std::string model_file(const std::string& folder, const std::string& model) {
  namespace fs = std::filesystem;
  const std::string ending = ".gguf";
  if (model.find_first_of("/\\") != std::string::npos || (model.size() > ending.size() && !model.compare(model.size() - ending.size(), ending.size(), ending)))
    return model;
  std::string name = model;
  std::error_code none;
  for (const fs::directory_entry& e : fs::directory_iterator(fs::u8path(folder), none))
    if (e.path().extension() == ending && name_of_model(e.path()) == model) name = std::max(name, e.path().stem().u8string());
  return folder + "/" + name + ending;
}
