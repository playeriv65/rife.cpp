#include "model.h"

#include <algorithm>
#include <climits>
#include <cstring>
#include <filesystem>
#include <stdexcept>

#include "check.h"
#include "failure.h"
#include "files.h"

namespace {

// Reads GGUF version 3 (https://github.com/ggml-org/ggml/blob/master/docs/gguf.md), the parts that our files use
class Reader {
 public:
  Reader(const std::vector<char>& file, size_t at) : file_(file), at_(at) {}
  size_t at() const { return at_; }

  const char* bytes(uint64_t n) {
    if (n > file_.size() - at_) throw std::runtime_error("it is cut off");
    at_ += n;
    return file_.data() + at_ - n;
  }
  template <class T>
  T number() {
    T v;
    std::memcpy(&v, bytes(sizeof(T)), sizeof(T));
    return v;
  }
  std::string string() {
    const uint64_t n = number<uint64_t>();
    return std::string(bytes(n), n);
  }

 private:
  const std::vector<char>& file_;
  size_t at_;
};

enum : uint32_t { kUint32 = 4, kFloat32 = 6, kString = 8, kArray = 9 };  // of values
enum : uint32_t { kF32 = 0, kF16 = 1, kI8 = 24, kI16 = 25, kI32 = 26 };  // of tensors

struct Values {
  std::map<std::string, std::string> strings;
  std::map<std::string, std::vector<int>> numbers;
  std::map<std::string, float> fractions;

  const std::string& string(const std::string& key) const {
    const auto it = strings.find(key);
    if (it == strings.end()) throw std::runtime_error("it has no " + key);
    return it->second;
  }
  const std::vector<int>& list(const std::string& key) const {
    const auto it = numbers.find(key);
    if (it == numbers.end()) throw std::runtime_error("it has no " + key);
    return it->second;
  }
  int number(const std::string& key) const {
    const std::vector<int>& v = list(key);
    if (v.size() != 1) throw std::runtime_error(key + " is not one number");
    return v[0];
  }
};

Values read_values(Reader& r, uint64_t count) {
  Values values;
  for (; count; --count) {
    const std::string key = r.string();
    uint32_t type = r.number<uint32_t>();
    if (type == kString) {
      values.strings[key] = r.string();
      continue;
    }
    if (type == kFloat32) {
      values.fractions[key] = r.number<float>();
      continue;
    }
    uint64_t n = 1;
    if (type == kArray) type = r.number<uint32_t>(), n = r.number<uint64_t>();
    if (type != kUint32) throw std::runtime_error(key + " has a type that this version does not read");
    std::vector<int>& v = values.numbers[key];
    for (; n; --n) v.push_back(static_cast<int>(r.number<uint32_t>()));
  }
  return values;
}

[[noreturn]] void fail(const std::string& file, const std::string& why) { throw Failure(RIFE_BAD_MODEL, "model file " + file + ": " + why); }

std::vector<char> content(const std::string& path) {
  const std::filesystem::path at = std::filesystem::u8path(path);
  std::optional<std::vector<char>> file = read_file(at);
  if (!file) fail(path, open_file(at, false) ? "cannot read it" : "cannot open it");
  return *std::move(file);
}

std::string text(const std::vector<int>& shape) {
  std::string s;
  for (const int n : shape) s += (s.empty() ? "" : " x ") + std::to_string(n);
  return s;
}

struct Expected {
  std::vector<int> shape;
  uint32_t type;
};
size_t size_of(uint32_t type) { return type == kI8 ? 1 : type == kF16 || type == kI16 ? 2 : 4; }

// Every tensor of the network, with its shape: [outputs, inputs, height, width], transposed convolutions (`last`, `encoder.3`) as in PyTorch
// [inputs, outputs, 4, 4]. Those in 8 bit start with `int8.`
std::map<std::string, Expected> network(const Model& m) {
  std::map<std::string, Expected> all;
  const auto layer = [&](const std::string& name, const std::vector<int>& filter, int out, bool wide) {
    all[name + ".weight"] = {filter, kF16}, all[name + ".bias"] = {{out}, kF16};
    if (!m.has_int8) return;
    const std::string codes = "int8." + name;
    all[codes + ".weight"] = {filter, wide ? kI16 : kI8}, all[codes + ".bias"] = {{out}, kI32};
    all[codes + ".factor"] = {{out}, kI16}, all[codes + ".shift"] = {{out}, kI8};
    if (name.find(".res.") != std::string::npos) all[codes + ".residual"] = {{out}, kI16};
  };
  const auto step = [&](const std::string& map, int channels) {
    if (m.has_int8) all["int8." + map + ".step"] = {{channels}, kF32};
  };
  const auto conv = [&](const std::string& name, int in, int out, bool wide = false) { layer(name, {out, in, 3, 3}, out, wide), step(name, out); };
  const auto transposed = [&](const std::string& name, int in, int out, bool wide = false) { layer(name, {in, out, 4, 4}, out, wide); };
  constexpr int kEncoder = 16, kFeatures = 4, kCarried = 8;  // channels: of the encoder, of its output, handed from block to block
  const int colours = m.rgb ? 3 : 1;
  conv("encoder.0", colours, kEncoder);
  conv("encoder.1", kEncoder, kEncoder);
  conv("encoder.2", kEncoder, kEncoder);
  if (m.feature_stride == 1)
    transposed("encoder.3", kEncoder, kFeatures);
  else
    conv("encoder.3", kEncoder, kFeatures);
  step("picture", 1), step("features", kFeatures);
  for (size_t k = 0; k < m.blocks.size(); ++k) {
    const Block& b = m.blocks[k];
    const std::string at = "block." + std::to_string(k) + ".";
    // luma or colours and features of both pictures, t; from the second block on also mask, carried channels and flow
    constexpr int kLevel = 4 + 1 + kCarried;  // flow, mask, carried channels
    const int pictures = 2 * colours, inputs = pictures + 2 * kFeatures + 1 + (k ? 1 + kCarried + 4 : 0);
    conv(at + "entry.0", b.image_stem ? pictures : inputs, b.entry, true);
    if (b.image_stem) all[at + "maps.weight"] = {{b.entry, inputs - pictures, 1, 1}, kF16};
    conv(at + "entry.1", b.entry, b.width);
    for (size_t j = 0; j < b.dilations.size(); ++j) conv(at + "res." + std::to_string(j), b.width, b.width);
    if (b.output_stride == 1)
      transposed(at + "last", b.width, 4 * kLevel, true);  // for 2 x 2 pixels
    else
      conv(at + "last", b.width, kLevel, true);
    step(at + "input", inputs), step(at + "level", kLevel);
  }
  return all;
}

}  // namespace

