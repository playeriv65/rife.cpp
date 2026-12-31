// The fastest way to compute each layer on a GPU that nobody here has: shapes and arithmetic of the convolution (any.slang), how it is cut, the size of the
// waves, maps in buffers or in images. By itself, for minutes or hours: every step is on the disk at once, and a search that a driver has killed goes on behind
// the way that did it. `bench --search`
#pragma once
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <functional>
#include <map>
#include <random>
#include <set>
#include <sstream>
#include <string>
#include <thread>
#include <tuple>
#include <utility>
#include <vector>

#include "../../src/core/failure.h"
#include "../../src/engine/vulkan/measure.h"
#include "../../src/engine/vulkan/network.h"

const std::map<std::string, Spirv>& search_kernels();  // of shaders/

struct Way {           // to compute a layer without matrix steps
  std::string kernel;  // "plain" or the end of a name in shaders/kernels.txt: 4x8_fma
  int tiles = 0, parts = 1, outs = 1, rows = 0, chunks_last = 0, lanes = 0;
  auto all() const { return std::tie(kernel, tiles, parts, outs, rows, chunks_last, lanes); }
  bool operator<(const Way& w) const { return all() < w.all(); }
  bool operator==(const Way& w) const { return all() == w.all(); }
  std::string text() const {
    std::ostringstream s;
    s << kernel << ' ' << tiles << ' ' << parts << ' ' << outs << ' ' << rows << ' ' << chunks_last << ' ' << lanes;
    return s.str();
  }
  friend std::istream& operator>>(std::istream& s, Way& w) { return s >> w.kernel >> w.tiles >> w.parts >> w.outs >> w.rows >> w.chunks_last >> w.lanes; }
};

struct Convolution {  // a launch of a plain kernel
  std::string mode;   // res, lrelu, ...
  kernel_arguments::ConvArgs a;
  Convolution(const Kernel& k, const std::vector<char>& args) : mode(k.name.substr(6)) {
    std::memcpy(&a, args.data(), sizeof(a));
    mode.resize(std::min(mode.find('_'), mode.size()));
  }
  bool any() const { return a.taps == 9 && (mode == "res" || mode == "lrelu"); }  // what any.slang computes
  bool dense() const { return a.taps == 9 && a.off[0][0] == -1 && a.off[0][1] == 1 && a.off[0][2] == -a.pitch && a.off[0][3] == a.pitch; }
  // Layers that differ in nothing that a way depends on have one. d: the taps are neighbours, p: the map that it writes is split by the parity of its pixels
  std::string key() const {
    std::ostringstream s;
    s << mode << (dense() ? "d" : "") << (a.oplane > 0 ? "p" : "") << '_' << a.chunks * 8 << '_' << a.cout << '_' << a.taps << '_' << a.w << 'x' << a.h;
    return s.str();
  }
};

inline bool is_plain(const Kernel& k) { return k.name.rfind("plain_", 0) == 0; }

struct Shape {
  int rows, outputs;  // per lane
  bool fp32_sums;
};
inline Shape shape_of(const Convolution& c, const Way& w) {
  if (w.kernel == "plain") return {4, c.mode == "features" ? 4 : 8, false};
  Shape s{};
  char kind[8] = {};
  std::sscanf(w.kernel.c_str(), "%dx%d_%7s", &s.rows, &s.outputs, kind);
  s.fp32_sums = !std::strcmp(kind, "sum32") || !std::strcmp(kind, "fp32");
  return s;
}

// What a launch becomes
inline void compute(const Way& w, Kernel& k, std::array<uint32_t, 3>& groups, const Convolution& c) {
  const Shape s = shape_of(c, w);
  const int group = w.tiles * w.parts * w.outs, sums = w.parts == 1 ? 1 : group * s.rows * s.outputs / 4;
  k.constants = {c.a.chunks, group, w.tiles, w.parts, w.outs, w.rows, sums};
  if (w.kernel != "plain") k.name = "any_" + w.kernel, k.constants.insert(k.constants.end(), {c.mode == "res", w.chunks_last});
  k.lanes = w.lanes;
  groups = {static_cast<uint32_t>(tiles(c.a.w, w.tiles)), static_cast<uint32_t>(tiles(c.a.h, s.rows)),
            static_cast<uint32_t>(tiles(tiles(c.a.cout, s.outputs), w.outs))};
}

