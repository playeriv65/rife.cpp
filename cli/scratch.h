// A folder that goes with it
#pragma once
#include <chrono>
#include <filesystem>
#include <string>
#include <thread>

#include "action.h"

struct Scratch {
  std::filesystem::path path;
  Scratch() : path(std::filesystem::temp_directory_path() / ("rife-kit-" + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()))) {
    std::error_code wrong;
    if (!std::filesystem::create_directories(path, wrong)) throw Error("output_unwritable", "cannot make the folder " + path.u8string());
  }
  ~Scratch() {
    std::error_code none;
    for (int i = 0; i < 5; ++i) {  // a program that was stopped lets its files go a moment later
      if (std::filesystem::remove_all(path, none); !none) return;
      std::this_thread::sleep_for(std::chrono::milliseconds(200));
    }
  }
  Scratch(const Scratch&) = delete;
  Scratch& operator=(const Scratch&) = delete;
};