Model::Filter Model::filter_named(const std::string& name) {
  const auto* const known = std::find(std::begin(kFilters), std::end(kFilters), name);
  if (known == std::end(kFilters)) throw std::runtime_error("unknown output filter " + name);
  return static_cast<Filter>(known - kFilters);
}

void Model::choose_arithmetic(const std::string& name) {
  if (name != "fp16" && name != "int8") throw std::runtime_error("unknown arithmetic " + name);
  int8 = name == "int8";
  if (int8 && !has_int8) throw std::runtime_error("the model file does not hold the network in 8 bit");
}

Model::Model(const std::string& path) : Model(content(path), path) {}

Model::Model(std::vector<char> file, const std::string& name_for_errors) try : file_(std::move(file)) {
  if (file_.size() < 4 || std::memcmp(file_.data(), "GGUF", 4) != 0) throw std::runtime_error("it is not a GGUF file");
  Reader r(file_, 4);
  if (r.number<uint32_t>() != 3) throw std::runtime_error("only version 3 of GGUF is read");
  const uint64_t tensors = r.number<uint64_t>(), keys = r.number<uint64_t>();
  const Values v = read_values(r, keys);
  if (v.string("general.architecture") != "rife") throw std::runtime_error("it holds another network than RIFE");
  if (v.number("rife.version") != 1 && v.number("rife.version") != 2) throw std::runtime_error("it was made for another version of rife.cpp");
  has_int8 = v.numbers.count("rife.int8");
  name = v.string("general.name"), description = v.string("general.description"), license = v.string("general.license"), date = v.string("rife.date");
  unfinished = v.number("rife.unfinished");
  filter = filter_named(v.string("rife.output_filter"));

  const std::vector<int>&scale = v.list("rife.block.scale"), &entry = v.list("rife.block.entry"), &width = v.list("rife.block.width"),
        &res = v.list("rife.block.resconvs"), &dilation = v.list("rife.dilation");
  if (scale.empty() || entry.size() != scale.size() || width.size() != scale.size() || res.size() != scale.size())
    throw std::runtime_error("the lists rife.block.* have different lengths");
  // not in older files
  const auto of_blocks = [&](const std::string& key, int otherwise) {
    std::vector<int> list = v.numbers.count(key) ? v.list(key) : std::vector<int>(scale.size(), otherwise);
    if (list.size() != scale.size()) throw std::runtime_error("the lists rife.block.* have different lengths");
    return list;
  };
  const std::vector<int> stem = of_blocks("rife.block.image_stem", 0), stride = of_blocks("rife.block.output_stride", 1);
  if (v.numbers.count("rife.feature_stride")) feature_stride = v.number("rife.feature_stride");
  if (feature_stride != 1 && feature_stride != 2)
    throw std::runtime_error("rife.feature_stride is " + std::to_string(feature_stride) + ", this version reads 1 and 2");
  if (v.numbers.count("rife.area_inputs")) {
    const int area = v.number("rife.area_inputs");
    if (area != 0 && area != 1) throw std::runtime_error("rife.area_inputs is " + std::to_string(area) + ", this version reads 0 and 1");
    area_inputs = area == 1;
  }
  if (const auto it = v.fractions.find("rife.reduction_width"); it != v.fractions.end()) {
    reduction_width = it->second;
    if (!(reduction_width >= 1 && reduction_width <= 4))
      throw std::runtime_error("rife.reduction_width is " + std::to_string(reduction_width) + ", this version reads 1 to 4");
  }
  if (const auto it = v.strings.find("rife.input"); it != v.strings.end()) {
    if (it->second != "luma" && it->second != "rgb") throw std::runtime_error("rife.input is " + it->second + ", this version reads luma and rgb");
    rgb = it->second == "rgb";
  }
  size_t next = 0;
  for (size_t k = 0; k < scale.size(); ++k) {
    if (scale[k] < 1 || entry[k] < 1 || width[k] < 1 || res[k] < 0 || dilation.size() - next < static_cast<size_t>(res[k]) || stem[k] < 0 || stem[k] > 1 ||
        (stride[k] != 1 && stride[k] != 4))
      throw std::runtime_error("block " + std::to_string(k) + " has impossible numbers");
    blocks.push_back({scale[k], entry[k], width[k], {dilation.begin() + next, dilation.begin() + next + res[k]}, stem[k] == 1, stride[k]});
    next += res[k];
  }
  if (next != dilation.size()) throw std::runtime_error("rife.dilation has more values than there are ResConvs");
  if (has_int8 &&
      (feature_stride != 1 || area_inputs || std::any_of(blocks.begin(), blocks.end(), [](const Block& b) { return b.image_stem || b.output_stride != 1; })))
    throw std::runtime_error("this version reads 8 bit only of networks whose inputs, features and outputs have full resolution");
  if (rgb && (has_int8 || feature_stride != 1 || area_inputs || std::any_of(blocks.begin(), blocks.end(), [](const Block& b) { return b.image_stem; })))
    throw std::runtime_error("this version reads networks for RGB only with features and all inputs at full resolution, and not in 8 bit");
  const std::vector<int>&frame = v.list("rife.level.frame"), &lines = v.list("rife.level.lines"), &last = v.list("rife.level.block");
  if (lines.empty() || frame.size() != lines.size() || last.size() != lines.size()) throw std::runtime_error("the lists rife.level.* have different lengths");
  for (size_t i = 0; i < lines.size(); ++i) {
    if (frame[i] < 0 || lines[i] < 0 || last[i] < 0 || last[i] >= static_cast<int>(blocks.size()))
      throw std::runtime_error("level " + std::to_string(i) + " has impossible numbers");
    levels.push_back({frame[i], lines[i], last[i]});
  }
  if (levels_for(1 << 20, 1 << 20).empty()) throw std::runtime_error("it has no levels for large frames");
  if (const auto it = v.numbers.find("rife.check"); it != v.numbers.end()) check = it->second, check_parts = v.number("rife.check_parts");
  if (const auto it = v.numbers.find("rife.check_levels"); it != v.numbers.end()) check_levels = it->second;
  if (const auto it = v.numbers.find("rife.check_stages"); it != v.numbers.end()) {
    check_stages.resize(it->second.size());
    std::memcpy(check_stages.data(), it->second.data(), check_stages.size() * sizeof(float));
  }

  std::map<std::string, Expected> missing = network(*this);
  struct Place {
    Tensor* tensor;
    uint64_t offset, bytes;
  };
  std::vector<Place> places;
  for (uint64_t i = 0; i < tensors; ++i) {
    const std::string tensor = r.string();
    const uint32_t dimensions = r.number<uint32_t>();
    if (dimensions != 1 && dimensions != 4) throw std::runtime_error(tensor + " has the wrong number of dimensions");
    std::vector<int> shape(dimensions);
    for (int& n : shape) {
      const uint64_t extent = r.number<uint64_t>();
      if (extent > INT_MAX) throw std::runtime_error(tensor + " has a dimension too large");
      n = static_cast<int>(extent);
    }
    std::reverse(shape.begin(), shape.end());  // GGUF names the innermost dimension first
    const uint32_t type = r.number<uint32_t>();
    const uint64_t offset = r.number<uint64_t>();
    const auto it = missing.find(tensor);
    if (it == missing.end()) throw std::runtime_error("the network has no place for the tensor " + tensor);
    if (type != it->second.type) throw std::runtime_error(tensor + (it->second.type == kF16 ? " is not fp16" : " has the wrong type"));
    if (shape != it->second.shape) throw std::runtime_error(tensor + " is " + text(shape) + ", the network needs " + text(it->second.shape));
    missing.erase(it);
    tensors_[tensor].shape = shape;
    uint64_t bytes = size_of(type);
    for (const int n : shape) {
      if (!n || bytes > file_.size() / n) throw std::runtime_error("it is cut off");
      bytes *= n;
    }
    places.push_back({&tensors_[tensor], offset, bytes});
  }
  if (!missing.empty()) throw std::runtime_error("the tensor " + missing.begin()->first + " is missing");

  constexpr size_t kAlign = 32;
  const size_t data = (r.at() + kAlign - 1) / kAlign * kAlign;
  for (const auto& [tensor, offset, bytes] : places) {
    if (offset % kAlign || data > file_.size() || offset > file_.size() - data) throw std::runtime_error("it is cut off");
    tensor->data = Reader(file_, data + offset).bytes(bytes);
  }
} catch (const std::exception& e) {
  fail(name_for_errors, e.what());
}

