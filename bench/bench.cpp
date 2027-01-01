// The network on one GPU: is it right, how long does a frame take, and where does the time go. bench/README.md
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <filesystem>
#include <functional>
#include <map>
#include <memory>
#include <sstream>
#include <thread>
#include <tuple>

#include "../src/core/json_string.h"
#include "../src/core/levels.h"
#include "../src/core/parts.h"
#include "../src/core/times.h"
#include "../src/engine/vulkan/network.h"
#include "../src/engine/vulkan/rates.h"
#include "../src/engine/vulkan/tune.h"
#ifdef RIFE_OPPONENTS
#include "../src/engine/vulkan/opponents.h"
#endif
#ifdef __ANDROID__
#include "../src/engine/vulkan/android.h"
#endif
#ifdef RIFE_HEXAGON
#include "../src/engine/vulkan/hexagon/filters.h"
#include "../src/engine/vulkan/hexagon/network.h"
#endif
#ifdef RIFE_METAL
#include "../src/engine/metal/kernels.h"
#endif
#include "clip.h"
#include "samples.h"
#include "wrong.h"
#ifdef RIFE_SEARCH
#include "lab/search.h"
#endif

extern const char* const kCommit;  // cmake/commit.cmake; "": unknown

namespace {

const char* const kUsage = R"(bench <model.gguf> <clip.bin> [options]     (clip.bin: bench/clip.py)
Every measurement is a line of JSON. Times are those of the GPU for one new frame (its luma picture and features) and one output frame.
  --level <level>       only this one, such as 720-5: lines of the network's picture ("full": those of the frames) and how many blocks run. Pictures are
                        compared where the clip holds those of this level
  --gpu <text>          the first GPU with this in its name or UUID
  --fps                 one new frame at a time, 5 s warm-up then 5 s and at least 240 frames, with a reference at t=0.5
  --seconds <s>         of measuring per exit, 2
  --kernels             the time of every layer
  --tune                finds the fastest cuts of the layers first, as `rife device.tune`, and times with them
  --cut <a,b,c>         every layer in this way (Cuts in src/core/cuts.h)
  --source <file>       Metal: kernels in its language, in place of those of the same name
  --soak <n>            one level at full speed for n seconds (negative: exactly -n frames), with a reference picture
  --sustained <s>       frame after frame, a line every 10 s; with --period <ms> one frame every so many ms, as in playback
  --play <24|30>        for --seconds: such a video at 60 frames per second. What lies between two frames is computed at once when the later one is there
  --corner <0-6>        voltage level of the DSP, where the device has one that the engine uses (src/engine/vulkan/hexagon/hexagon.h)
  --on-chip <MB>        of the DSP's memory, as if it had no more
  --gpu-only            without it
  --gpu-mhz <n>         Android with an Adreno: at about this clock
  --wall                time one submission at a time, including host waits, as with the DSP
  --statistics          what the driver's compiler says about every kernel
  --code <directory>    also its machine code, one file per kernel
  --plain               the kernels for GPUs without a matrix step
  --off <parts>         without these parts of the engine (rife_part): shared_run, local_correction, correction, sparse_motion; or all. With commas between them
  --filter <name>       of the output, instead of the model file's: bspline9, catmull_rom, bilinear
  --npu-wait <name>     event (default) or semaphore with shared DSP memory
  --arithmetic <name>   fp16 (default) or int8, if the model file holds both
  --levels <s>          only this: 100 frames of every level that the network can have for this clip, until so many seconds are over
  --end-to-end <n>      only this: n new frames one by one, each from the submission to the end of the wait for the GPU, and beside it the time of the GPU
                        for the same frames; the levels of README.md, or the one of --level
  --at-most <s>         ends --end-to-end earlier at a level that takes longer
  --submissions <n>     of --end-to-end: a frame in so many pieces, each waited for before the next one
  --search <s>          only this: for so many seconds the fastest ways to compute the layers of the first level of the clip (lab/search.h); with --found
  --found <file>        what a search has found: it writes there, all others compute that way
  --one-by-one          only this: every launch of a new frame submitted alone, and how long the driver takes to compile every kernel, with a line before each.
                        Where a driver crashes or hangs the last lines name the kernel
  --as <what>           tries other ways that the engine has on this GPU, with commas between them: fp32 (no 16-bit arithmetic), fp32_sums, registers (large
                        maps as images, filters in uniform buffers), unoptimized (by the driver), lanes=<n> of a wave,
                        busy=<n> (Device::busy: how a layer is cut), and for the plain convolutions texels (map and filter through images), buffers (without),
                        parts (a sum is always shared by lanes), sums (the memory of the group at full length, used or not) and no_rows (no kernel that
                        walks a filter by its rows)
  --pictures <folder>   writes the frames that are compared, as they are in memory, planes without gaps
  --cache <directory>   of the compiled kernels, the current one
  --beside <name>       only this, in builds with RIFE_OPPONENTS: 1000 intervals of 24 to 60 frames per second in which dis or memc makes the right half
)";

std::string parts(int some) {  // their names, in quotes
  std::string s;
  for (const auto& [part, name] : kParts)
    if (some & part && part != RIFE_ALL_PARTS) s.append(s.empty() ? "\"" : ", \"").append(name).append("\"");
  return s;
}

