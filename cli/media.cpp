#include "media.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <map>
#include <numeric>
#include <sstream>

#include "action.h"
#ifdef _WIN32
#include <windows.h>
#endif

namespace fs = std::filesystem;

namespace {

#ifdef _WIN32
const char* const kProgramEnd = ".exe";
constexpr wchar_t kPathSeparator = L';';
#define ENVIRONMENT(name) _wgetenv(L##name)
#else
const char* const kProgramEnd = "";
constexpr char kPathSeparator = ':';
#define ENVIRONMENT(name) std::getenv(name)
#endif

fs::path path_of(const std::string& utf8) { return fs::u8path(utf8); }

// "a.b=c" lines of ffprobe -of flat
std::map<std::string, std::string> fields(const std::string& text) {
  std::map<std::string, std::string> all;
  for (size_t at = 0; at < text.size();) {
    const size_t end = std::min(text.find('\n', at), text.size()), equals = text.find('=', at);
    if (equals < end) {
      std::string value = text.substr(equals + 1, end - equals - 1);
      while (!value.empty() && (value.back() == '\r' || value.back() == '"')) value.pop_back();
      if (!value.empty() && value.front() == '"') value.erase(0, 1);
      if (value != "N/A" && value != "unknown" && value != "unspecified") all[text.substr(at, equals - at)] = value;
    }
    at = end + 1;
  }
  return all;
}

double number(const std::map<std::string, std::string>& f, const std::string& key) {
  const auto it = f.find(key);
  return it == f.end() ? 0 : std::atof(it->second.c_str());
}

std::string text(const std::map<std::string, std::string>& f, const std::string& key) {
  const auto it = f.find(key);
  return it == f.end() ? "" : it->second;
}

std::string last_lines(const std::string& s) {
  const size_t n = s.find_last_not_of("\r\n ");
  if (n == std::string::npos) return "no message";
  const std::string t = s.substr(0, n + 1);
  return t.size() < 600 ? t : t.substr(t.size() - 600);
}

void drain(Process& p, std::string& errors) {
  for (std::string line; p.read_line(line);) {
    errors += line + '\n';
    if (errors.size() > 1 << 14) errors.erase(0, 1 << 13);
  }
}

}  // namespace

std::string own_folder() {
#ifdef _WIN32
  std::wstring file(32768, 0);
  file.resize(GetModuleFileNameW(nullptr, file.data(), static_cast<DWORD>(file.size())));
  return fs::path(file).parent_path().u8string();
#else
  std::error_code none;
  return fs::read_symlink("/proc/self/exe", none).parent_path().string();
#endif
}

std::string program(const char* name) {
  const std::string file = std::string(name) + kProgramEnd;
  std::vector<fs::path> folders;
  if (const auto* given = ENVIRONMENT("RIFE_FFMPEG")) folders.push_back(fs::path(given).parent_path());
  folders.push_back(path_of(own_folder()));
  if (const auto* list = ENVIRONMENT("PATH")) {
    std::basic_istringstream<fs::path::value_type> path(list);
    for (fs::path::string_type folder; std::getline(path, folder, kPathSeparator);) folders.emplace_back(folder);
  }
  std::error_code none;
  for (const fs::path& f : folders)
    if (fs::is_regular_file(f / file, none)) return (f / file).u8string();
  throw Error("ffmpeg_missing", std::string("there is no ") + name + "; install FFmpeg, put it beside this program or name it in RIFE_FFMPEG", kNotRun);
}

bool parse(const std::string& s, Fraction& f) {
  char* end = nullptr;
  const double a = std::strtod(s.c_str(), &end);
  double b = 1;
  if (end == s.c_str()) return false;
  if (*end == '/') {
    const char* const from = end + 1;
    b = std::strtod(from, &end);
    if (end == from) return false;
  }
  if (*end || !(a > 0) || !(b > 0) || a > 1e9 || b > 1e9) return false;
  if (a == std::floor(a) && b == std::floor(b)) {
    f = {std::llround(a), std::llround(b)};
  } else {  // 59.94 means 60000/1001
    const double v = a / b, ntsc = v * 1.001;
    f = std::abs(ntsc - std::round(ntsc)) < 0.002 && std::abs(v - std::round(v)) > 1e-6 ? Fraction{std::llround(ntsc) * 1000, 1001}
                                                                                        : Fraction{std::llround(v * 1000), 1000};
  }
  const int64_t d = std::gcd(f.num, f.den);
  f.num /= d, f.den /= d;
  return f.num > 0;
}

