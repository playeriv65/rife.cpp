#include "media.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <map>
#include <sstream>

#include "action.h"
#ifdef _WIN32
#include <windows.h>
#elif defined(__APPLE__)
#include <mach-o/dyld.h>
#endif

namespace fs = std::filesystem;

namespace {

#ifdef _WIN32
const char* const kProgramStart = "";
const char* const kProgramEnd = ".exe";
constexpr wchar_t kPathSeparator = L';';
#define ENVIRONMENT(name) _wgetenv(L##name)
#else
#ifdef __ANDROID__  // it unpacks and starts only what is named like a library
const char* const kProgramStart = "lib";
const char* const kProgramEnd = ".so";
#else
const char* const kProgramStart = "";
const char* const kProgramEnd = "";
#endif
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

// 35400/50000 in steps of 1 / `steps`
std::string in_steps(const std::string& ratio, double steps) {
  const size_t slash = ratio.find('/');
  const double under = slash == std::string::npos ? 1 : std::atof(ratio.c_str() + slash + 1);
  return std::to_string(under > 0 ? std::llround(std::atof(ratio.c_str()) / under * steps) : 0);
}

// What the first picture says of its light: Video::hdr, hdr10_plus and dolby_vision. Most files have it in the pictures only
void look_at_light(const std::string& input, Video& v) {
  const Finished f =
      run({program("ffprobe"), "-v", "error", "-of", "flat", "-select_streams", "V:0", "-read_intervals", "%+#1", "-show_entries", "frame_side_data", input});
  std::map<std::string, std::string> last;  // by the last part of the name, which these have for themselves
  bool dolby_vision = false;
  for (const auto& [key, value] : fields(f.out)) {
    last[key.substr(key.rfind('.') + 1)] = value;
    if (value.find("SMPTE2094-40") != std::string::npos) v.hdr10_plus = true;
    if (value.rfind("Dolby Vision", 0) == 0) dolby_vision = true;
  }
  if (dolby_vision && v.dolby_vision == DolbyVision::kNone) {  // the container does not say it. The profile goes by the rule of ffmpeg, dovi_rpu.c
    const bool alone = text(last, "vdr_rpu_profile") == "0" && text(last, "bl_video_full_range_flag") == "1";
    v.dolby_vision = alone ? DolbyVision::kAlone : DolbyVision::kBeside;
  }
  if (v.transfer != "smpte2084" && v.transfer != "arib-std-b67") return;
  if (last.count("red_x") || last.count("max_luminance")) {  // 0 for the other one is "not known"
    const auto point = [&](const std::string& name) { return '(' + in_steps(last[name + "_x"], 50000) + ',' + in_steps(last[name + "_y"], 50000) + ')'; };
    v.hdr = {"-mastering_display", 'G' + point("green") + 'B' + point("blue") + 'R' + point("red") + "WP" + point("white_point") + "L(" +
                                       in_steps(last["max_luminance"], 10000) + ',' + in_steps(last["min_luminance"], 10000) + ')'};
  }
  if (last.count("max_content")) v.hdr.insert(v.hdr.end(), {"-content_light", last["max_content"] + ',' + last["max_average"]});
}

}  // namespace

std::string own_program() {
#ifdef _WIN32
  std::wstring file(32768, 0);
  file.resize(GetModuleFileNameW(nullptr, file.data(), static_cast<DWORD>(file.size())));
  return fs::path(file).u8string();
#elif defined(__APPLE__)
  std::string file(4096, '\0');
  uint32_t size = static_cast<uint32_t>(file.size());
  if (_NSGetExecutablePath(file.data(), &size)) return "";
  std::error_code none;
  return fs::canonical(file.c_str(), none).string();
#else
  std::error_code none;
  return fs::read_symlink("/proc/self/exe", none).string();
#endif
}

std::string own_folder() { return fs::u8path(own_program()).parent_path().u8string(); }

