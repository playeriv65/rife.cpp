// Picture files, PNG, JPEG and WebP, in RGB with 8 bits. No other program is needed for them.
#pragma once
#include <cstdint>
#include <string>
#include <vector>

struct Image {
  int width, height;
  std::vector<uint8_t> planes;  // R, G, B behind each other
};

bool is_picture(const std::string& path);                                             // by the end of its name
Image read_picture(const std::string& path);                                          // whatever its name says; throws input_missing, input_unreadable
void write_picture(const std::string& path, const Image& image, float webp_quality);  // 100: without loss. Throws output_unwritable