std::string Video::pixels() const {
  const std::string s = subsample_y ? "yuv420p" : subsample_x ? "yuv422p" : "yuv444p";
  return bits == 8 ? s : s + std::to_string(bits) + "le";
}

void require_file(const std::string& input) {
  std::error_code none;
  if (!fs::is_regular_file(path_of(input), none)) throw Error("input_missing", input + " does not exist");
}

Video probe(const std::string& input) {
  require_file(input);
  const std::string stream =
      "codec_type,codec_name,width,height,pix_fmt,avg_frame_rate,r_frame_rate,time_base,duration,nb_frames,color_range,color_space,color_transfer,"
      "color_primaries,chroma_location,sample_aspect_ratio,bit_rate";
  const std::string entries = "stream=" + stream + ":stream_disposition=attached_pic:stream_side_data=rotation:format=duration,size";
  const Finished f = run({program("ffprobe"), "-v", "error", "-of", "flat", "-show_entries", entries, input});
  const std::map<std::string, std::string> all = fields(f.out);
  Video v{};
  std::string at;
  for (int i = 0; all.count("streams.stream." + std::to_string(i) + ".codec_type"); ++i) {
    const std::string s = "streams.stream." + std::to_string(i) + '.', type = text(all, s + "codec_type");
    if (type == "audio" && !v.sound) v.sound = true, v.sound_kbps = number(all, s + "bit_rate") / 1e3;
    if (type == "video" && at.empty() && !number(all, s + "disposition.attached_pic")) at = s;
  }
  if (f.status || at.empty()) throw Error("input_unreadable", input + " is not a video that ffmpeg reads: " + last_lines(f.err));

  v.codec = text(all, at + "codec_name");
  v.width = static_cast<int>(number(all, at + "width")), v.height = static_cast<int>(number(all, at + "height"));
  Fraction pixel{1, 1};
  std::string aspect = text(all, at + "sample_aspect_ratio");
  std::replace(aspect.begin(), aspect.end(), ':', '/');
  if (parse(aspect, pixel)) v.width = static_cast<int>(std::lround(v.width * pixel.value() / 2) * 2);
  for (int i = 0; i < 8; ++i) {
    const int turned = static_cast<int>(number(all, at + "side_data_list.side_data." + std::to_string(i) + ".rotation"));
    if (turned % 180) std::swap(v.width, v.height);
  }
  const std::string format = text(all, at + "pix_fmt");
  const auto in = [&](const char* s) { return format.find(s) != std::string::npos; };
  const bool half = in("420") || in("nv12") || in("nv21") || in("p010") || in("p016"), rows = half || in("422") || in("yuyv") || in("p210");
  v.subsample_x = rows, v.subsample_y = half;
  v.bits = in("p16") || in("p016") || in("p14") ? 16 : in("p12") ? 12 : in("p10") || in("p9") || in("p010") || in("p210") ? 10 : 8;
  if (!parse(text(all, at + "avg_frame_rate"), v.fps) || !v.width || !v.height) throw Error("input_unreadable", input + " has no frame rate or no size");
  v.grid = v.fps;
  parse(text(all, at + "r_frame_rate"), v.grid);
  if (std::abs(v.fps.value() / v.grid.value() - 1) < 1e-3) v.fps = v.grid;
  Fraction tick{1, 1000};
  parse(text(all, at + "time_base"), tick);
  v.tick = tick.value();
  v.duration_s = number(all, at + "duration");
  if (v.duration_s <= 0) v.duration_s = number(all, "format.duration");
  v.size_mb = number(all, "format.size") / 1e6;
  v.frames = static_cast<int64_t>(number(all, at + "nb_frames"));
  if (v.frames <= 0) v.frames = std::llround(v.duration_s * v.fps.value());
  v.range = text(all, at + "color_range"), v.matrix = text(all, at + "color_space"), v.primaries = text(all, at + "color_primaries");
  v.transfer = text(all, at + "color_transfer"), v.chroma_location = text(all, at + "chroma_location");
  if (v.matrix == "gbr") v.matrix = "bt709", v.range = "tv";  // read as YUV 4:4:4
  return v;
}

