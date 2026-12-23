#include "model.h"

#include <algorithm>
#include <climits>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <stdexcept>

#include "failure.h"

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

enum : uint32_t { kUint32 = 4, kString = 8, kArray = 9, kFloat16 = 1 };

struct Values {
  std::map<std::string, std::string> strings;
  std::map<std::string, std::vector<int>> numbers;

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
    uint64_t n = 1;
    if (type == kArray) type = r.number<uint32_t>(), n = r.number<uint64_t>();
    if (type != kUint32) throw std::runtime_error(key + " has a type that this version does not read");
    std::vector<int>& v = values.numbers[key];
    for (; n; --n) v.push_back(static_cast<int>(r.number<uint32_t>()));
  }
  return values;
}

std::vector<char> read_file(const std::string& path) {
  std::ifstream f(std::filesystem::u8path(path), std::ios::binary | std::ios::ate);
  if (!f) throw std::runtime_error("cannot open it");
  std::vector<char> file(static_cast<size_t>(f.tellg()));
  f.seekg(0);
  if (!f.read(file.data(), static_cast<std::streamsize>(file.size()))) throw std::runtime_error("cannot read it");
  return file;
}

std::string text(const std::vector<int>& shape) {
  std::string s;
  for (const int n : shape) s += (s.empty() ? "" : " x ") + std::to_string(n);
  return s;
}

// Every tensor of the network, with its shape: [outputs, inputs, height, width], transposed convolutions (`last`, `encoder.3`) as in PyTorch
// [inputs, outputs, 4, 4]
std::map<std::string, std::vector<int>> network(const Model& m) {
  std::map<std::string, std::vector<int>> all;
  const auto conv = [&](const std::string& name, int in, int out) {
    all[name + ".weight"] = {out, in, 3, 3};
    all[name + ".bias"] = {out};
  };
  const auto transposed = [&](const std::string& name, int in, int out) {
    all[name + ".weight"] = {in, out, 4, 4};
    all[name + ".bias"] = {out};
  };
  constexpr int kEncoder = 16, kFeatures = 4, kCarried = 8;  // channels: of the encoder, of its output, handed from block to block
  conv("encoder.0", 1, kEncoder);                            // of the luma
  conv("encoder.1", kEncoder, kEncoder);
  conv("encoder.2", kEncoder, kEncoder);
  transposed("encoder.3", kEncoder, kFeatures);
  for (size_t k = 0; k < m.blocks.size(); ++k) {
    const Block& b = m.blocks[k];
    const std::string at = "block." + std::to_string(k) + ".";
    // luma and features of both pictures, t; from the second block on also mask, carried channels and flow
    conv(at + "entry.0", 2 * (1 + kFeatures) + 1 + (k ? 1 + kCarried + 4 : 0), b.entry);
    conv(at + "entry.1", b.entry, b.width);
    for (size_t j = 0; j < b.dilations.size(); ++j) conv(at + "res." + std::to_string(j), b.width, b.width);
    transposed(at + "last", b.width, 4 * (4 + 1 + kCarried));  // flow, mask, carried channels of 2 x 2 pixels
  }
  return all;
}

}  // namespace

std::string model_file(const std::string& folder, const std::string& model) {
  constexpr char kEnd[] = ".gguf";
  const size_t n = sizeof(kEnd) - 1;
  const bool path = model.find_first_of("/\\") != std::string::npos || (model.size() > n && !model.compare(model.size() - n, n, kEnd));
  return path ? model : folder + "/rife-" + model + kEnd;
}

Model::Filter Model::filter_named(const std::string& name) {
  static const std::map<std::string, Filter> filters = {{"bilinear", BILINEAR}, {"catmull_rom", CATMULL_ROM}, {"bspline9", BSPLINE}};
  const auto known = filters.find(name);
  if (known == filters.end()) throw std::runtime_error("unknown output filter " + name);
  return known->second;
}