double now_ms() { return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

std::string read_word(const std::string& path) {
  std::ifstream f(path);
  std::string s;
  f >> s;
  return s;
}

std::string mhz_of(double value) { return value > 0 ? std::to_string(std::lround(value)) : "null"; }

class BenchClock : public Clock {
 public:
  explicit BenchClock(Vulkan& gpu) : Clock(gpu) {
#ifdef __ANDROID__
    // Prepare before the timed frames so compiling the probe cannot leave the GPU idle before the reading.
    const int lanes = vk.d.group_lanes < 256 ? 128 : 256;
    const Buf a = vk.buffer((lanes + 3) * 16), k = vk.buffer(512);
    vk.upload(a, std::vector<uint32_t>(a.size / 4, 0x38003800).data(), a.size);
    vk.upload(k, std::vector<float>(k.size / 4, 0.5f).data(), k.size);
    const Kernel kernel(std::string(vk.d.fp16 ? "probe_mad16_" : "probe_mad32_") + std::to_string(lanes));
    probe = std::make_unique<Timed>(
        vk, Program{vk.launch(kernel, "clock", {a, vk.buffer(kThreads * 16), Bind::uniform(k)}, Rates::Args{64, 0, 0, 0, 0, 0}, kThreads / lanes)}, 1);
#endif
  }

  std::string reading(double mhz = 0) {
#ifdef __ANDROID__
    if (mhz <= 0) mhz = system_mhz();
    if (mhz <= 0) {
      const double ms = probe->ms();
      if (ms <= 0) throw std::runtime_error("the GPU timer did not advance during the arithmetic probe");
      return "\"mhz\": null, \"probe_tflops\": " + std::to_string(kThreads * 64. * 128 * 2 / ms / 1e9) +
             (vk.d.fp16 ? ", \"probe_bits\": 16" : ", \"probe_bits\": 32");
    }
#endif
    return "\"mhz\": " + mhz_of(mhz);
  }

#ifdef __ANDROID__
  static double system_mhz() {
    for (const char* path : {"/sys/class/kgsl/kgsl-3d0/gpuclk", "/sys/class/kgsl/kgsl-3d0/devfreq/cur_freq"}) {
      const double hz = std::atof(read_word(path).c_str());
      if (hz > 0) return hz / 1e6;
    }
    return std::atof(read_word("/sys/kernel/gpu/gpu_clock").c_str());
  }

 private:
  static constexpr int kThreads = 1536 * 256;
  std::unique_ptr<Timed> probe;
#endif
};

// Record anew as in Vulkan::run. Each timed interval ends before a DSP call or the return to the caller.
class Wall {
 public:
  Wall(Vulkan& gpu, int last)
      : vk(gpu), commands(vk.commands()), done(vk.fence()), queries(2 * static_cast<uint32_t>(last + 3)), pool(vk.timestamps(queries)) {}

  void run(const Program& p) {
    uint32_t n = 0;
    auto first = p.begin();
    const auto submit = [&](auto end) {
      if (first == end) return;
      vk.begin(commands);
      vk.barrier(commands);
      if (!n) vk.forget(commands, pool, queries);
      vk.stamp(commands, pool, n++);
      for (auto it = first; it != end; ++it) vk.record(commands, *it);
      vk.barrier(commands);
      vk.stamp(commands, pool, n++);
      vk.end(commands);
      vk.submit(commands, done);
#ifdef __ANDROID__
      // Rotate through the GPU portions. Reject readings taken when the submission has already finished.
      if (n / 2 - 1 == sample && status) {
        const double mhz = BenchClock::system_mhz();
        if (mhz > 0 && status(vk.dev, done) == VK_NOT_READY) frequencies.push_back(mhz);
      }
#endif
      const double start = now_ms();
      vk.wait(done);
      fence_ms += now_ms() - start;
    };
#ifdef RIFE_HEXAGON
    for (auto it = first; it != p.end(); ++it) {
      if (!it->dsp) continue;
      submit(it);
      const double start = now_ms();
      it->dsp();
      dsp_call_ms += now_ms() - start;
      first = it + 1;
    }
#endif
    submit(p.end());
    if (!n) throw std::runtime_error("no GPU work for wall timing");
    sample = (sample + 1) % (n / 2);
    const auto ticks = vk.ticks(pool, n);
    for (uint32_t i = 0; i < n; i += 2) gpu_ms += static_cast<double>(ticks[i + 1] - ticks[i]) * vk.d.tick_ns / 1e6;
  }

  void reset() {
    gpu_ms = fence_ms = dsp_call_ms = 0;
    frequencies.clear();
  }

  void report(double frames) const {
    std::printf(", \"gpu_ms\": %.4f, \"fence_ms\": %.4f, \"dsp_call_ms\": %.4f, \"mhz\": %s, \"mhz_samples\": %zu", gpu_ms / frames, fence_ms / frames,
                dsp_call_ms / frames, mhz_of(median(frequencies)).c_str(), frequencies.size());
    if (!frequencies.empty()) {
      const auto [low, high] = std::minmax_element(frequencies.begin(), frequencies.end());
      std::printf(", \"mhz_min\": %.0f, \"mhz_max\": %.0f", *low, *high);
    }
  }

 private:
  Vulkan& vk;
  VkCommandBuffer commands;
  VkFence done;
  const uint32_t queries;
  VkQueryPool pool;
#ifdef __ANDROID__
  PFN_vkGetFenceStatus status = reinterpret_cast<PFN_vkGetFenceStatus>(vk.function("vkGetFenceStatus"));
#endif
  uint32_t sample = 0;
  std::vector<double> frequencies;
  double gpu_ms = 0, fence_ms = 0, dsp_call_ms = 0;
};

// Temperatures in degrees C that a phone's shell may read, as members of a JSON object
std::string temperatures() {
  std::string s;
  double gpu = 0, dsp = 0;
  std::error_code error;
  for (std::filesystem::directory_iterator it("/sys/class/thermal", error); !error && it != std::filesystem::directory_iterator(); it.increment(error)) {
    if (it->path().filename().string().rfind("thermal_zone", 0) != 0) continue;
    const std::string dir = it->path().string(), type = read_word(dir + "/type");
    const bool cores = type.rfind("gpuss", 0) == 0, npu = type.rfind("nsp", 0) == 0;
    if (!cores && !npu && type != "battery" && type.rfind("shell_", 0) != 0) continue;
    const double c = std::atof(read_word(dir + "/temp").c_str()) / 1000;
    if (cores)
      gpu = std::max(gpu, c);
    else if (npu)
      dsp = std::max(dsp, c);
    else
      s.append(", \"").append(type).append("_c\": ").append(std::to_string(c), 0, 5);
  }
  if (dsp > 0) s += ", \"dsp_c\": " + std::to_string(dsp).substr(0, 5);
  return "\"gpu_c\": " + std::to_string(gpu).substr(0, 5) + s;
}

// Of times in ms, as members of a JSON object
std::string mean_and_tail(const std::vector<double>& ms) {
  const double slow = 1.8 * median(ms);
  const auto count = std::count_if(ms.begin(), ms.end(), [slow](double t) { return t >= slow; });
  char s[240];
  std::snprintf(s, sizeof(s), "\"count\": %zu, \"mean_ms\": %.3f, \"p90_ms\": %.3f, \"p95_ms\": %.3f, \"p99_ms\": %.3f, \"max_ms\": %.3f, \"slow\": %zu",
                ms.size(), mean(ms), at_share(ms, 0.9), at_share(ms, 0.95), at_share(ms, 0.99), at_share(ms, 1), static_cast<size_t>(count));
  return s;
}
double uptime() { return std::atof(read_word("/proc/uptime").c_str()); }  // s
double cpu_ms() { return static_cast<double>(std::clock()) * 1e3 / CLOCKS_PER_SEC; }

struct Options {
  std::string model, clip, gpu, code, filter, arithmetic, without, beside, cut, source, as, pictures, found, level, npu_wait = "event", cache = ".";
  int off = 0;
  double seconds = 2, sustained = 0, period = 0, levels = 0, end_to_end = 0, play = 0, corner = -1, gpu_mhz = 0, on_chip = 0, at_most = 1e9, submissions = 1,
         soak = 0, search = 0;
  bool fps = false, gpu_only = false, wall = false, kernels = false, tune = false, statistics = false, plain = false, one_by_one = false;

  Options(int argc, char** argv) {
    std::map<std::string, std::string*> texts = {
        {"--gpu", &gpu},       {"--code", &code},        {"--cache", &cache},   {"--off", &without}, {"--filter", &filter},     {"--arithmetic", &arithmetic},
        {"--beside", &beside}, {"--cut", &cut},          {"--source", &source}, {"--as", &as},       {"--pictures", &pictures}, {"--found", &found},
        {"--level", &level},   {"--npu-wait", &npu_wait}};
    std::map<std::string, double*> numbers = {
        {"--seconds", &seconds},         {"--sustained", &sustained}, {"--period", &period},   {"--levels", &levels},         {"--play", &play},
        {"--corner", &corner},           {"--gpu-mhz", &gpu_mhz},     {"--on-chip", &on_chip}, {"--end-to-end", &end_to_end}, {"--at-most", &at_most},
        {"--submissions", &submissions}, {"--search", &search},       {"--soak", &soak}};
    std::map<std::string, bool*> switches = {{"--fps", &fps},     {"--kernels", &kernels},   {"--tune", &tune}, {"--statistics", &statistics},
                                             {"--plain", &plain}, {"--gpu-only", &gpu_only}, {"--wall", &wall}, {"--one-by-one", &one_by_one}};
    const std::vector<std::string> words(argv + 1, argv + argc);
    for (size_t i = 0; i < words.size(); ++i) {
      const std::string& o = words[i];
      const bool has_value = i + 1 < words.size();
      if (switches.count(o))
        *switches[o] = true;
      else if (texts.count(o) && has_value)
        *texts[o] = words[++i];
      else if (numbers.count(o) && has_value)
        *numbers[o] = std::atof(words[++i].c_str());
      else if (o[0] != '-' && model.empty())
        model = o;
      else if (o[0] != '-' && clip.empty())
        clip = o;
      else
        throw std::runtime_error("what is " + o + "?\n" + kUsage);
    }
    if (clip.empty()) throw std::runtime_error(kUsage);
    use_semaphore(npu_wait.c_str());
    off = parts_of(without);
  }
};

int find_gpu(const std::string& text) {
  const std::vector<Engine::Gpu> all = Vulkan::gpus();
  for (size_t i = 0; i < all.size(); ++i)
    if (all[i].name.find(text) != std::string::npos || ("GPU-" + all[i].id).find(text) != std::string::npos) return static_cast<int>(i);
  throw std::runtime_error("no GPU with " + text + " in its name");
}

// Constants of plain.slang that only the kernel itself has to agree about
void change(Kernel& k, bool parts, bool sums, bool no_rows) {
  if (k.name.rfind("plain_", 0) != 0) return;
  int &group = k.constants.at(1), &shared = k.constants.at(3), &rows = k.constants.at(5), &length = k.constants.at(6);
  if (parts && shared == 1) group *= 2, shared = 2;
  if (no_rows || shared > 1) rows = 0;
  if (sums || shared > 1) length = group * 4 * (k.name.rfind("plain_features", 0) == 0 ? 1 : 2);
}

// The other ways of the engine that `--as` names. Before the first kernel is made
void take(Vulkan& vk, const std::string& ways) {
  std::istringstream all(ways);
  bool parts = false, sums = false, no_rows = false;
  for (std::string way; std::getline(all, way, ',');) {
    const size_t sign = way.find('=');
    const int value = sign == std::string::npos ? 0 : std::atoi(way.c_str() + sign + 1);
    way.resize(std::min(sign, way.size()));
    if (way == "fp32")
      vk.d.plain = true, vk.d.only_fp32();
    else if (way == "fp32_sums")
      vk.d.fp32 = true;
    else if (way == "registers")
      vk.d.full_planes = vk.d.constant_registers = true;
    else if (way == "texels")
      vk.d.texels = true;
    else if (way == "buffers")
      vk.d.texels = vk.d.constant_registers = false;
    else if (way == "unoptimized")
      vk.instruments.unoptimized = true;
    else if (way == "parts")
      parts = true;
    else if (way == "sums")
      sums = true;
    else if (way == "no_rows")
      no_rows = true;
    else if (way == "busy" && value > 0)
      vk.d.busy = value;
    else if (way == "lanes" && vk.instruments.sized && value >= vk.d.least_lanes && value <= vk.d.most_lanes)
      vk.instruments.lanes = value;
    else
      throw std::runtime_error("this GPU has no " + way + (value ? "=" + std::to_string(value) : ""));
  }
  if (parts || sums || no_rows) vk.instruments.change = [=](Kernel& k, auto&&...) { change(k, parts, sums, no_rows); };
}

void append(Program& p, const Program& q) { p.insert(p.end(), q.begin(), q.end()); }

void upload(Vulkan& vk, const Clip& c, Frames& frames) {  // both frames, into the first two slots
  const Buf host = vk.buffer(frames.bytes, true);
  for (int i = 0; i < 2; ++i) {
    std::memcpy(host.host, c.frames[i].data(), c.frames[i].size());
    vk.run([&](VkCommandBuffer b) {
      size_t at = 0;
      for (int p = 0; p < 3; ++p)
        vk.copy(b, host, at, frames.slot[i].plane[p]), at += static_cast<size_t>(frames.plane[p].size.w) * frames.plane[p].size.h * frames.plane[p].bytes;
    });
    vk.run(frames.prepare(i));
  }
}

std::vector<double> ms_of(const std::vector<Sampled::Sample>& samples) {
  std::vector<double> ms;
  for (const Sampled::Sample& s : samples) ms.push_back(s.ms);
  return ms;
}

void write(const Frames& frames, const std::string& path, const std::vector<char>& made) {
  std::ofstream f(path, std::ios::binary);
  for (const Frames::Plane& p : frames.plane)
    for (int y = 0; y < p.size.h; ++y) f.write(&made[(p.at + static_cast<size_t>(y) * p.row_words) * 4], static_cast<std::streamsize>(p.size.w) * p.bytes);
  if (!f) throw std::runtime_error("cannot write " + path);
}

int reference(Vulkan& vk, const Frames& frames, const std::vector<char>& expected_frame, int last, const std::string& path = {}) {
  int error = 0;
  std::vector<char> made(frames.words * 4);
  vk.download(frames.output, made.data(), made.size());
  const char* expected = expected_frame.data();
  if (!path.empty()) write(frames, path, made);
  std::printf("{\"check\": \"output frame\", \"blocks\": %d", last + 1);
  for (int p = 0; p < 3; ++p) {
    const Frames::Plane& plane = frames.plane[p];
    double sum = 0;
    int most = 0;
    for (int y = 0; y < plane.size.h; ++y)
      for (int x = 0; x < plane.size.w; ++x, expected += plane.bytes) {
        const char* m = &made[(plane.at + static_cast<size_t>(y) * plane.row_words) * 4 + static_cast<size_t>(x) * plane.bytes];
        const auto code = [&](const char* c) { return static_cast<uint8_t>(c[0]) | (plane.bytes > 1 ? static_cast<uint8_t>(c[1]) << 8 : 0); };
        const int d = std::abs(code(m) - code(expected));
        sum += static_cast<double>(d) * d, most = std::max(most, d);
      }
    const double mean = sum / (static_cast<double>(plane.size.h) * plane.size.w);
    const double db = 20 * std::log10(frames.codes) - 10 * std::log10(std::max(mean, 1e-9));
    if (db < 55) error = std::max(error, most);
    std::printf(", \"%c_db\": %.1f, \"%c_largest\": %d", "yuv"[p], db, "yuv"[p], most);
  }
  std::printf("}\n");
  std::fflush(stdout);
  return error;
}

// Do not adopt a bad first frame as the baseline. If it keeps coming back,
// only download again when the samples change.
struct FirstPicture {
  int error = 0;
  Pictures::Sample failed{};
  void verify(Vulkan& vk, const Frames& frames, const std::vector<char>& expected, Pictures::Key key, Pictures& pictures, const std::string& path = {}) {
    const auto& current = pictures.first.at(key);
    if (!error || failed != current || !path.empty()) error = reference(vk, frames, expected, std::get<0>(key), path);
    if (error) {
      failed = current;
      pictures.fail(error);
      pictures.first.erase(key);
    }
  }
};

// Every level at the size of the clip, a line each. The most wanted ones come first
void time_levels(Vulkan& vk, const Model& model, const Clip& clip, double seconds, int off) {
  const double end = now_ms() + seconds * 1e3;
  WarmUp warm_up;
  BenchClock clock(vk);
  PackedWeights weights(vk, model);
  std::map<bool, std::unique_ptr<Frames>> frames;                           // by the filter of the output: B-spline or Catmull-Rom
  std::map<std::tuple<bool, int, int>, std::unique_ptr<Network>> networks;  // and the lines of the picture and what is off
  const auto time = [&](int lines, int last, int runs, bool interval, bool correction, bool bspline) {
    if (now_ms() > end) return;
    std::unique_ptr<Frames>& f = frames[bspline];
    if (!f) f = std::make_unique<Frames>(vk, clip.video, bspline ? Model::BSPLINE : Model::CATMULL_ROM), upload(vk, clip, *f);
    const int without = off | (correction ? 0 : RIFE_CORRECTION);
    std::unique_ptr<Network>& net = networks[{bspline, lines, without}];
    if (!net) net = std::make_unique<Network>(vk, weights, *f, picture_size(clip.video, lines, 0, model.padding()), without);
    vk.run(net->encode(0, false, 0));
    PictureSamples checks(vk, *f);
    Program p = f->prepare(1);
    append(p, net->encode(1, false, 0));
    size_t start = 0;
    const auto filter = bspline ? Model::BSPLINE : Model::CATMULL_ROM;
    const auto expected_at = [&](float t) { return clip.picture(lines, last, 0, t, filter == model.filter ? "" : Model::kFilters[filter]); };
    const bool compare = without == clip.off && runs == 1 && (interval ? expected_at(0.4f) && expected_at(0.8f) : expected_at(0.5f) != nullptr);
    if (!compare) std::puts(R"({"reference":"missing","comparison":"repeats only"})");
    for (const float t : interval ? std::vector<float>{0.4f, 0.8f} : std::vector<float>{0.5f}) {
      const float run = runs == 1 ? 0.5f : t;
      if (runs == 2 || t < 0.8f) append(p, net->flow_at(0, 1, run, last));
      append(p, net->output(0, 1, t, run, last, 0));
      checks.append_to(p);
      if (compare) {
        vk.run(Program(p.begin() + static_cast<ptrdiff_t>(start), p.end()));
        checks.read({last, 0, t});
        if (const int error = reference(vk, *f, *expected_at(t), last)) {
          checks.pictures.fail(error);
          checks.report();
          throw std::runtime_error("the picture is wrong: less than 55 dB");
        }
        start = p.size();
      }
    }
    constexpr int kTogether = 20, kTimes = 5;
    Sampled many(clock, p, kTogether);
    const auto batch = [&] {
      auto result = many.run();
      checks.read({last, 0, 0.5f}, kTogether, interval ? 2 : 1);
      return result;
    };
    keep_busy(warm_up, [&] { return ms_of(batch()); });
    std::vector<double> ms, mhz;
    for (int i = 0; i < kTimes; ++i)
      for (const auto& f : batch()) {
        ms.push_back(f.ms);
        if (f.mhz > 0) mhz.push_back(f.mhz);
      }
    const auto reading = clock.reading(mean(mhz));
    std::printf("{\"case\": \"%s\", \"level\": \"%s\", \"runs\": %d, \"correction\": %d, \"local\": %d, \"bspline\": %d, ", interval ? "24to60" : "30to60",
                name_of({0, lines, last, clip.shorter()}).c_str(), runs, correction, correction && !(off & RIFE_LOCAL_CORRECTION), bspline);
    std::printf("\"frames\": %zu, \"mean_ms\": %.4f, \"p90\": %.4f, \"p95\": %.4f, \"p99\": %.4f, \"max\": %.4f, %s}\n", ms.size(), mean(ms), at_share(ms, 0.9),
                at_share(ms, 0.95), at_share(ms, 0.99), at_share(ms, 1), reading.c_str());
    if (!checks.report()) throw std::runtime_error("output picture check failed");
    std::fflush(stdout);
  };
  const std::vector<std::pair<int, int>> shared = {{360, 3}, {480, 3}, {720, 3}, {720, 4}};
  const auto single = [&](bool correction, bool bspline) {
    for (const int lines : {360, 480, 540, 720, 864, 1080, 0})
      for (const int last : {3, 4})
        if (lines < clip.shorter()) time(lines, last, 1, false, correction, bspline);
  };
  single(true, true);
  for (const auto& [lines, last] : shared)
    for (const int runs : {1, 2}) time(lines, last, runs, true, true, true);
  single(false, false);
  for (const auto& [lines, last] : shared) time(lines, last, 2, true, false, true);
  single(false, true);
  single(true, false);
  if (now_ms() > end) std::printf("{\"stopped\": \"%.0f s are over\"}\n", seconds);
}

// Every layer of `p` in the same way, for networks that are made or cut again from now on
void cut(Vulkan& vk, const Program& p, const std::string& way) {
  std::array<int, 3> c{};
  if (std::sscanf(way.c_str(), "%d,%d,%d", &c[0], &c[1], &c[2]) != 3) throw std::runtime_error("--cut needs three numbers with commas between them");
  Cuts all;
  for (const Launch& l : p)
    if (!l.layer.empty()) all.layers[l.layer][l.places] = c;
  vk.d.cuts = all;
}

// One new frame of each level, submitted alone
void time_end_to_end(Vulkan& vk, const Model& model, const Clip& clip, const std::vector<std::pair<int, int>>& levels, int count, int off,
                     const std::string& way, double at_most, int submissions, const std::string& filter) {
  WarmUp warm_up;
  BenchClock clock(vk);
  PackedWeights weights(vk, model);
  Frames frames(vk, clip.video, model.filter);
  upload(vk, clip, frames);
  for (const auto& [lines, last] : levels) {
    Network net(vk, weights, frames, picture_size(clip.video, lines, 0, model.padding()), off);
    const auto new_frame = [&, last = last] {
      Program p = frames.prepare(1);
      append(p, net.encode(1, false, 0));
      append(p, net.flow_at(0, 1, 0.5f, last));
      append(p, net.output(0, 1, 0.5f, 0.5f, last, 0));
      return p;
    };
    if (!way.empty()) cut(vk, new_frame(), way), net.cut_again();
    vk.run(net.encode(0, false, 0));
    PictureSamples checks(vk, frames);
    Program p = new_frame();
    checks.append_to(p);
    std::vector<std::unique_ptr<Timed>> pieces;
    for (int i = 0; i < submissions; ++i) {
      const auto from = [&](int n) { return p.begin() + static_cast<ptrdiff_t>(p.size() * n / submissions); };
      pieces.push_back(std::make_unique<Timed>(vk, Program(from(i), from(i + 1)), 1));
    }
    const auto* expected = clip.off == off ? clip.picture(lines, last, 0, 0.5f, filter) : nullptr;
    if (!expected) std::puts(R"({"reference":"missing","comparison":"repeats only"})");
    FirstPicture first;
    bool compared = false;
    const auto frame = [&, last = last] {
      double ms = 0;
      for (const auto& piece : pieces) ms += piece->ms();
      const bool need_reference = expected && !compared;
      checks.read({last, 0, 0.5f});
      if (need_reference) {
        if (checks.pictures.checked)
          first.verify(vk, frames, *expected, {last, 0, 0.5f}, checks.pictures);
        else if (reference(vk, frames, *expected, last))
          throw std::runtime_error("the picture is wrong: less than 55 dB");
        compared = !first.error;
      }
      return ms;
    };
    Sampled with_clock(clock, p, 20);
    keep_busy(warm_up, [&] { return std::vector<double>{frame()}; });
    std::vector<double> whole, gpu, mhz;
    const double begun = now_ms();
    for (int i = 0; i < count && now_ms() - begun < at_most * 1e3; ++i) {
      const double start = now_ms();
      gpu.push_back(frame());
      whole.push_back(now_ms() - start);
    }
    if (clock.follows() && !first.error) {
      for (const auto& s : with_clock.run())  // not beside the frames that count: the clock is read by a kernel, which may miss some
        if (s.mhz > 0) mhz.push_back(s.mhz);
      checks.read({last, 0, 0.5f}, 20);
    }
    const auto reading = clock.reading(mean(mhz));
    std::printf("{\"level\": \"%s\", \"end_to_end\": {%s}, \"gpu\": {%s}, %s, %s}\n", name_of({0, lines, last, clip.shorter()}).c_str(),
                mean_and_tail(whole).c_str(), mean_and_tail(gpu).c_str(), reading.c_str(), temperatures().c_str());
    if (!checks.report()) throw std::runtime_error("output picture check failed");
    std::fflush(stdout);
  }
}

// Which launch does a driver not survive? A new frame, launch by launch
void one_by_one(Vulkan& vk, const Model& model, const Clip& clip, int off) {
  vk.instruments.watch = [](const std::string& key, double ms) {
    if (ms < 0)
      std::printf("{\"compiles\": \"%s\"}\n", key.c_str());
    else
      std::printf("{\"compiled\": \"%s\", \"ms\": %.1f}\n", key.c_str(), ms);
    std::fflush(stdout);
  };
  PackedWeights weights(vk, model);
  Frames frames(vk, clip.video, model.filter);
  upload(vk, clip, frames);
  Network net(vk, weights, frames, picture_size(clip.video, clip.lines, 0, model.padding()), off);
  const auto run = [&](const Program& p) {
    vk.pipelines();  // all that were asked for are compiled
    for (const Launch& l : p) {
      std::printf("{\"begins\": \"%s\", \"role\": \"%s\", \"groups\": [%u, %u, %u]", l.kernel.key().c_str(), l.role.c_str(), l.groups[0], l.groups[1],
                  l.groups[2]);
      std::fflush(stdout);
      const double start = now_ms();
      vk.run({l});
      std::printf(", \"ran_ms\": %.2f}\n", now_ms() - start);
      std::fflush(stdout);
    }
  };
  run(frames.prepare(0)), run(net.encode(0, false, 0)), run(frames.prepare(1)), run(net.encode(1, false, 0));
  const int last = clip.blocks[0];
  run(net.flow_at(0, 1, 0.5f, last)), run(net.output(0, 1, 0.5f, 0.5f, last, 0));
}

class Bench {
 public:
  Bench(Vulkan& vulkan, const Model& model, const Clip& c, int off, bool use_dsp, [[maybe_unused]] const std::string& npu_wait, int corner, double on_chip,
        bool same_filter)
      : vk(vulkan), clip(c), off(off), same_filter(same_filter), frames(vulkan, c.video, model.filter), weights(vulkan, model), clock(vulkan) {
    const Size picture = picture_size(c.video, c.lines, 0, model.padding());
#ifdef RIFE_HEXAGON
    const Hexagon::Unit u = Hexagon::unit();
    bool room = true;
    try {
      if (use_dsp && !u.program_id().empty()) {
        dsp = std::make_unique<Hexagon>(corner < 0 ? Hexagon::kEconomical : corner, static_cast<uint32_t>(on_chip * (1 << 20)));
        room = HexagonNetwork::fits(*dsp, model, picture);
        if (!room) dsp.reset();  // the GPU alone, as in the engine
      }
      if (dsp) {
        HexagonNetwork::share(vk, *dsp, HexagonNetwork::memory(model, picture), hexagon_filters(model));
        std::fprintf(stderr, "DSP memory: %s\n", dsp->shared_diagnostic.c_str());
        if (!vk.staged() && use_semaphore(npu_wait.c_str())) vk.make_dsp_timeline();
        vk.sharing = true;
        net = std::make_unique<HexagonNetwork>(vk, *dsp, weights, frames, picture, off);
      }
    } catch (const std::exception& e) {
      if (const auto* failure = dynamic_cast<const Failure*>(&e); failure && failure->code == RIFE_BAD_ARGUMENT) throw;
      std::fprintf(stderr, "GPU only: %s\n", e.what());
      dsp.reset();
    }
    vk.sharing = false;
    std::printf("{\"dsp\": \"v%d\", \"on_chip_mb\": %.1f, \"open\": %s, \"room\": %s, \"used\": %s}\n", u.generation, u.on_chip / 1048576.,
                u.open ? "true" : "false", room ? "true" : "false", dsp ? "true" : "false");
#else
    (void)use_dsp, (void)corner, (void)on_chip;
#endif
    if (!net) net = std::make_unique<Network>(vk, weights, frames, picture, off);
    checks = std::make_unique<PictureSamples>(vk, frames, with_dsp());
    upload(vk, c, frames);
    run(net->encode(0, false, 0));
  }

  bool soak(double duration) {
#ifndef RIFE_SAMPLES
    (void)duration;
    throw std::runtime_error("soak needs Vulkan");
#else
    const int last = clip.blocks.front();
    PictureSamples& samples = *checks;
    const Pictures::Key key{last, 0, clip.time};
    std::unique_ptr<Stamped> timed;
    if (!with_dsp()) {
      const Program p = new_frame_and_output(last);
      std::vector<char> mark(p.size());
      mark.at(p.size() - 2) = mark.at(p.size() - 1) = 1;
      timed = std::make_unique<Stamped>(vk, p, mark);
    }
    double gpu = 0, sampling = 0, host = 0;
    const double start = now_ms();
    double next = 10000;
    Pictures& pictures = samples.pictures;
    FirstPicture first;
    do {
      if (timed) {
        const auto times = timed->run();
        gpu += times[times.size() - 2];
        sampling += times.back();
      } else
        run(new_frame_and_output(last));
      const double before = now_ms();
      const bool need_reference = pictures.first.empty();
      samples.read(key);
      host += now_ms() - before;
      if (need_reference) first.verify(vk, frames, *clip.picture(clip.lines, last, 0, clip.time), key, pictures);
      if (now_ms() - start >= next) {
        std::printf("{\"elapsed_s\": %.2f, \"frames\": %d, \"wrong\": %d}\n", (now_ms() - start) / 1000, pictures.checked, pictures.wrong);
        std::fflush(stdout);
        next += 10000;
      }
    } while (duration < 0 ? pictures.checked < -duration : now_ms() - start < duration * 1000);
    if (!timed) {
      std::printf("{\"soak_s\": %.3f, \"check_cpu_us\": %.3f}\n", (now_ms() - start) / 1000, 1000 * host / pictures.checked);
      return samples.report();
    }
    std::printf("{\"soak_s\": %.3f, \"gpu_ms\": %.5f, \"sample_gpu_us\": %.3f, \"check_cpu_us\": %.3f, \"check_percent\": %.3f}\n", (now_ms() - start) / 1000,
                gpu / pictures.checked, 1000 * sampling / pictures.checked, 1000 * host / pictures.checked, gpu ? 100 * (sampling + host) / gpu : 0);
    return samples.report();
#endif
  }

  int result() const {
    if (checks->report()) return 0;
    std::fprintf(stderr, "wrong output picture at frame %d\n", checks->pictures.runs.front().first);
    return 1;
  }

  void check(const std::string& pictures) {
    for (const int last : clip.blocks) {
      run(net->encode(1, false, 0));
      // Prime the cached launches at a different time, then ask for the reference.
      for (const float t : {clip.time == 0.4f ? 0.8f : 0.4f, clip.time}) {
        Program p = interpolate(t, last);
        checks->append_to(p);
        run(p);
        const std::string path = pictures.empty() || t != clip.time ? "" : pictures + "/" + name_of({0, clip.lines, last, clip.shorter()}) + ".yuv";
        compare(last, 0, t, true, path);
        diagnose(last, 0);
      }
    }
  }

  void fps() {
    for (const int last : clip.blocks) {
      const auto* expected = clip.picture(clip.lines, last, 0, 0.5f);
      if (!expected || clip.off != off || !same_filter) throw std::runtime_error("--fps needs a reference at t=0.5 for this level and model");
      const auto frame = [&] {
        Program p = new_frame();
        append(p, interpolate(0.5f, last));
        run(p);
      };
      const auto check_output = [&] {
        if (reference(vk, frames, *expected, last)) throw std::runtime_error("the picture is wrong: less than 55 dB");
      };
      frame();
      check_output();
      std::vector<double> wall;
      measure_frames(5, 1, now_ms, frame);
      const auto rate = measure_frames(5, 240, now_ms, [&] {
        const double start = now_ms();
        frame();
        wall.push_back(now_ms() - start);
      });
      check_output();
      std::printf(R"({"level": "%s", "fps": %.9f, "frames": %lld, "seconds": %.9f, "mean_ms": %.6f, "p99_ms": %.6f})"
                  "\n",
                  name_of({0, clip.lines, last, clip.shorter()}).c_str(), rate.fps(), static_cast<long long>(rate.frames), rate.seconds, mean(wall),
                  at_share(wall, 0.99));
      std::fflush(stdout);
    }
  }

  bool with_dsp() const {
#ifdef RIFE_HEXAGON
    return dsp != nullptr;
#else
    return false;
#endif
  }
  // From the start of a submission to its end: the timestamps of the GPU do not say what it waited for
  void time_calls(double seconds) {
    if (seconds <= 0) return;
    for (const int last : clip.blocks) {
      Wall timing(vk, last);
#ifdef RIFE_HEXAGON
      const bool shared = dsp && !vk.staged();
#else
      constexpr bool shared = false;
#endif
      const auto call = [&] {
        const Program q = new_frame_and_output(last);
        const double start = now_ms();
        if (shared)
          run(q);
        else
          timing.run(q);
        compare(last, 0, clip.time, false);
        const double ms = now_ms() - start;
        diagnose(last, 0);
        return ms;
      };
      keep_busy(warm_up, [&] { return std::vector<double>{call()}; });
#ifdef RIFE_HEXAGON
      if (dsp) dsp->copied_bytes = 0, dsp->copy_ms = dsp->dsp_ms = 0;
#endif
      timing.reset();
      std::vector<double> wall;
      for (const double end = now_ms() + seconds * 1e3; now_ms() < end;) wall.push_back(call());
      if (wall.empty()) return;
      std::printf("{\"frame\": \"new frame + output, wall\", \"blocks\": %d, %s", last + 1, mean_and_tail(wall).c_str());
      if (shared)
        std::printf(", %s", clock.reading().c_str());
      else
        timing.report(static_cast<double>(wall.size()));
#ifdef RIFE_HEXAGON
      if (dsp && !shared) std::printf(", \"dsp_ms\": %.4f", dsp->dsp_ms / wall.size());
      if (dsp && dsp->copied_bytes)
        std::printf(", \"cpu_copy_bytes\": %llu, \"cpu_copy_ms\": %.4f", static_cast<unsigned long long>(dsp->copied_bytes / wall.size()),
                    dsp->copy_ms / wall.size());
#endif
      std::printf(", \"picture_wrong\": %s}\n", checks->pictures.wrong ? "true" : "false");
      std::fflush(stdout);
    }
  }

  // Playback of a video with `fps` frames per second at 60. A line every 10 s; ms: from the arrival of a frame to the end of the last output before it
  void source_frame(int last, int fps, int n, bool first) {
    const int older = (n + 1) & 1;  // the new frame is in the other slot
    // 24 frames per second: outputs at 0, 0.4, 0.8, 1.2, 1.6 source frames
    const std::vector<float> times = fps == 30 ? std::vector<float>{0.5f} : n & 1 ? std::vector<float>{0.4f, 0.8f} : std::vector<float>{0.2f, 0.6f};
    for (const float t : times) {
      Program p;
      if (t == times.front()) p = frames.prepare(1 - older), append(p, net->encode(1 - older, false, 0));
      if (t == times.front() || off & RIFE_SHARED_RUN) append(p, net->flow_at(older, 1 - older, run_for(t), last));
      append(p, net->output(older, 1 - older, t, run_for(t), last, 0));
      checks->append_to(p);
      run(p);
      compare(last, older, t, first);
      diagnose(last, older);
    }
  }

  void play(int last, int fps, double seconds) {
    source_frame(last, fps, 1, true);
    source_frame(last, fps, 2, true);
    const double period = 1e3 / fps, start = now_ms() + period;
    for (int n = 1, line = 10; n <= seconds * fps; line += 10) {
      std::vector<double> work;
      double busy = 0, all = 0;
      int late = 0;
      const double from = uptime(), cpu = cpu_ms();
      for (; n <= std::min<double>(line, seconds) * fps; ++n) {
        const double due = start + n * period;
        std::this_thread::sleep_for(std::chrono::duration<double, std::milli>(due - now_ms()));
        source_frame(last, fps, n, false);
        work.push_back(now_ms() - due), late += work.back() > period;
        if (n % fps == 0) {  // the kernel driver of the phone: us that the GPU worked in its last window, and the length of that
          std::ifstream f("/sys/class/kgsl/kgsl-3d0/gpubusy");
          double a = 0, b = 0;
          if (f >> a >> b) busy += a, all += b;
        }
      }
      if (work.empty()) break;
      const double used = cpu_ms() - cpu, to = uptime();
      const auto reading = clock.reading();
      const double n_work = static_cast<double>(work.size());
      std::printf("{\"play\": \"%d to 60\", \"blocks\": %d, \"s\": %.0f, %s, ", fps, last + 1, static_cast<double>(n) / fps, mean_and_tail(work).c_str());
      std::printf("\"picture_wrong\": %s, ", checks->pictures.wrong ? "true" : "false");
      std::printf("%s, \"late\": %d, \"gpu_busy_percent\": %.1f, \"cpu_ms_per_s\": %.1f, \"uptime\": [%.1f, %.1f], %s}\n", reading.c_str(), late,
                  all > 0 ? 100 * busy / all : 0, used * fps / n_work, from, to, temperatures().c_str());
      std::fflush(stdout);
    }
  }

  // As rife_tune does it, for frames of this size, and goes on with what it has found
  void tune() {
    const double start = now_ms();
    const Tuning found = ::tune(vk, weights.model, {clip.video}, [](double) { return true; });
    net->cut_again();
    checks->allow_rounding(frames);
    for (const auto& [layer, cuts] : found.cuts.layers)
      for (const auto& [places, c] : cuts) std::printf("{\"layer\": \"%s\", \"places\": %d, \"cut\": [%d, %d, %d]}\n", layer.c_str(), places, c[0], c[1], c[2]);
    for (const rife_gain& g : found.gains)
      std::printf("{\"level\": \"%s\", \"before_ms\": %.4f, \"after_ms\": %.4f}\n", name_of({0, g.lines, g.blocks - 1, std::min(g.width, g.height)}).c_str(),
                  g.before_ms, g.after_ms);
    std::printf("{\"tune_s\": %.1f}\n", (now_ms() - start) / 1e3);
    std::fflush(stdout);
  }

  void cut(const std::string& way) {
    Program all;
    for (const int last : clip.blocks) append(all, new_frame_and_output(last));
    ::cut(vk, all, way);
    net->cut_again();
  }

  void time_frames(double seconds) {  // the exits in turn, `seconds` each
    struct Exit {
      std::string what;
      int last, outputs;
      size_t launches;
      std::unique_ptr<Sampled> many;
      std::unique_ptr<Timed> one;
      double record;
      std::vector<Sampled::Sample> samples;
      std::vector<double> wall;
    };
    std::vector<Exit> exits;
    for (const int last : clip.blocks) {
      source_frame(last, 24, 1, true);
      int outputs = 0;
      for (const auto& [what, p] :
           {std::pair<const char*, Program>{"new frame + output", new_frame_and_output(last)}, {"24 to 60: new frame + 2 outputs", interval(last)}}) {
        auto sampled = std::make_unique<Sampled>(clock, p, 8);
        auto one = std::make_unique<Timed>(vk, p, 1);
        exits.push_back({what, last, ++outputs, p.size(), std::move(sampled), std::move(one), record_us(last), {}, {}});
        keep_busy(warm_up, [&] {
          const auto batch = exits.back().many->run();
          checks->read({last, 0, clip.time}, 8, outputs);
          return ms_of(batch);
        });
      }
    }
    const double end = now_ms() + seconds * 1e3 * static_cast<double>(exits.size());
    while (now_ms() < end)
      for (Exit& x : exits) {
        for (const auto& s : x.many->run()) x.samples.push_back(s);
        const Pictures::Key key{x.last, 0, clip.time};
        checks->read(key, 8, x.outputs);
        const double start = now_ms();
        x.one->ms();
        checks->read(key, 1, x.outputs);
        x.wall.push_back(now_ms() - start);
      }
    const auto reading = clock.follows() ? "" : clock.reading();
    for (const Exit& x : exits) {
      std::vector<double> ms, mhz;
      std::string all;
      for (const auto& s : x.samples) {
        ms.push_back(s.ms), mhz.push_back(s.mhz);
        char one[48];
        std::snprintf(one, sizeof(one), "%s[%.3f, %s]", all.empty() ? "" : ", ", s.ms, mhz_of(s.mhz).c_str());
        all += one;
      }
      const auto [least, most] = std::minmax_element(ms.begin(), ms.end());
      const auto [slowest, fastest] = std::minmax_element(mhz.begin(), mhz.end());
      std::printf("{\"frame\": \"%s\", \"blocks\": %d, \"gpu_ms\": %.3f, \"min_ms\": %.3f, \"max_ms\": %.3f, \"wall_ms_one\": %.3f, ", x.what.c_str(),
                  x.last + 1, median(ms), *least, *most, median(x.wall));
      std::printf("\"record_us\": %.1f, \"frames\": %zu, \"launches\": %zu, %s, \"min_mhz\": %s, \"max_mhz\": %s}\n", x.record, ms.size(), x.launches,
                  (clock.follows() ? clock.reading(median(mhz)) : reading).c_str(), mhz_of(*slowest).c_str(), mhz_of(*fastest).c_str());
      std::printf("{\"samples\": \"%s: ms, MHz\", \"blocks\": %d, \"frames\": [%s]}\n", x.what.c_str(), x.last + 1, all.c_str());
    }
    std::fflush(stdout);
  }

#ifdef RIFE_OPPONENTS
  // Another method alone, between two frames of 24 per second: the motion, and the right half of the outputs at two times
  void beside(const std::string& name) {
    const rife_method method = name == "dis" ? RIFE_DIS : RIFE_MEMC;
    const Size s = frames.plane[0].size;
    const rife_area right = {s.w / 2, 0, s.w - s.w / 2, s.h};
    Opponents opponents(vk, frames);
    run(opponents.prepare(0));
    Program p = opponents.prepare(1);
    append(p, opponents.motion(method, 0, 1, false, true, right));
    for (const float t : {0.4f, 0.8f}) {
      append(p, opponents.output(method, 0, 1, t, false, 0, right));
      checks->append_to(p);
    }
    time_kernels(p, 0, 2);
    Sampled many(clock, p, 10);
    const auto batch = [&] {
      auto result = many.run();
      checks->read({0, 0, 0.5f}, 10, 2);
      return result;
    };
    keep_busy(warm_up, [&] { return ms_of(batch()); });
    std::vector<double> ms, mhz;
    while (ms.size() < 1000)
      for (const auto& one : batch()) ms.push_back(one.ms), mhz.push_back(one.mhz);
    std::printf("{\"beside\": \"%s\", \"launches\": %zu, %s, %s}\n", name.c_str(), p.size(), clock.reading(mean(mhz)).c_str(), mean_and_tail(ms).c_str());
  }
#endif

  void time_kernels(int last) { time_kernels(new_frame_and_output(last), last, 1); }
  void time_kernels(const Program& p, int last,
                    int outputs) {  // timestamps behind the launches; a layer that is repeated alone would run on maps it has overwritten
    const auto key = [](const Launch& l) { return l.role + ", " + l.kernel.name.substr(0, l.kernel.name.find_last_not_of("0123456789_") + 1); };
    std::vector<std::string> order;
    std::map<std::string, int> launches;
    std::map<std::string, std::string> cut;  // the first launch's: numbers of groups, and the constants of its kernel (Network::conv)
    for (const Launch& l : p)
      if (!launches[key(l)]++) {
        order.push_back(key(l));
        std::string s = std::to_string(l.groups[0] * l.groups[1] * l.groups[2]) + ", \"constants\": [";
        for (size_t i = 0; i < l.kernel.constants.size(); ++i) s += (i ? ", " : "") + std::to_string(l.kernel.constants[i]);
        cut[key(l)] = s + "]";
      }
    Sampled sampled(clock, p, 4, true);  // the last of four, with the caches of steady work
    const auto batch = [&] {
      const auto sample = sampled.run().back();
      checks->read({last, 0, clip.time}, 4, outputs);
      return sample;
    };
    keep_busy(warm_up, [&] { return std::vector<double>{batch().ms}; });
    std::vector<double> whole, frequencies;
    std::map<std::string, std::vector<std::pair<double, double>>> runs;  // {MHz, us}
    for (int i = 0; i < 60; ++i) {
      const auto last_sample = batch();
      whole.push_back(last_sample.ms), frequencies.push_back(last_sample.mhz);
      std::map<std::string, std::pair<double, double>> sum;  // {cycles, us}
      for (size_t l = 0; l < p.size(); ++l) {
        const auto& [ms, mhz] = sampled.launch[l];
        sum[key(p[l])].first += ms * mhz * 1e3, sum[key(p[l])].second += ms * 1e3;
      }
      for (const auto& [k, v] : sum) runs[k].emplace_back(v.second > 0 ? v.first / v.second : 0, v.second);
    }
    const auto reading = clock.reading(median(frequencies));
    for (const std::string& k : order) {
      auto& v = runs[k];
      std::sort(v.begin(), v.end());
      std::vector<double> all, low, high;
      for (size_t i = 0; i < v.size(); ++i) all.push_back(v[i].second), (i * 2 < v.size() ? low : high).push_back(v[i].second);
      std::printf("{\"role\": \"%s\", \"blocks\": %d, \"launches\": %d, \"groups\": %s, \"us\": %.2f, \"us_at_mhz\": [[%.1f, %s], [%.1f, %s]]}\n", k.c_str(),
                  last, launches[k], cut[k].c_str(), mean(all), median(low), mhz_of(v[v.size() / 4].first).c_str(), median(high),
                  mhz_of(v[v.size() * 3 / 4].first).c_str());
    }
    std::printf("{\"kernels_sum_ms\": %.3f, \"blocks\": %d, %s}\n", median(whole), last + 1, reading.c_str());
    std::fflush(stdout);
  }

  void sustained(int last, double seconds, double period) {
    const Program p = new_frame_and_output(last);
    Timed one(vk, p, 1);
    Sampled with_clock(clock, p, 1);
    const double start = now_ms();
    double s = 0;
    for (double next = 0; s < seconds; next += 10) {
      std::vector<double> gpu, wall;
      std::string reading;
      for (; s < std::min(next, seconds) || gpu.empty(); s = (now_ms() - start) / 1e3) {
        const double t0 = now_ms();
        gpu.push_back(one.ms());
        checks->read({last, 0, clip.time});
        wall.push_back(now_ms() - t0);
        const double rest = period - wall.back();
        if (period > 0 && (now_ms() - start + rest) / 1e3 >= std::min(next, seconds)) reading = clock.reading();
        if (rest > 0) std::this_thread::sleep_for(std::chrono::duration<double, std::milli>(t0 + period - now_ms()));
      }
      if (reading.empty()) {
        double mhz = 0;
        if (period <= 0 && clock.follows()) {
          mhz = with_clock.run()[0].mhz;
          checks->read({last, 0, clip.time});
        }
        reading = clock.reading(mhz);
      }
      std::printf("{\"%s\": %d, \"s\": %.0f, \"frames\": %zu, \"gpu_ms\": %.3f, \"p95_ms\": %.3f, \"wall_ms\": %.3f, \"wall\": {%s}, ",
                  period > 0 ? "paced" : "sustained", last, s, gpu.size(), median(gpu), at_share(gpu, 0.95), median(wall), mean_and_tail(wall).c_str());
      std::printf("%s, %s}\n", reading.c_str(), temperatures().c_str());
      std::fflush(stdout);
    }
  }

  // How long the driver takes for the kernels of all exits; nearly nothing when --cache holds them
  void compile(double start) {
    frames.prepare(1);
    for (const int last : clip.blocks) net->every_kernel(last);  // not the launches of a frame: the DSP would wait for that one
    const size_t kernels = vk.pipelines().size();
    std::printf("{\"kernels\": %zu, \"compiled_s\": %.2f}\n", kernels, (now_ms() - start) / 1e3);
    std::fflush(stdout);
  }

  // Numbers of the driver's compiler for every kernel (instructions, registers, ...); with a folder also its machine code
  void statistics(const std::string& folder) {
    if (!vk.instruments.statistics) return;
#define FUNCTION(f) const auto f = reinterpret_cast<PFN_vk##f>(vk.function("vk" #f))
    FUNCTION(GetPipelineExecutablePropertiesKHR);
    FUNCTION(GetPipelineExecutableStatisticsKHR);
    FUNCTION(GetPipelineExecutableInternalRepresentationsKHR);
#undef FUNCTION
    for (const auto& [name, p] : vk.pipelines()) {
      const VkPipelineInfoKHR pi = {VK_STRUCTURE_TYPE_PIPELINE_INFO_KHR, nullptr, p.p};
      uint32_t n = 0;
      GetPipelineExecutablePropertiesKHR(vk.dev, &pi, &n, nullptr);
      for (uint32_t e = 0; e < n; ++e) {
        const VkPipelineExecutableInfoKHR ei = {VK_STRUCTURE_TYPE_PIPELINE_EXECUTABLE_INFO_KHR, nullptr, p.p, e};
        uint32_t m = 0;
        GetPipelineExecutableStatisticsKHR(vk.dev, &ei, &m, nullptr);
        std::vector<VkPipelineExecutableStatisticKHR> s(m, {VK_STRUCTURE_TYPE_PIPELINE_EXECUTABLE_STATISTIC_KHR});
        GetPipelineExecutableStatisticsKHR(vk.dev, &ei, &m, s.data());
        std::printf("{\"compiled\": \"%s\"", name.c_str());
        for (const auto& x : s) {
          if (x.format == VK_PIPELINE_EXECUTABLE_STATISTIC_FORMAT_FLOAT64_KHR)
            std::printf(", \"%s\": %.3f", x.name, x.value.f64);
          else
            std::printf(", \"%s\": %lld", x.name, static_cast<long long>(x.value.i64));
        }
        std::printf("}\n");
        if (folder.empty()) continue;
        GetPipelineExecutableInternalRepresentationsKHR(vk.dev, &ei, &m, nullptr);
        std::vector<VkPipelineExecutableInternalRepresentationKHR> text(m, {VK_STRUCTURE_TYPE_PIPELINE_EXECUTABLE_INTERNAL_REPRESENTATION_KHR});
        GetPipelineExecutableInternalRepresentationsKHR(vk.dev, &ei, &m, text.data());
        std::vector<std::vector<char>> store;
        for (auto& t : text) store.emplace_back(t.dataSize), t.pData = store.back().data();
        GetPipelineExecutableInternalRepresentationsKHR(vk.dev, &ei, &m, text.data());
        for (uint32_t i = 0; i < m; ++i) {
          std::string file = name + "." + std::to_string(i) + ".txt";
          std::replace(file.begin(), file.end(), ' ', '_');
          std::ofstream f(std::string(folder).append("/").append(file), std::ios::binary);
          f << text[i].name << ": " << text[i].description << "\n";
          f.write(store[i].data(), static_cast<std::streamsize>(text[i].dataSize));
        }
      }
    }
    std::fflush(stdout);
  }

 private:
  std::map<Pictures::Key, FirstPicture> references;
  void compare(int last, int older, float t, bool full, const std::string& path = {}) {
    const Pictures::Key key{last, older, t};
    checks->read(key);
    if (!full && (!references.count(key) || !references.at(key).error)) return;
    const auto* expected = clip.picture(clip.lines, last, older, t);
    if (!expected || clip.off != off || !same_filter) {
      std::puts(R"({"reference":"missing","comparison":"repeats only"})");
    } else if (checks->pictures.checked) {
      references[key].verify(vk, frames, *expected, key, checks->pictures, path);
    } else if (reference(vk, frames, *expected, last, path)) {
      throw std::runtime_error("the picture is wrong: less than 55 dB");
    }
  }
  void diagnose(int last, int older) {
    if (!checks->pictures.wrong || diagnosed) return;
    diagnosed = true;
    if (const char* path = std::getenv("RIFE_WRONG_MAP")) {
      try {
        wrong_map(vk, *net, frames, clip.lines, last, older, path);
      } catch (const std::exception& e) {
        std::fprintf(stderr, "wrong map: %s\n", e.what());
      }
    }
  }
  bool diagnosed = false;
  void run(const Program& p) {
    vk.run(p, [&] { net->meanwhile(); });
  }
  float run_for(float t) const { return off & RIFE_SHARED_RUN ? t : Network::kMiddle; }
  Program new_frame_and_output(int last) {
    Program p = new_frame();
    append(p, interpolate(clip.time, last));
    checks->append_to(p);
    return p;
  }
  // What a player needs from one frame of 24 per second to the next one to show 60: that frame, and the outputs at two times
  Program interval(int last) {
    Program p = new_frame();
    for (const float t : {0.4f, 0.8f}) {
      if (t < 0.8f || off & RIFE_SHARED_RUN) append(p, net->flow_at(0, 1, run_for(t), last));
      append(p, net->output(0, 1, t, run_for(t), last, 0));
      checks->append_to(p);
    }
    return p;
  }
  Program new_frame() {
    Program p = frames.prepare(1);
    append(p, net->encode(1, false, 0));
    return p;
  }
  Program interpolate(float t, int last) {
    Program p = net->flow_at(0, 1, run_for(t), last);
    append(p, net->output(0, 1, t, run_for(t), last, 0));
    return p;
  }
  // What an output frame costs the CPU: its commands are recorded anew for every time and exit
  double record_us(int last) {
    std::vector<double> us;
    const VkCommandBuffer c = vk.commands();
    for (int i = 0; i < 50; ++i) {
      const double start = now_ms();
      vk.begin(c);
      for (const Launch& l : interpolate((static_cast<float>(i) + 0.5f) / 50, last)) vk.record(c, l);
      vk.end(c);
      us.push_back((now_ms() - start) * 1e3);
    }
    return median(us);
  }

  Vulkan& vk;
  const Clip& clip;
  const int off;
  const bool same_filter;
  Frames frames;
  PackedWeights weights;
  BenchClock clock;
  WarmUp warm_up;
#ifdef RIFE_HEXAGON
  std::unique_ptr<Hexagon> dsp;
#endif
  std::unique_ptr<PictureSamples> checks;
  std::unique_ptr<Network> net;
};

int run(const Options& o) {
  Clip clip(o.clip);
  bool compared = true;  // whether the clip holds pictures of the level
  if (!o.level.empty()) {
    const auto [lines, blocks] = numbers_of(o.level, '-', "full");
    if (lines < 1 || blocks < 1) throw std::runtime_error(no_level(o.level));
    compared = clip.choose(lines == INT_MAX ? 0 : lines, blocks - 1);
  }
  Model model(o.model);
  if (!o.filter.empty()) model.filter = Model::filter_named(o.filter);
  if (!o.arithmetic.empty()) model.choose_arithmetic(o.arithmetic);
#ifdef RIFE_METAL
  std::ifstream source(o.source);
  if (!o.source.empty() && !source) throw std::runtime_error("no file " + o.source);
  metal_source(std::string(std::istreambuf_iterator<char>(source), {}));
#else
  if (!o.source.empty()) throw std::runtime_error("--source is for Metal");
#endif
  Vulkan vk(find_gpu(o.gpu), o.cache, true);
  vk.d.plain |= o.plain;
  take(vk, o.as);
#ifdef RIFE_SEARCH
  if (!o.found.empty() && !o.search) Found::read(o.found).use(vk);
#endif
#ifdef __ANDROID__
  if (o.gpu_mhz > 0) vk.ask_for_clock(static_cast<int>(o.gpu_mhz));
#endif
  vk.instruments.code = !o.code.empty();
  const Device& d = vk.d;
  std::printf(
      "{\"commit\": \"%s\", \"device\": %s, \"driver\": %s, \"matrix_step\": \"%d x %d x 16%s\", \"lanes\": %d, \"on_chip_mb\": %.1f, "
      "\"cubic_sampler\": %s, ",
      kCommit, json_string(d.name).c_str(), json_string(d.driver).c_str(), d.M, d.N, d.plain ? ", not used" : "", d.lanes,
      static_cast<double>(d.chip_memory) / 1e6, d.cubic ? "true" : "false");
  const auto of_blocks = [&](const std::function<int(const Block&)>& value) {
    std::string s;
    for (const Block& b : model.blocks) s += (s.empty() ? "" : ", ") + std::to_string(value(b));
    return s;
  };
  std::printf(
      "\"structure\": {\"feature_stride\": %d, \"image_stem\": [%s], \"output_stride\": [%s], \"resconvs\": [%s], \"area_inputs\": %s, \"reduction_width\": "
      "%g}, ",
      model.feature_stride, of_blocks([](const Block& b) { return static_cast<int>(b.image_stem); }).c_str(),
      of_blocks([](const Block& b) { return b.output_stride; }).c_str(), of_blocks([](const Block& b) { return static_cast<int>(b.dilations.size()); }).c_str(),
      model.area_inputs ? "true" : "false", model.reduction_width);
  std::printf("\"frame\": \"%dx%d\", \"bits\": %d, \"network_lines\": %d, %s}\n", clip.video.width, clip.video.height, clip.video.bits,
              picture_size(clip.video, clip.lines, 0, model.padding()).h, temperatures().c_str());
  std::printf("{\"off\": [%s], \"output_filter\": \"%s\", \"arithmetic\": \"%s\"}\n", parts(o.off).c_str(), Model::kFilters[model.filter],
              model.int8  ? "int8"
              : vk.d.fp16 ? "fp16"
                          : "fp32");
  std::fflush(stdout);
  if (o.levels > 0) {
    time_levels(vk, model, clip, o.levels, o.off);
    return 0;
  }
  if (o.end_to_end > 0) {
    std::vector<std::pair<int, int>> levels = {{360, 3}, {480, 3}, {720, 3}, {720, 4}, {0, 4}};
    if (!o.level.empty()) levels = {{clip.lines, clip.blocks[0]}};
    time_end_to_end(vk, model, clip, levels, static_cast<int>(o.end_to_end), o.off, o.cut, o.at_most, static_cast<int>(o.submissions), o.filter);
    return 0;
  }
#ifdef RIFE_SEARCH
  if (o.search > 0) {
    if (o.found.empty()) throw std::runtime_error("--search needs --found");
    Search(vk, model, clip.video, clip.lines, clip.blocks[0], o.off, o.found, vk.d.group_lanes, [&](Frames& f) { upload(vk, clip, f); }).run(o.search);
    return 0;
  }
#endif
  if (o.one_by_one) return one_by_one(vk, model, clip, o.off), 0;
  const double start = now_ms();
  Bench bench(vk, model, clip, o.off, !o.gpu_only, o.npu_wait, static_cast<int>(o.corner), o.on_chip, o.filter.empty());
  bench.compile(start);
  if (!o.cut.empty()) bench.cut(o.cut);
#ifdef RIFE_OPPONENTS
  if (!o.beside.empty()) return bench.beside(o.beside), bench.statistics(o.code), bench.result();
#endif
  const bool as_clip = o.off == clip.off && o.filter.empty() && compared;  // else the clip has other pictures
  if (o.fps) return bench.fps(), 0;
  if (o.soak) {
    if (!as_clip || clip.blocks.size() != 1) throw std::runtime_error("soak needs one level with a reference");
    if (!o.gpu_only && !bench.with_dsp()) return std::puts(R"({"skip":"no DSP for this level"})"), 0;
    return bench.soak(o.soak) ? 0 : 1;
  }
  if (as_clip) bench.check(o.pictures);
  if (o.play > 0) {
    for (const int last : clip.blocks) bench.play(last, static_cast<int>(o.play), o.seconds);
    if (as_clip) bench.check("");  // still right after all the pauses
    return bench.result();
  }
  if (o.wall || bench.with_dsp()) return bench.time_calls(o.seconds), bench.result();
  if (o.tune) bench.tune();
  if (o.seconds > 0) bench.time_frames(o.seconds);
  for (const int last : clip.blocks) {
    if (o.kernels) bench.time_kernels(last);
    if (o.sustained > 0) bench.sustained(last, o.sustained, o.period);
  }
  if (o.statistics || !o.code.empty()) bench.statistics(o.code);
  std::printf("{%s}\n", temperatures().c_str());
  return bench.result();
}

}  // namespace

int main(int argc, char** argv) {
  try {
    return run(Options(argc, argv));
  } catch (const std::exception& e) {
    std::fprintf(stderr, "%s\n", e.what());
    return 1;
  }
}