// What has been found, a line each; a file of it tells every other measurement of bench to compute that way (--found)
struct Found {
  bool images = false;  // Device::constant_registers
  bool texels = false;  // Device::texels
  int lanes = 0;        // of the waves of all other kernels
  std::map<std::string, Way> layers;

  static Found read(const std::string& path) {
    Found f;
    std::ifstream file(path);
    for (std::string line, what; std::getline(file, line);) {
      std::istringstream s(line);
      s >> what;
      if (what == "all") s >> f.images >> f.texels >> f.lanes;
      if (what == "layer") s >> what >> f.layers[what];
    }
    return f;
  }
  std::string maps() const { return std::string(images ? "images" : "buffers") + (texels ? " and texels" : ""); }
  void write(const std::string& path) const {
    std::ofstream file(path + ".part");
    file << "all " << images << ' ' << texels << ' ' << lanes << '\n';
    for (const auto& [key, way] : layers) file << "layer " << key << ' ' << way.text() << '\n';
    file.close();
    std::filesystem::rename(path + ".part", path);
  }
  // Before a network is made
  void use(Vulkan& vk) const {
    vk.add(search_kernels());
    vk.d.plain = true, vk.d.full_planes = vk.d.constant_registers = images, vk.d.texels = texels;
    vk.instruments.change = [f = *this](Kernel& k, std::array<uint32_t, 3>& groups, const std::vector<Bind>&, const std::vector<char>& args) {
      if (!k.lanes) k.lanes = f.lanes;
      if (!is_plain(k)) return;
      const Convolution c(k, args);
      if (const auto way = f.layers.find(c.key()); way != f.layers.end()) compute(way->second, k, groups, c);
    };
  }
};

class Search {
 public:
  using Upload = std::function<void(Frames&)>;
  // file: what has been found goes there; file + ".jsonl": everything that was tried. groups: the most lanes of one
  Search(Vulkan& vulkan, const Model& m, const rife_video& v, int lines, int block, int without, std::string to, int group, Upload up)
      : vk(vulkan), model(m), video(v), lines(lines), block(block), off(without), file(std::move(to)), most_lanes(group), upload(std::move(up)) {
    remember();
    if (vk.instruments.sized)
      for (int n = vk.d.least_lanes; n <= vk.d.most_lanes; n *= 2)
        if (n >= 8) waves.push_back(n);
    vk.keep_no_kernels();
    guard = std::thread([this] {
      for (; !over; std::this_thread::sleep_for(std::chrono::milliseconds(100)))
        if (hurry > 0 && now() > hurry) std::fprintf(stderr, "a way took too long: another search leaves it out\n"), std::_Exit(3);
    });
    commands = vk.commands(), stamps = vk.timestamps(2), done = vk.fence();
  }

  ~Search() { over = true, guard.join(); }

  // seconds: since the first one began, if this one goes on with the work of others
  void run(double seconds) {
    begin = now(), end = begin + (began + seconds - seconds_of_the_day()) * 1e3;
    found = Found::read(file);
    if (found.layers.empty() && !std::ifstream(file)) whole_network();
    make();
    std::vector<std::pair<double, std::string>> order;
    double all = 0;
    for (const auto& [key, layer] : layers) {
      const double ms = time_of(layer, layer.now, 3) * layer.times;
      if (ms > 0) order.emplace_back(ms, key), all += ms;
    }
    std::sort(order.rbegin(), order.rend());
    for (const auto& [ms, key] : order) say("{\"layer\": \"%s\", \"launches\": %d, \"ms\": %.3f}", key.c_str(), layers.at(key).times, ms);
    const double start = now();
    double ready = 0;
    if (!finished.empty()) {  // an earlier search did not come to its end
      const auto is_done = [&](const auto& x) { return finished.count(x.second) > 0; };
      order.erase(std::remove_if(order.begin(), order.end(), is_done), order.end());
      all = 0;
      for (const auto& x : order) all += x.first;
    }
    for (const auto& [ms, key] : order) {  // what is left of the time by what they cost, but no less than 4 s
      ready += ms;
      if (ms < 0.004 * all || now() > end) break;
      improve(key, std::min(end, std::max(now() + 4e3, start + (end - start) * 0.93 * ready / all)));
    }
    compare();
  }

