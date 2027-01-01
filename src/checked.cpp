#include "checked.h"

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <map>
#include <mutex>
#include <optional>
#include <thread>

#include "core/cache.h"
#include "core/check.h"
#include "core/failure.h"
#include "core/files.h"
#ifdef _WIN32
#include <windows.h>
#else
#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>
#endif

namespace fs = std::filesystem;

namespace {

// The last part is what follows the last `at`
std::vector<std::string> split(const std::string& text, char at) {
  std::vector<std::string> all(1);
  for (const char c : text)
    if (c == at)
      all.emplace_back();
    else
      all.back() += c;
  return all;
}

// Lines that are only ever added, which survive a crash of the program and of the system. While a check runs its program holds a lock, which the system takes
// back from a program that ends, whatever ends it: a check without an end and without a lock has crashed
class Notes {
 public:
  Notes(const std::string& gpu_id, const std::string& cache) {
    if (const std::string folder = cache_folder(cache); !folder.empty()) path_ = folder + "/checks-" + gpu_id + ".txt";
    key_ = gpu_id + path_;
  }
  ~Notes() { close(); }
  Notes(const Notes&) = delete;
  Notes& operator=(const Notes&) = delete;

  std::vector<std::string> lines() const {
    const std::vector<char> text = read_file(fs::u8path(path_)).value_or(std::vector<char>());
    std::vector<std::string> all = split({text.begin(), text.end()}, '\n');
    all.pop_back();  // what is behind the last end of a line is being written
    const std::lock_guard<std::mutex> lock(mutex());
    const std::vector<std::string>& own = unwritten()[key_];
    all.insert(all.end(), own.begin(), own.end());
    return all;
  }

  // Waits for another check on this GPU, but not for one that hangs in the driver: false
  bool lock() {
    if (!open()) return true;
    constexpr std::chrono::milliseconds kStep(10);
    for (int i = 0; i < 2000; ++i) {
      if (try_lock()) return true;
      std::this_thread::sleep_for(kStep);
    }
    return false;
  }

  void add(const std::string& line) {
    if (write(line + '\n')) return;
    const std::lock_guard<std::mutex> lock(mutex());
    unwritten()[key_].push_back(line);  // no folder, or none to write to
  }

