#include "pictures.h"

#include <webp/decode.h>
#include <webp/encode.h>

#include <algorithm>
#include <cctype>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <memory>

#include "action.h"

#define STB_IMAGE_IMPLEMENTATION
#define STB_IMAGE_STATIC
#define STBI_NO_STDIO
#include <stb_image.h>
#define STB_IMAGE_WRITE_IMPLEMENTATION
#define STB_IMAGE_WRITE_STATIC
#define STBI_WRITE_NO_STDIO
#include <stb_image_write.h>

namespace fs = std::filesystem;

namespace {

std::string end_of(const std::string& path) {
  std::string end = fs::u8path(path).extension().u8string();
  std::transform(end.begin(), end.end(), end.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return end;
}

void append(void* to, void* data, int bytes) { static_cast<std::string*>(to)->append(static_cast<const char*>(data), static_cast<size_t>(bytes)); }

}  // namespace

bool is_picture(const std::string& path) {
  const std::string end = end_of(path);
  return end == ".png" || end == ".jpg" || end == ".jpeg" || end == ".webp";
}

Image read_picture(const std::string& path) {
  std::ifstream file(fs::u8path(path), std::ios::binary);
  if (!file) throw Error("input_missing", path + " cannot be opened");
  const std::string bytes((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
  const auto* const data = reinterpret_cast<const uint8_t*>(bytes.data());
  Image image{};
  int channels = 0;
  std::unique_ptr<uint8_t, void (*)(void*)> samples(WebPDecodeRGB(data, bytes.size(), &image.width, &image.height), WebPFree);
  if (!samples) samples = {stbi_load_from_memory(data, static_cast<int>(bytes.size()), &image.width, &image.height, &channels, 3), stbi_image_free};
  if (!samples) throw Error("input_unreadable", path + " is not a PNG, JPEG or WebP picture, or it is damaged");
  const size_t pixels = static_cast<size_t>(image.width) * image.height;
  image.planes.resize(pixels * 3);
  for (size_t i = 0; i < pixels; ++i)
    for (size_t c = 0; c < 3; ++c) image.planes[c * pixels + i] = samples.get()[3 * i + c];
  return image;
}

void write_picture(const std::string& path, const Image& image, float webp_quality) {
  const size_t pixels = static_cast<size_t>(image.width) * image.height;
  const int w = image.width, h = image.height;
  std::vector<uint8_t> samples(pixels * 3);
  for (size_t i = 0; i < pixels; ++i)
    for (size_t c = 0; c < 3; ++c) samples[3 * i + c] = image.planes[c * pixels + i];

  std::string bytes;
  const std::string end = end_of(path);
  if (end == ".webp") {
    uint8_t* made = nullptr;
    const size_t size =
        webp_quality >= 100 ? WebPEncodeLosslessRGB(samples.data(), w, h, w * 3, &made) : WebPEncodeRGB(samples.data(), w, h, w * 3, webp_quality, &made);
    const std::unique_ptr<uint8_t, void (*)(void*)> owner(made, WebPFree);
    bytes.assign(reinterpret_cast<const char*>(made), size);
  } else if (end == ".png") {
    stbi_write_png_to_func(append, &bytes, w, h, 3, samples.data(), w * 3);
  } else {
    stbi_write_jpg_to_func(append, &bytes, w, h, 3, samples.data(), 100);
  }
  std::ofstream file(fs::u8path(path), std::ios::binary);
  file.write(bytes.data(), static_cast<std::streamsize>(bytes.size()));
  file.close();
  if (bytes.empty() || !file) throw Error("output_unwritable", path + " cannot be written");
}