Model::Model(const std::string& path) try : file_(read_file(path)) {
  if (file_.size() < 4 || std::memcmp(file_.data(), "GGUF", 4) != 0) throw std::runtime_error("it is not a GGUF file");
  Reader r(file_, 4);
  if (r.number<uint32_t>() != 3) throw std::runtime_error("only version 3 of GGUF is read");
  const uint64_t tensors = r.number<uint64_t>(), keys = r.number<uint64_t>();
  const Values v = read_values(r, keys);
  if (v.string("general.architecture") != "rife") throw std::runtime_error("it holds another network than RIFE");
  if (v.number("rife.version") != 1) throw std::runtime_error("it was made for another version of rife.cpp");
  name = v.string("general.name"), description = v.string("general.description"), license = v.string("general.license"), date = v.string("rife.date");
  unfinished = v.number("rife.unfinished");
  filter = filter_named(v.string("rife.output_filter"));

  const std::vector<int>&scale = v.list("rife.block.scale"), &entry = v.list("rife.block.entry"), &width = v.list("rife.block.width"),
        &res = v.list("rife.block.resconvs"), &dilation = v.list("rife.dilation");
  if (scale.empty() || entry.size() != scale.size() || width.size() != scale.size() || res.size() != scale.size())
    throw std::runtime_error("the lists rife.block.* have different lengths");
  size_t next = 0;
  for (size_t k = 0; k < scale.size(); ++k) {
    if (scale[k] < 1 || entry[k] < 1 || width[k] < 1 || res[k] < 0 || dilation.size() - next < static_cast<size_t>(res[k]))
      throw std::runtime_error("block " + std::to_string(k) + " has impossible numbers");
    blocks.push_back({scale[k], entry[k], width[k], {dilation.begin() + next, dilation.begin() + next + res[k]}});
    next += res[k];
  }
  if (next != dilation.size()) throw std::runtime_error("rife.dilation has more values than there are ResConvs");
  const std::vector<int>&frame = v.list("rife.level.frame"), &lines = v.list("rife.level.lines"), &last = v.list("rife.level.block"),
        &offline = v.list("rife.level.offline");
  if (lines.empty() || frame.size() != lines.size() || last.size() != lines.size() || offline.size() != lines.size())
    throw std::runtime_error("the lists rife.level.* have different lengths");
  for (size_t i = 0; i < lines.size(); ++i) {
    if (frame[i] < 0 || lines[i] < 0 || last[i] < 0 || last[i] >= static_cast<int>(blocks.size()))
      throw std::runtime_error("level " + std::to_string(i) + " has impossible numbers");
    levels.push_back({frame[i], lines[i], last[i], offline[i] != 0});
  }
  if (levels_for(1 << 20, 1 << 20, true).empty()) throw std::runtime_error("it has no levels for large frames");
  if (const auto it = v.numbers.find("rife.check"); it != v.numbers.end()) check = it->second, check_parts = v.number("rife.check_parts");

  std::map<std::string, std::vector<int>> missing = network(*this);
  std::vector<std::pair<Tensor*, uint64_t>> places;
  for (uint64_t i = 0; i < tensors; ++i) {
    const std::string tensor = r.string();
    std::vector<int> shape(r.number<uint32_t>() & 7);
    for (int& n : shape) n = static_cast<int>(r.number<uint64_t>());
    std::reverse(shape.begin(), shape.end());  // GGUF names the innermost dimension first
    const uint32_t type = r.number<uint32_t>();
    const uint64_t offset = r.number<uint64_t>();
    const auto it = missing.find(tensor);
    if (it == missing.end()) throw std::runtime_error("the network has no place for the tensor " + tensor);
    if (type != kFloat16) throw std::runtime_error(tensor + " is not fp16");
    if (shape != it->second) throw std::runtime_error(tensor + " is " + text(shape) + ", the network needs " + text(it->second));
    missing.erase(it);
    tensors_[tensor].shape = shape;
    places.push_back({&tensors_[tensor], offset});
  }
  if (!missing.empty()) throw std::runtime_error("the tensor " + missing.begin()->first + " is missing");

  constexpr size_t kAlign = 32;
  const size_t data = (r.at() + kAlign - 1) / kAlign * kAlign;
  for (const auto& [tensor, offset] : places) {
    size_t bytes = 2;
    for (const int n : tensor->shape) bytes *= n;
    if (offset % kAlign || data > file_.size() || offset > file_.size() - data) throw std::runtime_error("it is cut off");
    tensor->data = reinterpret_cast<const uint16_t*>(Reader(file_, data + offset).bytes(bytes));
  }
} catch (const std::exception& e) {
  throw Failure(RIFE_BAD_MODEL, "model file " + path + ": " + e.what());
}

std::vector<Level> Model::levels_for(int width, int height, bool realtime) const {
  const int shorter = std::min(width, height);
  const auto size = [](const Level& l) { return l.frame ? l.frame : INT_MAX; };
  int group = INT_MAX;
  for (const Level& l : levels)
    if (size(l) >= shorter) group = std::min(group, size(l));
  std::vector<Level> all;
  for (const Level& l : levels)
    if (size(l) == group && !(realtime && l.offline)) all.push_back(l);
  return all;
}

int Model::padding() const {
  int s = 1;
  for (const Block& b : blocks) s = std::max(s, b.scale);
  return 4 * s;
}