// ------------------------------------------------------------------------------------------------------------ reading

namespace {

size_t frame_bytes(const Video& v) {
  const size_t half_w = (v.width + v.subsample_x) >> v.subsample_x, half_h = (v.height + v.subsample_y) >> v.subsample_y;
  return (static_cast<size_t>(v.width) * v.height + 2 * half_w * half_h) * (v.bits > 8 ? 2 : 1);
}

// showinfo writes the time of every frame to the errors, before the frame leaves ffmpeg
std::vector<std::string> read_command(const std::string& input, const Video& v) {
  return {program("ffmpeg"),
          "-hide_banner",
          "-nostats",
          "-loglevel",
          "info",
          "-i",
          input,
          "-map",
          "0:V:0",
          "-vf",
          "scale=" + std::to_string(v.width) + ':' + std::to_string(v.height) + ":flags=bicubic,setsar=1,format=" + v.pixels() + ",showinfo=checksum=0",
          "-fps_mode",
          "passthrough",
          "-f",
          "rawvideo",
          "-"};
}

constexpr size_t kAhead = 4;  // frames

}  // namespace

Source::Source(const std::string& input, const Video& video)
    : video_(video), ffmpeg_(read_command(input, video), Process::kClosed, Process::kPipe, Process::kPipe) {
  times_thread_ = std::thread([this] {
    for (std::string line; ffmpeg_.read_line(line);) {
      const size_t at = line.find(" pts_time:");
      const std::lock_guard<std::mutex> lock(mutex_);
      if (line.find("showinfo") != std::string::npos) {
        if (at == std::string::npos) continue;
        times_.push_back(std::atof(line.c_str() + at + 10));
      } else if (line.find("rror") != std::string::npos || line.find("nvalid") != std::string::npos) {
        errors_ += line + '\n';
      }
      change_.notify_all();
    }
    const std::lock_guard<std::mutex> lock(mutex_);
    no_more_times_ = true;
    change_.notify_all();
  });
  frames_thread_ = std::thread([this] { read(); });
}

Source::~Source() {
  {
    const std::lock_guard<std::mutex> lock(mutex_);
    closing_ = true;
  }
  change_.notify_all();
  ffmpeg_.stop();
  frames_thread_.join();
  times_thread_.join();
}

void Source::read() {
  const size_t bytes = frame_bytes(video_);
  const double grid = video_.grid.value();
  double first = 0;
  for (uint64_t n = 0;; ++n) {
    auto p = std::make_shared<Picture>();
    p->number = n;
    p->data.resize(bytes);
    const bool whole = ffmpeg_.read(p->data.data(), bytes) == bytes;
    std::unique_lock<std::mutex> lock(mutex_);
    if (whole) change_.wait(lock, [&] { return !times_.empty() || no_more_times_ || closing_; });
    if (!whole || closing_ || times_.empty()) break;
    p->time = times_.front();
    times_.pop_front();
    // Containers round the times, Matroska to milliseconds: back to the exact ones where the frames follow a rate
    if (!n) first = p->time;
    const double exact = first + std::round((p->time - first) * grid) / grid;
    if (std::abs(exact - p->time) <= video_.tick) p->time = exact;
    change_.wait(lock, [&] { return ready_.size() < kAhead || closing_; });
    if (closing_) break;
    ready_.push_back(std::move(p));
    change_.notify_all();
  }
  const std::lock_guard<std::mutex> lock(mutex_);
  ended_ = true;
  change_.notify_all();
}