 private:
  static std::mutex& mutex() {
    static std::mutex m;
    return m;
  }
  static std::map<std::string, std::vector<std::string>>& unwritten() {
    static std::map<std::string, std::vector<std::string>> all;
    return all;
  }
#ifdef _WIN32
  bool open() {
    std::error_code ignored;
    fs::create_directories(fs::u8path(path_).parent_path(), ignored);
    file_ = CreateFileW(fs::u8path(path_).c_str(), FILE_APPEND_DATA | FILE_READ_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
                        OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    return file_ != INVALID_HANDLE_VALUE;
  }
  bool try_lock() {
    OVERLAPPED far_behind = {};  // what is locked nobody else may read
    far_behind.OffsetHigh = 1;
    return LockFileEx(file_, LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY, 0, 1, 0, &far_behind) || GetLastError() != ERROR_LOCK_VIOLATION;
  }
  bool write(const std::string& text) {
    DWORD n = 0;
    if (file_ == INVALID_HANDLE_VALUE || !WriteFile(file_, text.data(), static_cast<DWORD>(text.size()), &n, nullptr)) return false;
    FlushFileBuffers(file_);
    return true;
  }
  void close() {
    if (file_ != INVALID_HANDLE_VALUE) CloseHandle(file_);
  }
  HANDLE file_ = INVALID_HANDLE_VALUE;
#else
  bool open() {
    std::error_code ignored;
    fs::create_directories(fs::u8path(path_).parent_path(), ignored);
    file_ = ::open(path_.c_str(), O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
    return file_ >= 0;
  }
  bool try_lock() { return !flock(file_, LOCK_EX | LOCK_NB) || errno != EWOULDBLOCK; }
  bool write(const std::string& text) {
    if (file_ < 0 || ::write(file_, text.data(), text.size()) != static_cast<ssize_t>(text.size())) return false;
    fsync(file_);
    return true;
  }
  void close() {
    if (file_ >= 0) ::close(file_);
  }
  int file_ = -1;
#endif
  std::string path_, key_;
};

constexpr char kBegun[] = "begun", kStopped[] = "stopped", kRight[] = "right", kWrong[] = "wrong", kFailed[] = "failed", kUnfinished[] = "unfinished";
constexpr char kNotStarted[] = "not started", kLost[] = "lost";  // of a DSP: both may pass, another program may have it
constexpr int kLosses = 3;                                       // after so many it is not used any more
constexpr char kBeside[] = " + ";

// A line: driver, version of the library, weights, model, kernels, result, dB, detail
std::string line_of(const std::string& driver, const CheckNote& n) {
  std::string line;
  char db[16];
  std::snprintf(db, sizeof(db), "%.1f", n.db);
  for (const std::string& part : {driver, std::string(rife_version()), n.weights, n.model, n.kernels, n.result, std::string(db), n.detail})
    line += (line.empty() ? "" : "\t") + on_one_line(part);
  return line;
}

std::vector<CheckNote> read(const Notes& file, const std::string& driver) {
  std::vector<CheckNote> all;
  const std::string here = on_one_line(driver);
  for (const std::string& line : file.lines()) {
    std::vector<std::string> part = split(line, '\t');
    part.resize(8);
    if (part[0] == here && part[1] == rife_version()) all.push_back({part[3], part[4], part[5], std::strtod(part[6].c_str(), nullptr), part[7], part[2]});
  }
  return all;
}

// The present state of each check: a later line of the same weights and kernels takes the place of the one before, except of unfinished and lost ones
std::vector<CheckNote> settled(const std::vector<CheckNote>& lines) {
  std::vector<CheckNote> all;
  for (CheckNote n : lines) {
    const auto same = [&](const CheckNote& o) { return o.weights == n.weights && o.kernels == n.kernels; };
    if (n.result == kBegun) {
      n.result = kUnfinished;
      all.push_back(n);
      continue;
    }
    // it ends the one that began last
    if (const auto last = std::find_if(all.rbegin(), all.rend(), same); last != all.rend()) all.erase(std::next(last).base());
    if (n.result == kStopped) continue;
    all.erase(std::remove_if(all.begin(), all.end(), [&](const CheckNote& o) { return same(o) && o.result != kLost; }), all.end());
    all.push_back(n);
  }
  return all;
}

// A program that ends in the ordinary way while one of its threads computes the picture has not crashed
class Running {
 public:
  Running(Notes& file, const std::string& if_ended) : file_(&file) {
    static const int registered = std::atexit([] {
      const std::unique_lock<std::mutex> lock(mutex(), std::try_to_lock);
      if (!lock) return;
      for (const auto& [notes, line] : all()) notes->add(line);
    });
    (void)registered;
    const std::lock_guard<std::mutex> lock(mutex());
    all()[file_] = if_ended;
  }
  ~Running() {
    const std::lock_guard<std::mutex> lock(mutex());
    all().erase(file_);
  }
  Running(const Running&) = delete;
  Running& operator=(const Running&) = delete;

 private:
  static std::mutex& mutex() {
    static std::mutex& m = *new std::mutex;  // both stay while the process ends
    return m;
  }
  static std::map<Notes*, std::string>& all() {
    static std::map<Notes*, std::string>& running = *new std::map<Notes*, std::string>;
    return running;
  }
  Notes* const file_;
};

std::string weights_of(const Model& m) {
  uint64_t h = 14695981039346656037u;  // FNV-1a
  for (const int v : m.check) h = (h ^ static_cast<uint32_t>(v)) * 1099511628211u;
  for (const int v : m.check_levels) h = (h ^ static_cast<uint32_t>(v)) * 1099511628211u;
  char text[17];
  std::snprintf(text, sizeof(text), "%016llx", static_cast<unsigned long long>(h));
  return text;
}

// One check without an end may be that of a program that somebody has ended, or Android, which wants memory
constexpr int kTries = 2;
// With these kernels, for any model
int64_t crashes(const std::vector<CheckNote>& notes, const std::string& kernels) {
  return std::count_if(notes.begin(), notes.end(), [&](const CheckNote& n) { return n.kernels == kernels && n.result == kUnfinished; });
}
std::string first_without_crashes(const std::vector<CheckNote>& notes, const std::vector<std::string>& kinds) {
  const auto k = std::find_if(kinds.begin(), kinds.end(), [&](const std::string& kernels) { return crashes(notes, kernels) < kTries; });
  return k == kinds.end() ? kinds.back() : *k;
}

// The first of `kinds` that is right or can be tried. A crash counts for every model. tries: of each, but the last one always has kTries, as nothing follows it
struct Choice {
  std::string kernels;
  bool right;
};
std::optional<Choice> choose(const std::vector<CheckNote>& notes, const std::vector<std::string>& kinds, const std::string& weights, int tries) {
  for (const std::string& k : kinds) {
    if (std::count_if(notes.begin(), notes.end(), [&](const auto& n) { return n.kernels == k && n.result == kLost; }) >= kLosses) continue;
    const auto known = std::find_if(notes.begin(), notes.end(), [&](const auto& n) {
      return n.weights == weights && n.kernels == k && n.result != kUnfinished && n.result != kLost && n.result != kNotStarted;
    });
    if (known != notes.end() && known->result == kRight) return Choice{k, true};
    if (known == notes.end() && crashes(notes, k) < (k == kinds.back() ? kTries : tries)) return Choice{k, false};
  }
  return std::nullopt;
}

// The engine that computes a test picture now, for whoever shows how far it is
struct Shown {
  std::mutex mutex;
  const Engine* engine = nullptr;
  int level = 0;
};
Shown& shown() {
  static Shown& one = *new Shown;  // stays while the process ends
  return one;
}
class Showing {
 public:
  Showing(const Engine& engine, int level) : engine_(&engine) {
    const std::lock_guard<std::mutex> lock(shown().mutex);
    shown().engine = engine_, shown().level = level;
  }
  ~Showing() {
    const std::lock_guard<std::mutex> lock(shown().mutex);
    if (shown().engine == engine_) shown().engine = nullptr;
  }
  Showing(const Showing&) = delete;
  Showing& operator=(const Showing&) = delete;

 private:
  const Engine* const engine_;
};

void compute(const Model& original, const rife_options& given, CheckNote& note) {
  std::optional<Model> test;
  if (!original.check_levels.empty()) test = original.for_check();
  const Model& model = test ? *test : original;
  rife_options options = {};
  options.gpu = given.gpu, options.cache = given.cache, options.gpu_megahertz = given.gpu_megahertz;
  options.npu_wait = given.npu_wait;
  options.off = RIFE_ALL_PARTS & ~model.check_parts;
  const rife_video video = {Check::kWidth, Check::kHeight, 8, 1, 1, 0, 0, 0, 0};
  const std::vector<Level> levels = model.levels_for(video.width, video.height);
  const int best = static_cast<int>(levels.size()) - 1;
  std::unique_ptr<Engine> engine;
  try {
    engine = open_engine(model, options, video, note.kernels);
  } catch (const DspFailure& e) {
    note.result = kNotStarted, note.detail = e.what();
    return;
  }
  if (with_dsp(note.kernels) && !engine->with_dsp()) {  // it does not compute such models
    note.result = kStopped;
    return;
  }
  std::vector<uint8_t> pictures[3] = {Check::frame(0), Check::frame(1)};
  pictures[2].resize(pictures[0].size());
  rife_frame frames[2] = {};
  rife_output out = {};
  size_t at = 0;
  for (int p = 0; p < 3; ++p) {
    const int s = p ? 2 : 1;
    for (int n = 0; n < 2; ++n) frames[n].id = static_cast<uint64_t>(n), frames[n].plane[p] = &pictures[n][at], frames[n].stride[p] = Check::kWidth / s;
    out.plane[p] = &pictures[2][at], out.stride[p] = Check::kWidth / s;
    at += static_cast<size_t>(Check::kWidth / s) * (Check::kHeight / s);
  }
  note.result = kRight;
  note.db = 99;
  for (int level = best; level >= (test ? 0 : best); --level) {
    const Showing showing(*engine, level);
#ifdef RIFE_HEXAGON
    if (engine->with_dsp()) engine->prepare_check(level, Check::kTime);
#endif
    engine->interpolate(frames[0], frames[1], Check::kTime, level, 0, out, nullptr);
    const size_t offset = level == best ? 0 : static_cast<size_t>(level) * model.check.size();
    note.db = std::min(note.db, Check::psnr(pictures[2], level == best ? model.check : model.check_levels, offset));
    if (note.db >= Check::kRight) continue;
    note.result = kWrong;
    if (level != best)
      note.detail = "wrong with " + std::to_string(levels[level].block + 1) + " blocks";
    else if (!model.check_stages.empty())
      note.detail = Check::compare(levels[best].block + 1, model.rgb, engine->stages(best, frames[0].id), model.check_stages);
    break;
  }
}

[[noreturn]] void refuse(const Engine::Gpu& gpu, const std::vector<CheckNote>& notes, const std::string& weights) {
  std::string why;
  for (const CheckNote& n : notes) {
    if (n.weights != weights && n.result != kUnfinished) continue;
    why += (why.empty() ? "" : "; ") + n.kernels + ": ";
    if (n.result == kUnfinished)
      why += "the program ended meanwhile";
    else if (n.result == kFailed || n.result == kLost || n.result == kNotStarted)
      why += n.detail;
    else
      why += std::to_string(std::lround(n.db)) + " dB instead of " + std::to_string(std::lround(Check::kRight)) + " and more" +
             (n.detail.empty() ? "" : ", " + n.detail);
  }
  throw Failure(RIFE_WRONG_PICTURE, gpu.name + " (" + gpu.driver + ") computes wrong pictures; another version of its driver may help. " + why);
}

}  // namespace

bool with_dsp(const std::string& kernels) { return kernels.find(kBeside) != std::string::npos; }
std::string without_dsp(const std::string& kernels) { return kernels.substr(0, kernels.find(kBeside)); }

void note_dsp_failure(const Model& model, const rife_options& options, const Engine::Gpu& gpu, const std::string& kernels, bool started,
                      const std::string& why) {
  Notes file(gpu.id, options.cache ? options.cache : "");
  file.lock();
  CheckNote note = {model.name + " " + model.date, kernels, kBegun, 0, "", weights_of(model)};
  file.add(line_of(gpu.driver, note));
  note.result = started ? kLost : kNotStarted, note.detail = why;
  file.add(line_of(gpu.driver, note));
}

std::string checked_kernels(const Model& model, const rife_options& options, const Engine::Gpu& gpu, bool dsp) {
  Notes file(gpu.id, options.cache ? options.cache : "");
  const auto notes = [&] { return settled(read(file, gpu.driver)); };
  std::vector<std::string> kinds = gpu.kernels;
  if (model.check.empty()) return first_without_crashes(notes(), kinds);  // nothing to compare with
  if (dsp && !gpu.dsp.empty()) kinds.insert(kinds.begin(), kinds.front() + kBeside + gpu.dsp + (use_semaphore(options.npu_wait) ? " semaphore" : ""));
  const std::string weights = weights_of(model);
  if (const auto known = choose(notes(), kinds, weights, kTries); known && known->right) return known->kernels;
  const int tries = file.lock() ? kTries : 1;  // another program hangs: what it has begun is left out this time
  for (;;) {
    const std::vector<CheckNote> all = notes();
    const std::optional<Choice> next = choose(all, kinds, weights, tries);
    if (!next) refuse(gpu, all, weights);
    if (next->right) return next->kernels;
    CheckNote note = {model.name + " " + model.date, next->kernels, kBegun, 0, "", weights};
    const auto stopped = [&](CheckNote n) {
      n.result = kStopped;
      return line_of(gpu.driver, n);
    };
    file.add(line_of(gpu.driver, note));
    try {
      const Running running(file, stopped(note));
      compute(model, options, note);
    } catch (const std::exception& e) {
      if (const auto* failure = dynamic_cast<const Failure*>(&e); failure && failure->code == RIFE_BAD_ARGUMENT) {
        file.add(stopped(note));
        throw;
      }
      if (note.kernels == kinds.back()) {  // no kind runs: that may be for want of memory, and pass
        file.add(stopped(note));
        for (const CheckNote& n : all)
          if (n.weights == weights && n.result == kFailed) file.add(stopped(n));
        throw;
      }
      note.result = dynamic_cast<const DspFailure*>(&e) ? kLost : kFailed, note.detail = e.what();
    }
    file.add(line_of(gpu.driver, note));
    if (with_dsp(note.kernels) && note.result != kRight) kinds.erase(kinds.begin());  // now the GPU alone, whatever a next try may give
  }
}

std::unique_ptr<Engine> open_engine(const Model& model, const rife_options& options, const rife_video& video, const std::string& kernels, const Cuts& cuts) {
#ifndef RIFE_CUDA
  if (options.gpu == RIFE_PROCESSOR) return open_cpu(model, options, video);
#endif
  return Engine::open(model, options, video, without_dsp(kernels), with_dsp(kernels), cuts);
}

Engine::Kernels kernels_of_check() {
  const std::lock_guard<std::mutex> lock(shown().mutex);
  return shown().engine ? shown().engine->kernels(shown().level) : Engine::Kernels{0, 0};
}

std::vector<CheckNote> notes_of(const std::string& gpu_id, const std::string& driver, const std::string& cache) {
  return settled(read(Notes(gpu_id, cache), driver));
}

std::string why_slower(const Engine::Gpu& gpu, const std::string& kernels, const char* cache) {
  const std::string& first = gpu.kernels.front();
  if (kernels == first) return "";
  const std::vector<CheckNote> notes = notes_of(gpu.id, gpu.driver, cache ? cache : "");
  const auto last =
      std::find_if(notes.rbegin(), notes.rend(), [&](const CheckNote& n) { return n.kernels == first && (n.result == kWrong || n.result == kFailed); });
  const std::string why = crashes(notes, first) >= kTries ? "two programs ended while they checked those"
                          : last == notes.rend()          ? ""
                          : last->result == kWrong        ? "those compute a wrong picture"
                                                          : last->detail;
  if (why.empty()) return "another program checks those now";
  return why + ". That is forgotten with another driver, or when checks-" + gpu.id + ".txt in the folder of the cache is deleted";
}

std::string usable_kernels(const Engine::Gpu& gpu) { return first_without_crashes(notes_of(gpu.id, gpu.driver, ""), gpu.kernels); }
