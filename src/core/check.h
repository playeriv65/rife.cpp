// A picture that every GPU has to compute as the model file says (docs/model_file.md, `rife.check`): a driver that computes wrongly stops nothing and looks
// right at first sight.
#pragma once
#include <cstdint>
#include <vector>

struct Check {
  static constexpr int kWidth = 640, kHeight = 360;  // YUV 4:2:0, 8 bits, black at 16
  static constexpr float kTime = 0.4f;               // of the picture between the frames 0 and 1
  static constexpr double kRight = 50;               // dB at least: GPUs that compute rightly have 60 and more, one that did not had 40

  static std::vector<uint8_t> frame(int n);  // the planes without gaps: textures, one of them moves over the other
  // PSNR of a picture at the samples that the model file has, at most 99 dB
  static double psnr(const std::vector<uint8_t>& picture, const std::vector<int>& expected);
};