std::vector<Level> Model::levels_for(int width, int height) const {
  const int shorter = std::min(width, height);
  const auto size = [](const Level& l) { return l.frame ? l.frame : INT_MAX; };
  int group = INT_MAX;
  for (const Level& l : levels)
    if (size(l) >= shorter) group = std::min(group, size(l));
  std::vector<Level> all;
  for (const Level& l : levels) {
    if (size(l) != group) continue;
    // At 720p, for example, 720-5 and full-5 are the same level.
    if (!l.lines && std::any_of(levels.begin(), levels.end(),
                                [&](const Level& other) { return other.frame == l.frame && other.lines == shorter && other.block == l.block; }))
      continue;
    all.push_back({l.frame, l.lines, l.block, shorter});
  }
  return all;
}

// Include exits that a film of 360 lines would not offer. At this size several levels give exactly the same picture.
Model Model::for_check() const {
  Model test(file_, name);
  test.levels.clear();
  const auto at = [](Level l) { return Level{0, std::min(l.lines ? l.lines : Check::kHeight, Check::kHeight), l.block}; };
  const Level best = at(levels_for(Check::kWidth, Check::kHeight).back());
  for (const Level& original : levels) {
    const Level l = at(original);
    const auto same = [&](const Level& other) { return l.lines == other.lines && l.block == other.block; };
    if (!same(best) && std::none_of(test.levels.begin(), test.levels.end(), same)) test.levels.push_back(l);
  }
  if (check.empty() || check_levels.size() != test.levels.size() * check.size()) throw std::runtime_error("wrong number of samples in rife.check_levels");
  test.levels.push_back(best);
  return test;
}

int Model::padding() const {
  int s = 1;
  for (const Block& b : blocks) s = std::max(s, b.scale);
  return 4 * s;
}