 private:
  struct Layer {
    Convolution c;
    Kernel kernel;
    std::vector<Bind> binds;
    std::vector<char> args;
    Way usual, now;  // of the engine; of what has been found
    int times = 0;   // in a frame
  };
  static constexpr double kPatience = 30e3;  // ms for a driver to compile a kernel and run it once
  static constexpr double kWork = 8;         // ms that are timed at once: longer than the timer's steps, shorter than what a clock takes to fall

  static double now() { return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
  static double seconds_of_the_day() { return std::chrono::duration<double>(std::chrono::system_clock::now().time_since_epoch()).count(); }
  // A line into the file, with the seconds since the search began
  void note(const std::string& line) {
    char s[40];
    std::snprintf(s, sizeof(s), ", \"s\": %.1f}", seconds_of_the_day() - began);
    log << line.substr(0, line.size() - 1) << s << std::endl;
  }
  template <class... A>
  void say(const char* format, A... values) {
    char line[600];
    std::snprintf(line, sizeof(line), format, values...);
    std::printf("%s\n", line), std::fflush(stdout);
    note(line);
  }
  void tries(const std::string& way, double patience = kPatience) { note("{\"tries\": \"" + way + "\"}"), hurry = now() + patience; }

  // An earlier search that did not come to its end: this one goes on, without the way that its last line names
  void remember() {
    std::ifstream before(file + ".jsonl");
    std::string line, last;
    const auto is = [&](const char* what) { return line.rfind(std::string("{\"") + what + "\"", 0) == 0; };
    const auto text = [](const std::string& s) {
      const size_t from = s.find(": \"") + 3;
      return s.substr(from, s.find('"', from) - from);
    };
    while (std::getline(before, line)) {
      if (line.empty()) continue;
      if (is("began")) began = std::stod(line.substr(10));
      if (is("compared")) began = 0, finished.clear();
      if (is("best")) finished.insert(text(line));
      if (is("dead")) dead.insert(text(line));
      last = is("tries") ? text(line) : "";
    }
    log.open(file + ".jsonl", std::ios::app);
    if (began == 0) began = seconds_of_the_day(), log << "{\"began\": " << std::to_string(began) << "}" << std::endl;
    if (!last.empty()) dead.insert(last), note("{\"dead\": \"" + last + "\"}");
  }
  static std::string name(const std::string& key, const Way& w) { return key + " " + w.text(); }

  // -------------------------------------------------------------------------------------------------- whole frames
  struct Whole {
    Found f;
    Frames* frames = nullptr;
    Network* net = nullptr;
    Program p;
  };
  struct Made {  // once for buffers and once for images: what is made on a GPU stays until the end
    std::unique_ptr<Frames> frames;
    std::unique_ptr<PackedWeights> weights;
    std::unique_ptr<Network> net;
  };
  std::unique_ptr<Whole> whole(const Found& f) {
    auto w = std::make_unique<Whole>();
    w->f = f, f.use(vk);
    Made& m = made[{f.images, f.texels}];
    if (!m.net) {
      m.frames = std::make_unique<Frames>(vk, video, model.filter), m.weights = std::make_unique<PackedWeights>(vk, model);
      upload(*m.frames);
      m.net = std::make_unique<Network>(vk, *m.weights, *m.frames, picture_size(video, lines, 0, model.padding()), off);
    }
    w->frames = m.frames.get(), w->net = m.net.get();
    w->net->cut_again();
    vk.run(w->net->encode(0, false, 0));
    w->p = w->frames->prepare(1);
    for (const Program& q :
         {w->net->encode(1, false, 0), w->net->flow_at(0, 1, Network::kMiddle, block), w->net->output(0, 1, Network::kMiddle, Network::kMiddle, block, 0)})
      w->p.insert(w->p.end(), q.begin(), q.end());
    measure(w->p, 1);
    return w;
  }

  // Maps in buffers or images, how the plain kernels read theirs, and the size of all waves
  void whole_network() {
    std::vector<std::unique_ptr<Whole>> all;
    std::vector<int> sizes = {0};
    sizes.insert(sizes.end(), waves.begin(), waves.end());
    for (const int kind : {0, 1, 2, 3})
      for (const int lanes : sizes) {
        if (kind && !vk.d.fp16) continue;
        Found f;
        f.images = kind & 1, f.texels = kind & 2, f.lanes = lanes;
        const std::string id = f.maps() + " in waves of " + std::to_string(lanes);
        if (dead.count(id)) continue;
        tries(id, 4 * kPatience);  // some dozens of kernels
        try {
          all.push_back(whole(f));
          note("{\"ran\": \"" + id + "\"}");
        } catch (const std::exception& e) {
          dead.insert(id), say("{\"dead\": \"%s\", \"why\": \"%s\"}", id.c_str(), e.what());
        }
        hurry = 0;
      }
    const std::vector<double> ms = in_turn(all, 5);
    size_t best = 0;
    for (size_t i = 0; i < all.size(); ++i) {
      say("{\"whole\": \"%s\", \"waves\": %d, \"ms\": %.3f}", all[i]->f.maps().c_str(), all[i]->f.lanes, ms[i]);
      if (ms[i] < ms[best] * 0.99) best = i;
    }
    found = all.at(best)->f, found.write(file);
  }

  std::vector<double> in_turn(const std::vector<std::unique_ptr<Whole>>& all, int rounds) {
    std::vector<std::vector<double>> ms(all.size());
    for (int r = 0; r <= rounds; ++r) {
      for (size_t i = 0; i < all.size(); ++i) {
        const size_t n = r & 1 ? all.size() - 1 - i : i;
        measure(all[n]->p, 1);  // the first one finds the caches and the clock of the other kind
        const double t = measure(all[n]->p, 1);
        if (r) ms[n].push_back(t);
      }
      std::this_thread::sleep_for(std::chrono::milliseconds(300));
    }
    std::vector<double> middle;
    for (const auto& x : ms) middle.push_back(median(x));
    return middle;
  }

  // The engine's own way against all that was found, picture and time. The ways are right one by one already
  void compare() {
    std::vector<std::unique_ptr<Whole>> all;
    all.push_back(whole({})), all.push_back(whole(found));
    std::vector<uint8_t> shown[2];
    for (int i = 0; i < 2; ++i)
      vk.run(all[i]->p), shown[i].resize(all[i]->frames->words * 4), vk.download(all[i]->frames->output, shown[i].data(), shown[i].size());
    double sum = 0;
    for (size_t i = 0; i < shown[0].size(); ++i) sum += std::pow(shown[0][i] - shown[1][i], 2);
    const double db = 20 * std::log10(255.) - 10 * std::log10(std::max(sum / static_cast<double>(shown[0].size()), 1e-9));
    const std::vector<double> ms = in_turn(all, 9);
    say("{\"compared\": \"%s\", \"usual_ms\": %.3f, \"found_ms\": %.3f, \"db_to_usual\": %.1f, \"tried\": %d, \"pauses_s\": %.0f}",
        name_of({0, lines, block, std::min(video.width, video.height)}).c_str(), ms[0], ms[1], db, tried, paused / 1e3);
    if (db < 50) throw std::runtime_error("what was found makes another picture");
  }

  // ---------------------------------------------------------------------------------------------------- one layer
  void make() {  // the layers of a frame, with real maps in their memory
    frame = whole(found);
    vk.run(frame->p);
    layers.clear();
    Found usual;
    usual.images = found.images, usual.texels = found.texels, usual.lanes = found.lanes, usual.use(vk);
    const auto change = vk.instruments.change;
    vk.instruments.change = [&](Kernel& k, std::array<uint32_t, 3>& groups, const std::vector<Bind>& binds, const std::vector<char>& args) {
      change(k, groups, binds, args);
      if (!is_plain(k)) return;
      const Convolution c(k, args);
      const std::vector<int>& n = k.constants;
      const Way w = {"plain", n[2], n[3], n[4], n[5], 0, k.lanes};
      const auto it = layers.try_emplace(c.key(), Layer{c, k, binds, args, w, w, 0}).first;
      if (const auto f = found.layers.find(c.key()); f != found.layers.end()) it->second.now = f->second;
      ++it->second.times;
    };
    frame->net->cut_again();
    const Program again[] = {frame->net->encode(1, false, 0), frame->net->flow_at(0, 1, Network::kMiddle, block)};
    (void)again;
    vk.instruments.change = {};
  }

  // ms of a program, which the GPU does `times` times without a pause. Records it into the one buffer of commands that there is
  double measure(const Program& p, int times) {
    vk.begin(commands);
    vk.barrier(commands);
    vk.forget(commands, stamps, 2);
    vk.stamp(commands, stamps, 0);
    for (int i = 0; i < times; ++i)
      for (const Launch& l : p) vk.record(commands, l);  // throws if the driver refuses a kernel
    vk.stamp(commands, stamps, 1);
    vk.end(commands);
    vk.submit(commands, done);
    vk.wait(done);
    const std::vector<uint64_t> t = vk.ticks(stamps, 2);
    return static_cast<double>(t[1] - t[0]) * vk.d.tick_ns / 1e6 / times;
  }

  Launch launch(const Layer& l, const Way& w) {
    Kernel k = l.kernel;
    std::array<uint32_t, 3> g{};
    if (w.kernel == "plain") k.name = "plain_" + l.c.mode + (l.kernel.name.find("_wide") != std::string::npos ? "_wide" : "") + (found.texels ? "_texels" : "");
    compute(w, k, g, l.c);
    return vk.launch(k, l.c.key(), l.binds, l.args, g[0], g[1], g[2]);
  }

  bool possible(const Layer& l, const Way& w) const {
    const Shape s = shape_of(l.c, w);
    const int group = w.tiles * w.parts * w.outs, steps = l.c.a.taps * l.c.a.chunks;
    if (w.kernel != "plain" && (!l.c.any() || !vk.d.fp16)) return false;
    if (w.kernel == "plain" && w.chunks_last) return false;
    if (w.tiles < 1 || w.parts < 1 || w.outs < 1 || group > most_lanes || w.parts > steps || w.outs > tiles(l.c.a.cout, s.outputs)) return false;
    if (w.rows && (w.parts > 1 || !l.c.dense())) return false;
    if (w.chunks_last && (w.rows || l.c.a.chunks == 1)) return false;
    return w.parts == 1 || static_cast<size_t>(group) * s.rows * s.outputs * (s.fp32_sums ? 4 : 2) <= vk.d.group_memory;
  }

  // ms of one launch, the shortest of `times` looks; -1 if the driver refuses it. A launch that takes long is timed alone: a phone resets a GPU that does not
  // answer
  double time_of(const Layer& l, const Way& w, int times, double enough = 1e9) {
    const std::string id = name(l.c.key(), w);
    if (dead.count(id)) return -1;
    if (!launches.count(id)) {
      tries(id);
      ++tried;
      try {
        const Launch one = launch(l, w);
        vk.begin(commands), vk.record(commands, one), vk.end(commands);  // waits for the kernel
        launches.emplace(id, Program{one});
      } catch (const std::exception& e) {
        hurry = 0, dead.insert(id), say("{\"dead\": \"%s\"}", id.c_str());
        return -1;
      }
      const double once = measure(launches[id], 1);  // an error here is one of the device: this program ends, the next one knows by the last line why
      note("{\"ran\": \"" + id + "\", \"ms\": " + std::to_string(once) + "}"), hurry = 0;
      if (!right(l, launches[id], id)) {
        dead.insert(id), note("{\"dead\": \"" + id + "\"}");
        return -1;
      }
      if (once > 2 * enough) return once;
    }
    const Program& one = launches[id];
    double best = measure(one, 1);
    if (best > enough) return best;
    const int together = std::clamp(static_cast<int>(kWork / std::max(best, 1e-3)), 1, 200);
    best = measure(one, together);
    for (int i = 1; i < times; ++i) best = std::min(best, measure(one, together));
    return best;
  }

  // The same work again and again tells how fast the GPU is at the moment. Waits while it is hot
  double drift(const Layer& l) {
    double ms = time_of(l, l.usual, 2);
    double& cool = reference.try_emplace(l.c.key(), ms).first->second;
    cool = std::min(cool, ms);
    while (ms > 1.25 * cool && now() < end && paused < 0.2 * (now() - begin)) {  // where it stays hot there is no point in more
      std::this_thread::sleep_for(std::chrono::seconds(5)), paused += 5e3;
      ms = time_of(l, l.usual, 2);
    }
    return ms / cool;
  }

  // The map that a layer has written: of any way the one of the engine's own way
  std::vector<uint16_t> written(const Layer& l, const Program& p) {
    Buf out;
    out.b = l.binds.at(3).buffer.buffer;
    const auto& a = l.c.a;
    const int last = a.oplane > 0 ? 3 * a.oplane + (a.h / 2 - 1) * a.opitch + a.w / 2 : (a.h - 1) * a.opitch + a.w;
    out.size = (static_cast<size_t>(a.obase) + last + static_cast<size_t>(a.ocs) * (a.cout / 8 - 1)) * 16;
    if (zeros.size < out.size) zeros = vk.buffer(out.size);
    vk.run([&](VkCommandBuffer c) { vk.copy(c, zeros, out, out.size), vk.barrier(c); });
    vk.run(p);
    std::vector<uint16_t> map(out.size / 2);
    vk.download(out, map.data(), out.size);
    vk.run({launch(l, l.usual)});  // what others read
    return map;
  }
  bool right(const Layer& l, const Program& p, const std::string& id) {
    if (!l.c.any()) return true;  // the engine's own kernel, cut in another way
    std::vector<uint16_t>& expected = maps[l.c.key()];
    if (expected.empty()) expected = written(l, {launch(l, l.usual)});
    const std::vector<uint16_t> map = written(l, p);
    double sum = 0, apart = 0;
    const auto value = [](uint16_t h) {
      const int e = h >> 10 & 31, m = h & 1023;
      return (h & 0x8000 ? -1 : 1) * (e ? std::ldexp(1024 + m, e - 25) : std::ldexp(m, -24));
    };
    for (size_t i = 0; i < map.size(); ++i) {
      const double a = value(expected[i]), b = value(map[i]);
      sum += a * a, apart += (a - b) * (a - b);
    }
    const double share = std::sqrt(apart / std::max(sum, 1e-30));
    note("{\"checked\": \"" + id + "\", \"error\": " + std::to_string(share) + "}");
    if (!(share < 0.01)) say("{\"wrong\": \"%s\", \"error\": %.4f}", id.c_str(), share);
    return share < 0.01;
  }

  // What the layer would take with its maps in images: a network cannot be made that way yet, so this only says whether it is worth it
  void in_images(const Layer& l) {
    const int channels = l.c.a.chunks * 8, w = l.c.a.w, h = l.c.a.h;
    if (l.c.mode != "res" || !l.c.any() || now() > end) return;
    const std::string wanted = "images_" + std::to_string(channels) + "_";
    for (const auto& [kernel, code] : search_kernels()) {
      if (kernel.rfind(wanted, 0) != 0) continue;
      const int outputs = std::stoi(kernel.substr(wanted.size())), launches = tiles(channels, outputs), quads = 9 * channels / 4 * outputs / 4;
      Img maps[2];
      for (Img& m : maps) m = vk.image((w + 2) * channels / 8, h + 2, VK_FORMAT_R32G32B32A32_UINT, 16, true);
      const Buf filter = vk.buffer((static_cast<size_t>(quads) * 2 + outputs / 4) * 16);
      const std::string id = l.c.key() + " " + kernel;
      if (dead.count(id)) continue;
      tries(id);
      try {
        Program p;
        for (int i = 0; i < launches; ++i) {
          const kernel_arguments::PlaneArgs a = {h, w, 0, w + 2, w + 2, i * outputs / 8};
          p.push_back(
              vk.launch(Kernel(kernel), "", {Bind(maps[0], vk.sampler(Vulkan::NEAREST)), maps[1], Bind::uniform(filter)}, a, tiles(w, 16), tiles(h, 8)));
          p.back().parallel = i + 1 < launches;
        }
        double ms = measure(p, 1);
        const int together = std::clamp(static_cast<int>(kWork / std::max(ms, 1e-3)), 1, 200);
        for (int i = 0; i < 3; ++i) ms = i ? std::min(ms, measure(p, together)) : measure(p, together);
        hurry = 0;
        say("{\"in_images\": \"%s\", \"ms\": %.4f, \"best_ms\": %.4f}", id.c_str(), ms, time_of(l, l.now, 3));
      } catch (const Failure& e) {
        hurry = 0, say("{\"dead\": \"%s\"}", id.c_str());
      }
    }
  }

  void improve(const std::string& key, double until) {
    Layer& l = layers.at(key);
    std::map<Way, double> ms;  // at the speed of a cool GPU
    std::vector<Way> batch;
    double last = 0;
    const auto best = [&] { return std::min_element(ms.begin(), ms.end(), [](const auto& a, const auto& b) { return a.second < b.second; }); };
    const auto time_left = [&] { return now() < std::min(until, end); };
    const auto flush = [&] {
      const double before = drift(l);
      std::vector<std::pair<Way, double>> got;
      const double enough = ms.empty() ? 1e9 : 2 * best()->second * before;
      for (const Way& w : batch) {
        if (!time_left() && !ms.empty()) break;
        if (const double t = time_of(l, w, 2, enough); t > 0) got.emplace_back(w, t);
      }
      const double after = drift(l), speed = (before + after) / 2;
      for (const auto& [w, t] : got) ms[w] = t / speed;
      batch.clear();
      std::this_thread::sleep_for(std::chrono::milliseconds(static_cast<int>(std::min(400., (now() - last) / 3)))), last = now();
    };
    const auto look = [&](const Way& w) {
      if (!possible(l, w) || ms.count(w) || dead.count(name(key, w)) || std::count(batch.begin(), batch.end(), w) || !time_left()) return;
      batch.push_back(w);
      if (batch.size() == 6) flush();
    };
    last = now();
    look(l.usual), look(l.now);
    // The same layer of another size is the best guess
    for (const auto& [other, way] : found.layers)
      if (other.substr(0, other.rfind('_')) == key.substr(0, key.rfind('_'))) look(way);
    flush();
    if (ms.empty()) return;
    std::mt19937 random(1);
    const std::vector<int> two = {1, 2, 4, 8, 16, 32, 64};
    const std::vector<std::string> kinds = found.texels ? std::vector<std::string>{"texels"} : std::vector<std::string>{"fma", "mad", "half", "sum32", "fp32"};
    const auto shapes = [] {
      std::vector<std::string> s;
      for (const int p : {1, 2, 4, 8})
        for (const int c : {4, 8, 16})
          if (p * c <= 64) s.push_back(std::to_string(p) + "x" + std::to_string(c) + "_");
      return s;
    }();
    const auto kind_of = [&](const Way& w) { return w.kernel == "plain" ? kinds[0] : w.kernel.substr(w.kernel.find('_') + 1); };
    const auto shape_name = [](const Way& w) { return w.kernel == "plain" ? std::string("4x8_") : w.kernel.substr(0, w.kernel.find('_') + 1); };
    // One property after the other, all others as in the best way so far, until a whole turn finds nothing
    for (double before = 1e9; time_left() && best()->second < 0.995 * before;) {
      before = best()->second;
      if (l.c.any()) {
        for (const std::string& s : shapes) {
          Way w = best()->first;
          w.kernel = s + kind_of(w), look(w);
          w.tiles = std::max(1, w.tiles / 2), look(w);
        }
        flush();
        for (const std::string& kind : kinds) {
          Way w = best()->first;
          w.kernel = shape_name(w) + kind, look(w);
        }
        flush();
      }
      for (const int rows : {0, 1})
        for (const int chunks_last : {0, 1}) {
          Way w = best()->first;
          w.rows = rows, w.chunks_last = chunks_last, look(w);
          if (rows) w.parts = 1, look(w);
        }
      flush();
      for (const int tiles : two)
        for (const int parts : two)
          for (const bool full : {false, true}) {
            Way w = best()->first;
            w.tiles = tiles, w.parts = parts, w.outs = 1;
            if (parts > 1) w.rows = 0;
            while (full &&
                   possible(l,
                            [&] {
                              Way n = w;
                              n.outs *= 2;
                              return n;
                            }()) &&
                   w.tiles * w.parts * w.outs * 2 <= 128)
              w.outs *= 2;
            look(w);
          }
      flush();
      for (const int lanes : waves) {
        Way w = best()->first;
        w.lanes = lanes, look(w);
      }
      flush();
    }
    // Then around the best ones by chance: properties that only help together
    for (int misses = 0; time_left() && misses < 200;) {
      std::vector<std::pair<double, Way>> top;
      for (const auto& [w, t] : ms) top.emplace_back(t, w);
      std::partial_sort(top.begin(), top.begin() + static_cast<ptrdiff_t>(std::min<size_t>(top.size(), 6)), top.end());
      Way w = top[random() % std::min<size_t>(top.size(), 6)].second;
      for (int changes = 1 + static_cast<int>(random() % 3); changes; --changes) switch (random() % 7) {
          case 0:
            w.tiles = two[random() % 7];
            break;
          case 1:
            w.parts = two[random() % 6];
            break;
          case 2:
            w.outs = two[random() % 4];
            break;
          case 3:
            w.rows = !w.rows;
            break;
          case 4:
            w.chunks_last = !w.chunks_last;
            break;
          case 5:
            if (!waves.empty()) w.lanes = waves[random() % waves.size()];
            break;
          default:
            if (l.c.any()) w.kernel = shapes[random() % shapes.size()] + kinds[random() % kinds.size()];
        }
      const size_t before = ms.size() + batch.size();
      look(w);
      misses = ms.size() + batch.size() == before ? misses + 1 : 0;
    }
    flush();
    // The best five once more, in turn with the engine's own
    std::vector<std::pair<double, Way>> top;
    for (const auto& [w, t] : ms) top.emplace_back(t, w);
    std::sort(top.begin(), top.end());
    top.resize(std::min<size_t>(top.size(), 5)), top.emplace_back(0, l.usual);
    std::vector<std::vector<double>> rounds(top.size());
    drift(l);
    for (int r = 0; r < 7; ++r)
      for (size_t i = 0; i < top.size(); ++i) rounds[i].push_back(time_of(l, top[i].second, 1));
    std::vector<std::pair<double, Way>> last_look;
    for (size_t i = 0; i < top.size(); ++i) last_look.emplace_back(median(rounds[i]), top[i].second);
    const double own = last_look.back().first;
    std::sort(last_look.begin(), last_look.end());
    for (const auto& [t, w] : last_look) {
      if (t <= 0) continue;
      say("{\"best\": \"%s\", \"way\": \"%s\", \"ms\": %.4f, \"usual_ms\": %.4f, \"usual\": \"%s\", \"looked_at\": %zu}", key.c_str(), w.text().c_str(), t, own,
          l.usual.text().c_str(), ms.size());
      if (t < 0.99 * own) found.layers[key] = l.now = w, found.write(file);
      in_images(l);
      break;
    }
  }

  Vulkan& vk;
  const Model& model;
  const rife_video video;
  const int lines, block, off;
  const std::string file;
  const int most_lanes;
  const Upload upload;
  std::ofstream log;
  std::vector<int> waves;
  Found found;
  std::unique_ptr<Whole> frame;
  std::map<std::string, Layer> layers;
  std::map<std::string, double> reference;  // ms of the engine's own way on a cool GPU
  std::set<std::string> dead, finished;     // ways; layers
  std::map<std::string, std::vector<uint16_t>> maps;
  std::map<std::string, Program> launches;  // of every way that was tried
  std::map<std::pair<bool, bool>, Made> made;
  Buf zeros;
  VkCommandBuffer commands;
  VkQueryPool stamps;
  VkFence done;
  int tried = 0;
  double began = 0;  // s of the system's clock
  double begin = 0, end = 0, paused = 0;
  std::atomic<double> hurry{0};
  std::atomic<bool> over{false};
  std::thread guard;
};
