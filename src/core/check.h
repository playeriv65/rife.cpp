// A picture that every GPU has to compute as the model file says (docs/model_file.md, `rife.check`): a driver that computes wrongly stops nothing and looks
// right at first sight.
#pragma once
#include <cstddef>
#include <cstdint>
#include <string>
#include <utility>
#include <vector>

struct Check {
  static constexpr int kWidth = 640, kHeight = 360;  // YUV 4:2:0, 8 bits, black at 16
  static constexpr float kTime = 0.4f;               // of the picture between the frames 0 and 1
  static constexpr double kRight = 50;               // dB at least: GPUs that compute rightly have 60 and more, one that did not had 40

  static std::vector<uint8_t> frame(int n);  // the planes without gaps: textures, one of them moves over the other
  // PSNR of a picture at the samples that the model file has, at most 99 dB
  static double psnr(const std::vector<uint8_t>& picture, const std::vector<int>& expected, std::size_t offset = 0);

  // What the network has computed on the way to the picture, to find out from where on it is wrong: `rife.check_stages` has the right values of kPlaces places
  // of these maps, all channels of a place side by side
  struct Stage {
    std::string name;
    int channels;
  };
  static constexpr int kPlaces = 48;
  static std::vector<Stage> stages(int blocks, bool rgb);          // of a network that ends after so many blocks
  static std::pair<int, int> place(int i, int rows, int columns);  // row and column of place `i` in a map
  // "wrong from block.1 on: picture 99.0, features 71.2, block.0 63.5, block.1 3.1, ...": the right values in dB of the errors. Empty if there are not as many
  static std::string compare(int blocks, bool rgb, const std::vector<float>& made, const std::vector<float>& expected, size_t* first_wrong = nullptr);
};