std::shared_ptr<const Picture> Source::next() {
  std::unique_lock<std::mutex> lock(mutex_);
  change_.wait(lock, [&] { return !ready_.empty() || ended_; });
  if (ready_.empty()) {
    lock.unlock();
    const int status = ffmpeg_.wait();
    if (status && !cancelled()) throw Error("ffmpeg_failed", "reading the video failed: " + last_lines(errors_));
    return nullptr;
  }
  std::shared_ptr<const Picture> p = std::move(ready_.front());
  ready_.pop_front();
  change_.notify_all();
  return p;
}

// ------------------------------------------------------------------------------------------------------------ encoders

const std::vector<Encoder>& encoders() {
  static const std::vector<Encoder> all = {
      {"h264", "h264_nvenc", true},
      {"h264", "h264_amf", true},
      {"h264", "h264_qsv", true},
      {"h264", "h264_videotoolbox", true},
      {"h264", "libx264", false},
      {"h264", "h264_mf", true},
      {"h264", "libopenh264", false},
      {"hevc", "hevc_nvenc", true},
      {"hevc", "hevc_amf", true},
      {"hevc", "hevc_qsv", true},
      {"hevc", "hevc_videotoolbox", true},
      {"hevc", "libx265", false},
      {"hevc", "hevc_mf", true},
      {"av1", "av1_nvenc", true},
      {"av1", "av1_amf", true},
      {"av1", "av1_qsv", true},
      {"av1", "libsvtav1", false},
      {"av1", "libaom-av1", false},
      {"vp9", "libvpx-vp9", false},
  };
  return all;
}

std::vector<std::string> Encoder::options(const std::string& quality, const Video& video) const {
  const int step = quality == "high" ? 0 : quality == "medium" ? 1 : 2;
  const auto pick = [&](int high, int medium, int low) { return std::to_string(step == 0 ? high : step == 1 ? medium : low); };
  const auto ends = [&](const char* s) { return name.size() > std::strlen(s) && name.compare(name.size() - std::strlen(s), std::string::npos, s) == 0; };
  std::vector<std::string> o = {"-c:v", name};
  const auto add = [&](std::vector<std::string> more) { o.insert(o.end(), more.begin(), more.end()); };
  if (name == "libx264")
    add({"-preset", "medium", "-crf", pick(16, 21, 27)});
  else if (name == "libx265")
    add({"-preset", "fast", "-crf", pick(17, 23, 29), "-x265-params", "log-level=error"});
  else if (name == "libsvtav1")
    add({"-preset", "8", "-crf", pick(20, 30, 42)});
  else if (name == "libaom-av1")
    add({"-cpu-used", "6", "-row-mt", "1", "-b:v", "0", "-crf", pick(20, 30, 42)});
  else if (name == "libvpx-vp9")
    add({"-row-mt", "1", "-b:v", "0", "-crf", pick(20, 31, 42)});
  else if (ends("_nvenc"))
    add({"-preset", "p5", "-rc", "vbr", "-b:v", "0", "-cq", pick(19, 26, 33)});
  else if (ends("_amf"))
    add({"-quality", "quality", "-rc", "cqp", "-qp_i", pick(18, 24, 30), "-qp_p", pick(18, 24, 30)});
  else if (ends("_qsv"))
    add({"-global_quality", pick(18, 25, 32)});
  else if (ends("_videotoolbox"))
    add({"-q:v", pick(75, 58, 40)});
  else  // knows bit rates only
    add({"-b:v", std::to_string(std::llround(video.width * video.height * std::min(video.fps.value(), 60.) * (step == 0 ? 0.16 : step == 1 ? 0.08 : 0.04)))});
  if (codec == "hevc") add({"-tag:v", "hvc1"});  // Apple's players want it; ignored in Matroska
  return o;
}

