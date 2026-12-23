#include <algorithm>
#include <cmath>
#include <filesystem>
#include <future>
#include <regex>

#include "../src/core/parts.h"
#include "../src/core/quality.h"
#include "action.h"
#include "benchmark.h"
#include "interpolate.h"
#include "media.h"
#include "models.h"
#include "pictures.h"
#include "rife.h"

namespace fs = std::filesystem;

namespace {

// ------------------------------------------------------------------------------------------------------------ lists

Json device_item(int gpu) {
  return Json()
      .add("id", std::to_string(gpu))
      .add("name", rife_gpu_name(gpu))
      .add("uuid", rife_gpu_id(gpu))
      .add("driver", rife_gpu_driver(gpu))
      .add("kernels", rife_gpu_kernels(gpu));
}

int gpu_of(const Arguments& a) {
  const std::string& device = a.text("device");
  if (device.empty() || device.size() > 2 || device.find_first_not_of("0123456789") != std::string::npos) {
    throw Error("no_device", "there is no device " + device + "; `rife device.list` lists them", kNotRun);
  }
  return std::stoi(device);
}

Json list_devices(const Arguments&, const Run&) {
  const int n = rife_gpu_count();
  if (n < 0) throw Error("no_device", rife_error(), kNotRun);
  Json::Array items;
  for (int i = 0; i < n; ++i) items.push_back(device_item(i));
  return Json().add("items", items);
}

Json describe_device(const Arguments& a, const Run&) {
  const int gpu = gpu_of(a);
  const rife_gpu* const g = rife_describe_gpu(gpu);
  if (!g) throw Error("no_device", rife_error(), kNotRun);
  static const char* const kUses[] = {"not_used", "used", "needed", "on_request"};
  Json::Array features;
  for (int i = 0; i < g->feature_count; ++i) {
    const rife_feature& f = g->features[i];
    features.push_back(
        Json().add("id", f.id).add("name", f.name).add("technical", f.technical).add("value", f.value).add("present", f.present != 0).add("use", kUses[f.use]));
  }
  Json result =
      device_item(gpu).add("kind", g->kind).add("vulkan", g->vulkan).add("memory_gb", static_cast<double>(g->memory) / (1 << 30)).add("runs", !g->missing);
  if (g->missing) result.add("missing", g->missing);
  return result.add("features", features);
}

Json measure_device(const Arguments& a, const Run& run) {
  rife_rates r{};
  if (!run.dry_run && rife_measure_gpu(gpu_of(a), &r) != RIFE_OK)
    throw Error(rife_error_code() == RIFE_NO_DEVICE ? "no_device" : "device_failed", rife_error(), rife_error_code() == RIFE_NO_DEVICE ? kNotRun : kFailed);
  Json result;
  for (const auto& [name, value] :
       {std::pair("read_gb_s", r.read_gb_s), std::pair("write_gb_s", r.write_gb_s), std::pair("copy_gb_s", r.copy_gb_s),
        std::pair("fp16_tflops", r.fp16_tflops), std::pair("fp32_tflops", r.fp32_tflops), std::pair("matrix_tflops", r.matrix_tflops),
        std::pair("matrix_int8_tops", r.matrix_int8_tops), std::pair("gsamples_s", r.gsamples_s), std::pair("megahertz", r.megahertz)})
    if (value > 0) result.add(name, value);
  return result;
}

Json list_codecs(const Arguments&, const Run&) {
  std::vector<std::future<bool>> tried;
  for (const Encoder& e : encoders()) tried.push_back(std::async(std::launch::async, [&e] { return works(e, "yuv420p", 640, 360); }));
  Json::Array items;
  for (const auto& [id, name] : {std::pair("h264", "H.264"), std::pair("hevc", "H.265 (HEVC)"), std::pair("av1", "AV1"), std::pair("vp9", "VP9")}) {
    bool found = false;
    for (size_t i = 0; i < encoders().size(); ++i) {
      const Encoder& e = encoders()[i];
      if (found || e.codec != id || !tried[i].get()) continue;
      found = true;
      items.push_back(Json().add("id", id).add("name", name).add("encoder", e.name).add("hardware", e.hardware));
    }
  }
  return Json().add("items", items);
}

// ------------------------------------------------------------------------------------------------------------ files

// `output`, or the input's name with an addition; an error if it exists and must not be replaced
std::string output_of(const Arguments& a, const Run& run, const std::string& addition) {
  std::string out;
  if (a.has("output")) {
    out = a.text("output");
  } else {
    const fs::path in = fs::u8path(a.text("input"));
    std::string end = in.extension().u8string();
    std::transform(end.begin(), end.end(), end.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    if (end != ".mp4" && end != ".mov" && end != ".m4v") end = ".mkv";
    out = (in.parent_path() / fs::u8path(in.stem().u8string() + addition + end)).u8string();
  }
  std::error_code none;
  if (fs::exists(fs::u8path(out), none) && !run.replace && !run.dry_run) throw Error("output_exists", out + " exists; use --yes to replace it");
  const fs::path folder = fs::u8path(out).parent_path();
  if (!folder.empty() && !fs::is_directory(folder, none)) throw Error("output_unwritable", "there is no folder " + folder.u8string());
  return out;
}

Json video_result(const std::string& output, const Video& v) {
  return Json()
      .add("output", output)
      .add("frames", v.frames)
      .add("fps", v.fps.value())
      .add("duration_s", v.duration_s)
      .add("codec", v.codec)
      .add("size_mb", v.size_mb);
}

// Lets ffmpeg write the file, with progress
void encode(const std::vector<std::string>& arguments, const std::string& output, double duration, const Run& run) {
  Sink sink(arguments, output, false);
  const auto begin = std::chrono::steady_clock::now();
  for (double at = 0; sink.position(at);) {
    const double done = std::clamp(at / duration, 0., 1.), passed = std::chrono::duration<double>(std::chrono::steady_clock::now() - begin).count();
    run.progress(done, done > 0.02 ? passed * (1 - done) / done : -1);
  }
  sink.finish();
  run.progress(1, 0);
}

Computing computing_of(const Arguments& a) {
  int off = 0;
  try {
    off = parts_of(a.text("off"));
  } catch (const Failure& e) {
    throw Error("bad_argument", e.what(), kNotRun);
  }
  const auto given = [&](const char* name) { return a.has(name) ? a.text(name) : std::string(); };
  return {file_of_model(a.text("model")), gpu_of(a),          a.has("quality") ? a.text("quality") : kQualities[kBest], off,
          given("output_filter"),         given("arithmetic")};
}

Json benchmark_device(const Arguments& a, const Run& run) {
  const Benchmark b{computing_of(a), a.integer("width"), a.integer("height"), a.number("fps"), a.number("seconds")};
  return run.dry_run ? Json().add("items", Json::Array()) : benchmark(b, run);
}

Json probe_video(const Arguments& a, const Run&) {
  const Video v = probe(a.text("input"));
  return Json()
      .add("width", v.width)
      .add("height", v.height)
      .add("fps", v.fps.value())
      .add("duration_s", v.duration_s)
      .add("frames", v.frames)
      .add("codec", v.codec)
      .add("bits", v.bits)
      .add("size_mb", v.size_mb)
      .add("sound", v.sound);
}

// ------------------------------------------------------------------------------------------------------------ new frames

Job job_of(const Arguments& a) {
  Job job;
  job.input = a.text("input");
  job.video = probe(job.input);
  job.computing = computing_of(a);
  return job;
}

// 60, 24000/1001 or 2x of the video's own rate
Fraction rate_of(const std::string& text, const Fraction& own) {
  Fraction f;
  const bool times = !text.empty() && text.back() == 'x';
  if (!parse(times ? text.substr(0, text.size() - 1) : text, f))
    throw Error("bad_argument", "fps=" + text + " is neither a frame rate nor a multiple like 2x", kNotRun);
  if (times) f = {f.num * own.num, f.den * own.den};
  if (f.value() > 1000) throw Error("bad_argument", "fps=" + text + " is more than 1000 frames per second", kNotRun);
  return f;
}

std::string short_text(double v) {
  std::string s = Json(std::round(v * 100) / 100).text();
  return s;
}

Json raise_rate(const Arguments& a, const Run& run, bool compare) {
  Job job = job_of(a);
  job.compare = compare;
  job.fps = rate_of(a.text("fps"), job.video.fps);
  if (job.fps.value() <= job.video.fps.value() * 1.001) {
    throw Error("rate_reached", "the video has " + short_text(job.video.fps.value()) + " frames per second already");
  }
  job.output = output_of(a, run, "_" + short_text(job.fps.value()) + (compare ? "fps_compare" : "fps"));
  return interpolate(job, run);
}
Json interpolate_video(const Arguments& a, const Run& run) { return raise_rate(a, run, false); }
Json compare_video(const Arguments& a, const Run& run) { return raise_rate(a, run, true); }

Json slow_video(const Arguments& a, const Run& run) {
  Job job = job_of(a);
  job.slowdown = a.number("slowdown");
  job.sound = a.text("sound");
  job.fps = a.has("fps") ? rate_of(a.text("fps"), job.video.fps) : job.video.fps;
  job.output = output_of(a, run, "_slow" + short_text(job.slowdown) + "x");
  return interpolate(job, run);
}

// ------------------------------------------------------------------------------------------------------------ picture files

Json interpolate_pictures(const Arguments& a, const Run& run) {
  const std::string &input = a.text("input"), &output = a.text("output"), &names = a.text("names");
  std::error_code wrong;
  std::vector<std::string> files;
  for (const fs::directory_entry& e : fs::directory_iterator(fs::u8path(input), wrong))
    if (e.is_regular_file() && is_picture(e.path().filename().u8string())) files.push_back(e.path().filename().u8string());
  if (wrong) throw Error("input_missing", "there is no folder " + input);
  if (files.size() < 2) throw Error("input_unreadable", input + " has fewer than two pictures (png, jpg, jpeg, webp)");
  std::sort(files.begin(), files.end());

  std::smatch name;
  if (!std::regex_match(names, name, std::regex("([^%]*)%(0?)(\\d{0,2})d([^%]*)")) || !is_picture(names)) {
    throw Error("bad_argument", "names=" + names + " is not like %08d.png, with one number and the end png, jpg, jpeg or webp", kNotRun);
  }
  const auto file = [&](size_t n) {
    std::string number = std::to_string(n);
    const size_t width = name[3].length() ? std::stoul(name[3]) : 0;
    if (number.size() < width) number.insert(0, width - number.size(), name[2].length() ? '0' : ' ');
    return std::string(output).append("/").append(name[1].str()).append(number).append(name[4].str());
  };

  PictureJob job;
  job.computing = computing_of(a);
  job.cuts = true, job.webp_quality = static_cast<float>(a.number("webp_quality"));
  const std::string folder = input + '/';
  for (const std::string& f : files) job.inputs.push_back(folder + f);
  // Output i of n is at i * N / n between the N inputs, and the last input stays from its time on: the same numbers, in the same float, as rife-ncnn-vulkan
  const size_t count = a.has("count") ? static_cast<size_t>(a.integer("count")) : files.size() * 2;
  for (size_t i = 0; i < count; ++i) {
    const auto at = static_cast<float>(static_cast<double>(i) * (static_cast<double>(files.size()) / static_cast<double>(count)));
    const auto first = static_cast<size_t>(at);
    const bool last = first >= files.size() - 1;
    job.outputs.push_back({last ? files.size() - 2 : first, last ? 1.F : at - static_cast<float>(first), file(i + 1)});
  }
  const Json result = Json().add("output", output).add("frames", static_cast<int64_t>(count));
  if (run.dry_run) return result;
  fs::create_directories(fs::u8path(output), wrong);
  if (wrong) throw Error("output_unwritable", "cannot make the folder " + output + ": " + wrong.message());
  if (!fs::is_empty(fs::u8path(output)) && !run.replace) throw Error("output_exists", output + " is not empty; use --yes to write into it");
  interpolate(job, run);
  return result;
}

Json picture_between(const Arguments& a, const Run& run) {
  const std::string output = output_of(a, run, "");
  if (!is_picture(output)) throw Error("bad_argument", "output=" + output + " does not end in png, jpg, jpeg or webp", kNotRun);
  PictureJob job;
  job.computing = computing_of(a);
  job.inputs = {a.text("first"), a.text("second")};
  job.outputs = {{0, static_cast<float>(a.number("time")), output}};
  job.webp_quality = static_cast<float>(a.number("webp_quality"));
  if (!run.dry_run) interpolate(job, run);
  return Json().add("output", output);
}

// ------------------------------------------------------------------------------------------------------------ compress, cut, frames

Json compress_video(const Arguments& a, const Run& run) {
  const std::string &input = a.text("input"), &codec = a.text("codec");
  const Video v = probe(input);
  const std::string output = output_of(a, run, "_" + codec);
  const Choice choice = choose_encoder(codec, v, false);
  std::vector<std::string> c = {"-i", input, "-map", "0:V:0", "-map", "0:a?", "-map", "0:s?", "-c", "copy"};
  const auto add = [&](std::vector<std::string> more) { c.insert(c.end(), more.begin(), more.end()); };
  double video_kbps = 0;
  if (a.has("size_mb")) {
    const double total = a.number("size_mb") * 8e3 / v.duration_s * 0.96;  // the rest for the container
    double sound = v.sound ? (v.sound_kbps > 0 ? v.sound_kbps : 192) : 0;
    if (sound > total / 4) sound = std::clamp(total / 5, 24., 128.), add({"-c:a", "aac", "-b:a", std::to_string(std::lround(sound)) + "k"});
    video_kbps = total - sound;
    if (video_kbps < 20) throw Error("bad_argument", "size_mb=" + a.text("size_mb") + " is too small for " + short_text(v.duration_s) + " seconds", kNotRun);
    add({"-c:v", choice.encoder.name, "-b:v", std::to_string(std::lround(video_kbps)) + "k", "-maxrate", std::to_string(std::lround(video_kbps * 1.4)) + "k",
         "-bufsize", std::to_string(std::lround(video_kbps * 2)) + "k"});
  } else {
    add(choice.encoder.options(a.text("quality"), v));
  }
  add({"-pix_fmt", choice.pixels});
  if (run.dry_run) {
    Video plan = v;
    plan.codec = codec;
    const std::string& q = a.text("quality");
    plan.size_mb = a.has("size_mb") ? a.number("size_mb")
                                    : std::min(v.size_mb, v.width * v.height * v.fps.value() * v.duration_s *
                                                              (q == "high"     ? 0.12
                                                               : q == "medium" ? 0.06
                                                                               : 0.025) /
                                                              8e6);
    return video_result(output, plan).add("expected_s", v.duration_s * v.width * v.height / 2e6 / (choice.encoder.hardware ? 8 : 2));
  }
  encode(c, output, v.duration_s, run);
  return video_result(output, probe(output));
}

// The last key frame that is not after `at`
double key_frame_before(const std::string& input, double at) {
  const Finished f = run({program("ffprobe"), "-v", "error", "-select_streams", "V:0", "-show_entries", "packet=pts_time", "-of", "csv=p=0", "-read_intervals",
                          Json(at).text() + "%+#1", input});
  return std::max(0., std::atof(f.out.c_str()));
}

Json cut_video(const Arguments& a, const Run& run) {
  const std::string& input = a.text("input");
  const Video v = probe(input);
  const double start = a.number("start_s"), end = std::min(a.has("end_s") ? a.number("end_s") : v.duration_s, v.duration_s);
  if (start >= end) throw Error("bad_argument", "start_s is not before end_s or the end of the video", kNotRun);
  const std::string output = output_of(a, run, "_cut");
  const double half = 0.5 / v.fps.value();  // of a frame: nobody aims better, and files round their times
  const double key = key_frame_before(input, start + half), length = end - start;
  const bool copy = start - key < half;
  std::vector<std::string> c = {
      "-ss", Json(copy ? key + half : start).text(), "-i", input, "-t", Json(length).text(), "-map", "0:V:0", "-map", "0:a?", "-map", "0:s?", "-c", "copy"};
  Video plan = v;
  plan.duration_s = length, plan.frames = std::llround(length * v.fps.value()), plan.size_mb = v.size_mb * length / v.duration_s;
  if (!copy) {
    const Choice choice = choose_encoder(v.codec, v, true);
    const std::vector<std::string> o = choice.encoder.options("high", v);
    c.insert(c.end(), o.begin(), o.end());
    c.insert(c.end(), {"-pix_fmt", choice.pixels, "-copypriorss", "0"});  // else copied sound starts at the key frame before
    plan.codec = choice.encoder.codec;
  } else {
    c.insert(c.end(), {"-avoid_negative_ts", "make_zero"});
  }
  const auto more = [&](Json result) { return result.add("encoded_s", copy ? 0. : length).add("key_frame_s", key); };
  if (run.dry_run) return more(video_result(output, plan)).add("expected_s", copy ? 0.5 : length * v.width * v.height / 4e6);
  encode(c, output, length, run);
  return more(video_result(output, probe(output)));
}

Json video_frames(const Arguments& a, const Run& run) {
  const std::string &input = a.text("input"), &output = a.text("output");
  require_file(input);
  const std::string rate = a.has("fps") ? a.text("fps") : "1x";
  Video v{};  // asking for it takes longer than the first picture, and the panel knows size and rate already
  if (rate.back() == 'x' || !a.has("width") || !a.has("height")) v = probe(input);
  const Fraction fps = rate_of(rate, v.fps);
  const int width = a.has("width") ? a.integer("width") : v.width, height = a.has("height") ? a.integer("height") : v.height;
  // Picture n is the last one whose time is not after start + n / fps: the fps filter does that with round=up, if it also sees the frame before the start.
  // 2 ms of tolerance, because Matroska rounds the times to 1 ms
  const double start = a.number("start_s"), from = std::max(0., start - 1);
  const std::string filter = "setpts=PTS-0.002/TB,fps=fps=" + fps.text() + ":start_time=" + Json(start - from).text() +
                             ":round=up,scale=" + std::to_string(width) + ':' + std::to_string(height) + ":flags=bicubic";
  std::vector<std::string> c = {program("ffmpeg"), "-hide_banner", "-nostats", "-loglevel", "error",      "-ss", Json(from).text(), "-i", input, "-map",
                                "0:V:0",           "-vf",          filter,     "-fps_mode", "passthrough"};
  const bool raw = output == "-";
  const Json result = Json().add("output", output).add("fps", fps.value()).add("width", width).add("height", height);
  if (run.dry_run) return result;
  if (raw) {
    c.insert(c.end(), {"-pix_fmt", "rgba", "-f", "rawvideo", "-"});
  } else {
    std::error_code wrong;
    fs::create_directories(fs::u8path(output), wrong);
    if (wrong) throw Error("output_unwritable", "cannot make the folder " + output + ": " + wrong.message());
    if (!fs::is_empty(fs::u8path(output)) && !run.replace) throw Error("output_exists", output + " is not empty; use --yes to write into it");
    c.insert(c.end(), {"-y", "-start_number", "0", (fs::u8path(output) / "%08d.png").u8string()});
  }
  Process ffmpeg(c, Process::kClosed, raw ? Process::kInherit : Process::kClosed, Process::kPipe);
  std::string errors;
  for (std::string line; ffmpeg.read_line(line);) errors += line + '\n';
  const int status = ffmpeg.wait();
  // With raw output the reader may have closed the pipe
  if (status && (!raw || errors.find("opening input") != std::string::npos || errors.find(input) != std::string::npos)) throw Error("ffmpeg_failed", errors);
  return result;
}

// ------------------------------------------------------------------------------------------------------------ the table

const Parameter kInput{"input", Parameter::kString, "video file", {}, true, {}, {}, ""};
const Parameter kOutput{"output", Parameter::kString, "file to write; default: beside the input, with an addition to its name", {}, false, {}, {}, ""};
const Parameter kModel{"model", Parameter::kString, "network that makes the frames", "4.25.lite-exits", false, {}, {}, "model.list"};
const Parameter kQuality{"quality",
                         Parameter::kString,
                         "speed or quality; where a model has fewer speeds, the names below them mean its fastest",
                         "best",
                         false,
                         {std::begin(kQualities), std::end(kQualities)},
                         {},
                         ""};
const Parameter kDevice{"device", Parameter::kString, "GPU", "0", false, {}, {}, "device.list"};
const Parameter kOff{"off",
                     Parameter::kString,
                     "parts of the engine to leave out, with commas between them: shared_run, local_correction, correction; or all, "
                     "which computes what PyTorch computes (docs/levels.md)",
                     "",
                     false,
                     {},
                     {"all"},
                     "",
                     0,
                     0,
                     true};
const Parameter kFilter{"output_filter",
                        Parameter::kString,
                        "that samples the frames; default: that of the model",
                        {},
                        false,
                        {"bspline9", "catmull_rom", "bilinear"},
                        {},
                        "",
                        0,
                        0,
                        true};
const Parameter kArithmetic{"arithmetic",
                            Parameter::kString,
                            "of the network: int8 is faster on some GPUs and needs a model that holds it (docs/levels.md)",
                            "fp16",
                            false,
                            {"fp16", "int8"},
                            {},
                            "",
                            0,
                            0,
                            true};
const Parameter kFps{"fps", Parameter::kString, "frames per second of the result, or a multiple of the present rate", "60", false, {}, {"60", "2x", "4x"}, ""};
const Parameter kRight{"right", Parameter::kString, "what the right half shows; film: the last frame of the video", "film", false, {"film"}, {}, ""};
const Parameter kWebp{"webp_quality", Parameter::kNumber, "of WebP files; 100: without loss", 100, false, {}, {}, "", 0, 100};

}  // namespace

const std::vector<Action>& actions() {
  static const std::vector<Action> all = {
      {"video.interpolate",
       "Raises the frame rate of a video with new frames.",
       true,
       {kInput, kOutput, kFps, kModel, kQuality, kDevice, kOff, kFilter, kArithmetic},
       interpolate_video},
      {"video.compare",
       "Raises the frame rate in the left half of a video only; the right half shows it as it is.",
       true,
       {kInput, kOutput, kFps, kRight, kModel, kQuality, kDevice, kOff, kFilter, kArithmetic},
       compare_video},
      {"video.slow_motion",
       "Makes a video last longer and fills it with new frames.",
       true,
       {kInput,
        kOutput,
        {"slowdown", Parameter::kNumber, "the video takes this many times as long", 2, false, {}, {"2", "4", "8"}, "", 1.01, 100},
        {"sound", Parameter::kString, "slow: with the picture, same pitch; keep: at its own speed; none", "slow", false, {"slow", "keep", "none"}, {}, ""},
        {"fps",
         Parameter::kString,
         "frames per second of the result, or a multiple of the present rate; default: the present rate",
         {},
         false,
         {},
         {"60", "2x"},
         ""},
        kModel,
        kQuality,
        kDevice,
        kOff,
        kFilter,
        kArithmetic},
       slow_video},
      {"images.interpolate",
       "Makes more pictures of a folder of them, in the order of their names, with new ones in between.",
       true,
       {{"input", Parameter::kString, "folder with png, jpg or webp files", {}, true, {}, {}, ""},
        {"output", Parameter::kString, "folder to write to", {}, true, {}, {}, ""},
        {"count", Parameter::kInteger, "pictures to write; default: twice as many", {}, false, {}, {}, "", 1, 1e8},
        {"names", Parameter::kString, "of the files, which are counted from 1", "%08d.png", false, {}, {"%08d.png", "%08d.jpg", "%08d.webp"}, ""},
        kWebp,
        kModel,
        kQuality,
        kDevice,
        kOff,
        kFilter,
        kArithmetic},
       interpolate_pictures},
      {"images.between",
       "Makes the picture between two others.",
       true,
       {{"first", Parameter::kString, "png, jpg or webp file", {}, true, {}, {}, ""},
        {"second", Parameter::kString, "png, jpg or webp file of the same size", {}, true, {}, {}, ""},
        {"output", Parameter::kString, "png, jpg or webp file to write", {}, true, {}, {}, ""},
        {"time", Parameter::kNumber, "0: as the first one, 1: as the second one", 0.5, false, {}, {}, "", 0.001, 0.999},
        kWebp,
        kModel,
        kQuality,
        kDevice,
        kOff,
        kFilter,
        kArithmetic},
       picture_between},
      {"video.compress",
       "Makes the file of a video smaller.",
       true,
       {kInput,
        kOutput,
        {"codec", Parameter::kString, "how the picture is encoded", "h264", false, {}, {}, "codec.list"},
        {"quality", Parameter::kString, "of the picture", "medium", false, {"high", "medium", "low"}, {}, ""},
        {"size_mb", Parameter::kNumber, "the file is at most this large; decides instead of the quality", {}, false, {}, {"10", "25", "100"}, "", 0.01, 1e6}},
       compress_video},
      {"video.cut",
       "Keeps the part of a video between two times.",
       true,
       {kInput,
        kOutput,
        {"start_s", Parameter::kNumber, "first second of the part", 0, false, {}, {}, ""},
        {"end_s", Parameter::kNumber, "last second of the part; default: the end of the video", {}, false, {}, {}, ""}},
       cut_video},
      {"video.probe", "Describes a video.", false, {kInput}, probe_video},
      {"video.frames",
       "Pictures of a video at a constant rate, as PNG files or as raw RGBA on stdout.",
       true,
       {kInput,
        {"output", Parameter::kString, "folder for the pictures, or - for stdout", {}, true, {}, {}, ""},
        {"start_s", Parameter::kNumber, "time of the first picture", 0, false, {}, {}, ""},
        {"fps", Parameter::kString, "pictures per second, or a multiple of the video's rate; default: that rate", {}, false, {}, {}, ""},
        {"width", Parameter::kInteger, "of the pictures; default: that of the video", {}, false, {}, {}, "", 1, 16384},
        {"height", Parameter::kInteger, "of the pictures; default: that of the video", {}, false, {}, {}, "", 1, 16384}},
       video_frames},
      {"device.list", "GPUs that can make frames.", false, {}, list_devices},
      {"device.describe", "What a GPU is, what of it the engine uses, and what it lacks.", false, {kDevice}, describe_device},
      {"device.rates", "Measures memory, arithmetic and sampler of a GPU, a few seconds.", false, {kDevice}, measure_device},
      {"device.benchmark",
       "How long a new frame takes at every speed of the model, in playback of film.",
       false,
       {kModel,
        kDevice,
        {"width", Parameter::kInteger, "of the picture", 1920, false, {}, {"1920", "3840"}, "", 16, 16384},
        {"height", Parameter::kInteger, "of the picture", 1080, false, {}, {"1080", "2160"}, "", 16, 16384},
        {"fps", Parameter::kNumber, "frames per second on the screen; the film has 24", 60, false, {}, {}, "", 24.5, 1000},
        {"seconds", Parameter::kNumber, "of playback per speed", 5, false, {}, {}, "", 0.1, 600},
        kOff,
        kFilter,
        kArithmetic},
       benchmark_device},
      {"model.list",
       "Networks on this computer, and if asked for those that can be downloaded.",
       false,
       {{"which", Parameter::kString, "all: also those that can be downloaded, for which it asks GitHub", "installed", false, {"installed", "all"}, {}, ""}},
       list_models},
      {"model.download",
       "Downloads a network, or a later version of one, from GitHub into a folder of the user.",
       true,
       {{"model", Parameter::kString, "id of an item of model.list which=all", {}, true, {}, {}, ""}},
       download_model},
      {"model.remove",
       "Deletes a network that was downloaded.",
       true,
       {{"model", Parameter::kString, "network to delete", {}, true, {}, {}, "model.list"}},
       remove_model},
      {"codec.list", "Codecs that this computer can encode.", false, {}, list_codecs},
  };
  return all;
}

Json perform(const std::string& id, const std::vector<std::string>& values, const Run& run) {
  const std::vector<Action>& all = actions();
  const auto action = std::find_if(all.begin(), all.end(), [&](const Action& a) { return a.id == id; });
  if (action == all.end()) throw Error("bad_argument", "there is no action " + id + "; `rife actions` lists them", kNotRun);
  const Json result = action->run(Arguments(action->parameters, values), run);
  if (cancelled()) throw Error("cancelled", "cancelled");
  return result;
}
