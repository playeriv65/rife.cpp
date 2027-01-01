// Model file: the description of a network and its weights (docs/model_file.md).
#pragma once
#include <cstdint>
#include <cstring>
#include <map>
#include <string>
#include <vector>

struct Tensor {
  std::vector<int> shape;
  const char* data = nullptr;  // bytes in the model file
  template <class T>
  T value(size_t i) const {
    T v;
    std::memcpy(&v, data + i * sizeof(T), sizeof(T));
    return v;
  }
};

struct Block {
  int scale;                   // it works on a grid of 1 / scale of the picture, its layers on a quarter of that
  int entry, width;            // channels after its first convolution and from the second one on
  std::vector<int> dilations;  // of its ResConvs
  bool image_stem = false;     // its first convolution reads only the two pictures on the whole grid, and the other inputs at every second place
  int output_stride = 1;       // 4: flow and mask come on the grid of its layers
  int output_grid() const { return scale * output_stride; }
};

struct Level {
  int frame;        // for frames with at most so many pixels on the shorter side, 0: any
  int lines;        // most pixels on the shorter side of the network's picture, 0: all
  int block;        // the last one that runs
  int shorter = 0;  // actual frame, once its size is known

  int named_lines() const { return lines ? lines : shorter; }
};

struct Model {
  explicit Model(const std::string& path);
  Model(std::vector<char> file, const std::string& name_for_errors);
  Model(Model&&) = default;
  Model& operator=(Model&&) = default;

  std::string name, description, license;
  std::string date;                                       // of the weights, 2026-12-22
  bool unfinished;                                        // weights that are still in training
  enum Filter { BILINEAR, CATMULL_ROM, BSPLINE } filter;  // with which the output samples the frames
  static constexpr const char* kFilters[] = {"bilinear", "catmull_rom", "bspline9"};
  static Filter filter_named(const std::string& name);  // as in the file
  bool has_int8 = false, int8 = false;                  // the file holds the network in 8 bit too; it computes with that one
  void choose_arithmetic(const std::string& name);      // "fp16" or "int8"
  int feature_stride = 1;                               // 2: the encoder's features have half the width and height of the picture
  bool rgb = false;                                     // it sees the colours of the frames, which lie in a picture with black behind them; else their luma
  bool area_inputs = false;                             // the blocks read means over the pixels of their grids, warped there
  float reduction_width = 1;                            // of the filter that makes the network's picture from a larger frame, 1: two of its pixels
  std::vector<Block> blocks;
  std::vector<Level> levels;                             // of every size of frames; for one size fastest first
  std::vector<int> check;                                // samples of the picture that a GPU is checked with (check.h), may be empty
  std::vector<int> check_levels;                         // the other distinct test pictures in level order
  Model original() const { return Model(file_, name); }  // the weights and options as checked, even if the file has since changed
  Model for_check() const;
  int check_parts = 0;              // that it was computed with (rife_part)
  std::vector<float> check_stages;  // and of the maps on the way to it, may be empty
  std::vector<Level> levels_for(int width, int height) const;

  int padding() const;  // width and height of the network's picture are multiples of this
  const Tensor& operator[](const std::string& tensor) const { return tensors_.at(tensor); }
  bool has(const std::string& tensor) const { return tensors_.count(tensor) != 0; }

 private:
  std::vector<char> file_;
  std::map<std::string, Tensor> tensors_;
};