bool works(const Encoder& e, const std::string& pixels, int width, int height) {
  Video v{};
  v.width = width, v.height = height, v.fps = {30, 1};
  std::vector<std::string> c = {
      program("ffmpeg"), "-v",  "warning", "-f", "lavfi", "-i", "color=gray:s=" + std::to_string(width) + 'x' + std::to_string(height) + ":r=30:d=0.1",
      "-pix_fmt",        pixels};
  const std::vector<std::string> o = e.options("medium", v);
  c.insert(c.end(), o.begin(), o.end());
  c.insert(c.end(), {"-f", "null", "-"});
  const Finished f = run(c);
  // ffmpeg would silently take another pixel format
  return f.status == 0 && f.err.find("ncompatible pixel format") == std::string::npos;
}

Choice choose_encoder(const std::string& codec, const Video& video, bool other) {
  std::vector<std::string> codecs = {codec};
  if (other) codecs.insert(codecs.end(), {"h264", "hevc", "av1", "vp9"});
  std::vector<std::string> formats = {video.pixels()};
  if (video.bits > 8 && video.subsample_y) formats.insert(formats.begin(), "p010le");  // what hardware takes
  if (video.pixels() != "yuv420p") formats.emplace_back("yuv420p");
  for (const std::string& c : codecs)
    for (const std::string& pixels : formats)
      for (const Encoder& e : encoders())
        if (e.codec == c && works(e, pixels, video.width, video.height)) return {e, pixels};
  throw Error("no_encoder", "this ffmpeg has no working encoder for " + codec, kNotRun);
}

// ------------------------------------------------------------------------------------------------------------ writing

namespace {

std::string part_of(const std::string& output) {
  const fs::path p = path_of(output);
  return (p.parent_path() / path_of(p.stem().u8string() + ".part" + p.extension().u8string())).u8string();
}

std::vector<std::string> write_command(std::vector<std::string> arguments, const std::string& part, bool raw) {
  arguments.insert(arguments.begin(), {program("ffmpeg"), "-hide_banner", "-nostats", "-loglevel", "error", "-y"});
  if (!raw) arguments.insert(arguments.end(), {"-progress", "pipe:1"});
  arguments.push_back(part);
  return arguments;
}

}  // namespace

Sink::Sink(std::vector<std::string> arguments, const std::string& output, bool raw)
    : output_(output),
      part_(part_of(output)),
      ffmpeg_(write_command(std::move(arguments), part_, raw), raw ? Process::kPipe : Process::kClosed, raw ? Process::kClosed : Process::kPipe,
              Process::kPipe),
      raw_(raw) {
  errors_thread_ = std::thread([this] { drain(ffmpeg_, errors_); });
}

Sink::~Sink() {
  ffmpeg_.stop();
  if (errors_thread_.joinable()) errors_thread_.join();
  std::error_code none;
  if (!finished_) fs::remove(path_of(part_), none);
}

void Sink::fail() {
  ffmpeg_.wait();
  errors_thread_.join();
  const auto has = [&](const char* s) { return errors_.find(s) != std::string::npos; };
  const char* code = has("No space left") || has("not enough space")                ? "disk_full"
                     : has("Permission denied") || has("No such file or directory") ? "output_unwritable"
                                                                                    : "ffmpeg_failed";
  throw Error(code, "writing " + output_ + " failed: " + last_lines(errors_));
}

void Sink::write(const std::vector<uint8_t>& frame) {
  if (!ffmpeg_.write(frame.data(), frame.size())) fail();
}

bool Sink::position(double& seconds) {
  std::string line;
  for (char c = 0; ffmpeg_.read(&c, 1);) {
    if (c != '\n') {
      line += c;
      continue;
    }
    if (line.rfind("out_time_us=", 0) == 0) {
      seconds = std::atof(line.c_str() + 12) / 1e6;
      return true;
    }
    line.clear();
  }
  return false;
}

void Sink::finish() {
  ffmpeg_.close_input();
  for (double seconds = 0; !raw_ && position(seconds);) {
  }
  if (ffmpeg_.wait() || cancelled()) fail();
  errors_thread_.join();
  std::error_code wrong;
  fs::rename(path_of(part_), path_of(output_), wrong);
  if (wrong) throw Error("output_unwritable", "cannot write " + output_ + ": " + wrong.message());
  finished_ = true;
}