std::string program(const char* name) {
  const std::string file = kProgramStart + std::string(name) + kProgramEnd;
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
      "color_primaries,chroma_location,sample_aspect_ratio,channels";
  const std::string entries =
      "stream=" + stream +
      ":stream_disposition=attached_pic:stream_tags=alpha_mode:stream_side_data=rotation,dv_profile,dv_bl_signal_compatibility_id:format=duration,size"
      ":pixel_format";  // whole: `component` alone also means that of frames, and ffprobe would decode the film
  const Finished f = run({program("ffprobe"), "-v", "error", "-of", "flat", "-show_entries", entries, input});
  const std::map<std::string, std::string> all = fields(f.out);
  Video v{};
  std::string at;
  for (int i = 0; all.count("streams.stream." + std::to_string(i) + ".codec_type"); ++i) {
    const std::string s = "streams.stream." + std::to_string(i) + '.', type = text(all, s + "codec_type");
    if (type == "audio") v.sound.push_back(text(all, s + "codec_name")), v.channels.push_back(static_cast<int>(number(all, s + "channels")));
    if (type == "subtitle") v.subtitles.push_back(text(all, s + "codec_name"));
    for (int k = 0; k < 8; ++k) {
      const std::string side = s + "side_data_list.side_data." + std::to_string(k) + '.';
      const int profile = static_cast<int>(number(all, side + "dv_profile"));
      if (!profile) continue;
      // Profiles 10 and 20 can be compatible. For the ones before, 0 can also mean that the record is an old one, which does not say it
      const bool alone = profile == 5 || (profile >= 10 && !number(all, side + "dv_bl_signal_compatibility_id"));
      v.dolby_vision = alone ? DolbyVision::kAlone : DolbyVision::kBeside;
    }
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
  for (int i = 0; all.count("pixel_formats.pixel_format." + std::to_string(i) + ".name"); ++i) {
    const std::string s = "pixel_formats.pixel_format." + std::to_string(i) + '.';
    if (text(all, s + "name") != format) continue;
    const bool gray = !all.count(s + "components.component.2.bit_depth");
    v.subsample_x = gray || number(all, s + "log2_chroma_w") > 0;
    v.subsample_y = gray || (v.subsample_x && number(all, s + "log2_chroma_h") > 0);
    v.depth = static_cast<int>(number(all, s + "components.component.0.bit_depth"));
    v.alpha = number(all, s + "flags.alpha") != 0;
    v.converted = gray || number(all, s + "flags.rgb") != 0;
  }
  if (number(all, at + "tags.alpha_mode")) v.alpha = true;  // WebM: a stream of its own beside the picture
  v.bits = v.depth <= 8 ? 8 : v.depth <= 10 ? 10 : v.depth <= 12 ? 12 : 16;
  if (!parse(text(all, at + "avg_frame_rate"), v.fps) || !v.width || !v.height) throw Error("input_unreadable", input + " has no frame rate or no size");
  v.grid = v.fps;
  parse(text(all, at + "r_frame_rate"), v.grid);
  if (std::abs(v.fps.value() / v.grid.value() - 1) < 5e-4) v.fps = v.grid;  // 23.976 and 24 are further apart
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
  if (v.converted) v.matrix = v.primaries == "bt2020" ? "bt2020nc" : "bt709", v.range = "tv";
  if (v.transfer == "smpte2084" || v.transfer == "arib-std-b67" || (v.transfer.empty() && v.depth > 8)) look_at_light(input, v);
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
  std::string scale = "scale=" + std::to_string(v.width) + ':' + std::to_string(v.height) + ":flags=bicubic";
  if (v.range == "pc") scale += ":out_range=pc";  // before version 7 ffmpeg changes yuvj420p to the usual range unasked
  if (v.converted) scale += std::string(":out_range=tv:out_color_matrix=") + (v.matrix == "bt709" ? "bt709" : "bt2020");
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
          scale + ",setsar=1,format=" + v.pixels() + ",showinfo=checksum=0",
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

namespace {

// The known ones, the preferred one of every codec first
const std::vector<Encoder>& encoders() {
  static const std::vector<Encoder> all = {
      {"h264", "h264_nvenc"},      {"h264", "h264_amf"},  {"h264", "h264_qsv"},      {"h264", "h264_videotoolbox"},
      {"h264", "h264_mediacodec"}, {"h264", "libx264"},   {"h264", "h264_mf"},       {"h264", "libopenh264"},
      {"hevc", "hevc_nvenc"},      {"hevc", "hevc_amf"},  {"hevc", "hevc_qsv"},      {"hevc", "hevc_videotoolbox"},
      {"hevc", "hevc_mediacodec"}, {"hevc", "libx265"},   {"hevc", "hevc_mf"},       {"av1", "av1_nvenc"},
      {"av1", "av1_amf"},          {"av1", "av1_qsv"},    {"av1", "av1_mediacodec"}, {"av1", "libsvtav1"},
      {"av1", "libaom-av1"},       {"vp9", "libvpx-vp9"}, {"prores", "prores_ks"},
  };
  return all;
}

}  // namespace

std::vector<std::string> Encoder::options(const Video& video, bool compared) const {
  const auto ends = [&](const char* s) { return name.size() > std::strlen(s) && name.compare(name.size() - std::strlen(s), std::string::npos, s) == 0; };
  std::vector<std::string> o = {"-c:v", name};
  const auto add = [&](std::vector<std::string> more) { o.insert(o.end(), more.begin(), more.end()); };
  if (name == "prores_ks")
    add({"-profile:v", "hq"});
  else if (name == "libx264")
    compared ? add({"-preset", "veryfast", "-crf", "5"}) : add({"-preset", "medium", "-crf", "16"});
  else if (name == "libx265")
    add({"-preset", "fast", "-crf", compared ? "8" : "17", "-x265-params", "log-level=error"});
  else if (name == "libsvtav1")
    add({"-preset", "8", "-crf", compared ? "8" : "20"});
  else if (name == "libaom-av1")
    add({"-cpu-used", "6", "-row-mt", "1", "-b:v", "0", "-crf", compared ? "8" : "20"});
  else if (name == "libvpx-vp9")
    add({"-row-mt", "1", "-b:v", "0", "-crf", compared ? "8" : "20"});
  else if (ends("_nvenc"))
    add({"-preset", "p5", "-rc", "vbr", "-b:v", "0", "-cq", compared ? "12" : "19"});
  else if (ends("_amf"))
    add({"-quality", "quality", "-rc", "cqp", "-qp_i", compared ? "12" : "18", "-qp_p", compared ? "12" : "18"});
  else if (ends("_qsv"))
    add({"-global_quality", compared ? "12" : "18"});
  else if (ends("_videotoolbox"))
    add({"-q:v", compared ? "90" : "75"});
  else  // knows bit rates only
    add({"-b:v", std::to_string(std::llround(video.width * video.height * std::min(video.fps.value(), 60.) * (compared ? 0.48 : 0.16)))});
  if (compared) add({"-g", "30"});
  if (codec == "hevc") add({"-tag:v", "hvc1"});  // Apple's players want it; ignored in Matroska
  return o;
}

namespace {

bool works(const Encoder& e, const std::string& pixels, int width, int height) {
  Video v{};
  v.width = width, v.height = height, v.fps = {30, 1};
  std::vector<std::string> c = {
      program("ffmpeg"), "-v",  "warning", "-f", "lavfi", "-i", "color=gray:s=" + std::to_string(width) + 'x' + std::to_string(height) + ":r=30:d=0.1",
      "-pix_fmt",        pixels};
  const std::vector<std::string> o = e.options(v);
  c.insert(c.end(), o.begin(), o.end());
  c.insert(c.end(), {"-f", "null", "-"});
  const Finished f = run(c);
  // ffmpeg would silently take another pixel format
  return f.status == 0 && f.err.find("ncompatible pixel format") == std::string::npos;
}

// Versions before 9.0 do not know these options, and none takes values out of range
bool takes(const std::vector<std::string>& hdr) {
  std::vector<std::string> c = {program("ffmpeg"), "-v", "error"};
  c.insert(c.end(), hdr.begin(), hdr.end());
  c.insert(c.end(), {"-f", "lavfi", "-i", "color=s=16x16:d=0.04", "-f", "null", "-"});
  return run(c).status == 0;
}

}  // namespace

std::string end_of(const std::string& file) {
  std::string end = path_of(file).extension().u8string();
  std::transform(end.begin(), end.end(), end.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return end;
}

Choice choose_encoder(const Video& video, bool editing, const std::string& end, bool may_become_mov) {
  const std::string listed = run({program("ffmpeg"), "-hide_banner", "-encoders"}).out;
  std::vector<Encoder> here;
  for (const Encoder& e : encoders())
    if (listed.find(' ' + e.name + ' ') != std::string::npos) here.push_back(e);
  Choice found{};
  found.hdr = !video.hdr.empty() && takes(video.hdr);
  const auto find = [&](const std::vector<std::string>& codecs, const std::vector<std::string>& formats) {
    for (const std::string& c : codecs)
      for (const std::string& pixels : formats)
        for (const Encoder& e : here)
          if (e.codec == c && works(e, pixels, video.width, video.height)) {
            found.encoder = e, found.pixels = pixels;
            return true;
          }
    return false;
  };
  const auto prores = [&] { return (may_become_mov || end == ".mov" || end == ".mkv") && find({"prores"}, {"yuv422p10le"}); };

  const char* const kEditing[] = {"prores", "dnxhd", "cfhd", "v210", "v410", "r210"};
  if (editing || std::find(std::begin(kEditing), std::end(kEditing), video.codec) != std::end(kEditing)) {
    if (prores()) return found;
    if (editing) throw Error("no_encoder", "this ffmpeg has no working encoder for ProRes", kNotRun);
  }
  std::vector<std::string> codecs = {video.codec, "h264", "hevc", "av1", "vp9"};
  if (end == ".mov") codecs.erase(std::remove_if(codecs.begin(), codecs.end(), [](const std::string& c) { return c == "av1" || c == "vp9"; }), codecs.end());
  if (video.bits > 8) {
    // In every sampling first what libraries take, then hardware
    std::vector<std::string> formats = {"p010le", "yuv420p10le"};
    if (!video.subsample_x) formats.insert(formats.begin(), {"yuv444p10le", "yuv444p10msble", "yuv444p16le"});
    if (video.subsample_x && !video.subsample_y) formats.insert(formats.begin(), {"yuv422p10le", "p210le", "y210le"});
    if (find(codecs, formats) || prores()) return found;
  } else if (find(codecs, {video.pixels(), "yuv420p"})) {
    return found;
  }
  if (find(codecs, {"yuv420p"})) return found;
  throw Error("no_encoder", "this ffmpeg has no working encoder for " + video.codec, kNotRun);
}

bool holds_subtitles(const Video& video, const std::string& end) {
  return end == ".mkv" || std::all_of(video.subtitles.begin(), video.subtitles.end(), [](const std::string& codec) { return codec == "mov_text"; });
}

std::vector<std::string> not_kept(const Video& video, const Choice& choice, const std::string& end) {
  const auto has = [&](const char* s) { return choice.pixels.find(s) != std::string::npos; };
  const bool half = has("420") || has("p010"), rows = half || has("422") || has("210");
  std::vector<std::string> lost;
  if (video.alpha) lost.emplace_back("alpha");
  if (!video.subsample_x && rows) lost.emplace_back("4:4:4");
  if (video.subsample_x && !video.subsample_y && half) lost.emplace_back("4:2:2");
  if (video.depth > (has("10") ? 10 : has("16") ? 16 : 8)) lost.push_back(std::to_string(video.depth) + " bit");
  if (!video.hdr.empty() && !choice.hdr) lost.emplace_back("HDR metadata");
  if (video.hdr10_plus) lost.emplace_back("HDR10+");
  if (video.dolby_vision != DolbyVision::kNone) lost.emplace_back("Dolby Vision");
  if (!holds_subtitles(video, end)) lost.emplace_back("subtitles");
  return lost;
}

// ------------------------------------------------------------------------------------------------------------ writing

namespace {

std::string part_of(const std::string& output) {
  const fs::path p = path_of(output);
  return (p.parent_path() / path_of(p.stem().u8string() + ".part" + p.extension().u8string())).u8string();
}

std::vector<std::string> write_command(std::vector<std::string> arguments, const std::string& part) {
  arguments.insert(arguments.begin(), {program("ffmpeg"), "-hide_banner", "-nostats", "-loglevel", "error", "-y"});
  arguments.push_back(part);
  return arguments;
}

}  // namespace

Sink::Sink(std::vector<std::string> arguments, const std::string& output)
    : output_(output), part_(part_of(output)), ffmpeg_(write_command(std::move(arguments), part_), Process::kPipe, Process::kClosed, Process::kPipe) {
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

void Sink::finish() {
  ffmpeg_.close_input();
  if (ffmpeg_.wait() || cancelled()) fail();
  errors_thread_.join();
  std::error_code wrong;
  fs::rename(path_of(part_), path_of(output_), wrong);
  if (wrong) throw Error("output_unwritable", "cannot write " + output_ + ": " + wrong.message());
  finished_ = true;
}
