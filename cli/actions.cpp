#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <future>
#include <iterator>
#include <mutex>
#include <numeric>
#include <regex>
#include <thread>

#include "../src/core/levels.h"
#include "../src/core/model_name.h"
#include "../src/core/parts.h"
#include "../src/core/without_gpu.h"
#include "action.h"
#include "benchmark.h"
#include "interpolate.h"
#include "media.h"
#include "models.h"
#include "pictures.h"
#include "players.h"
#include "process.h"
#include "rife.h"

namespace fs = std::filesystem;

namespace {

// ------------------------------------------------------------------------------------------------------------ lists

const char* const kProcessor = "cpu";  // among the ids of the devices

bool with_dsp(const std::string& kernels) { return kernels.find(" + ") != std::string::npos; }

std::string kernels_of(const rife_gpu& g) {
  std::string kernels = g.kernels;
  for (const rife_check& c : checks_of(g))  // those of the last film; a check without the DSP does not end its use
    if (!std::strcmp(c.result, "right") && (!with_dsp(kernels) || with_dsp(c.kernels))) kernels = c.kernels;
  return kernels;
}

// Of the DSP, as the checks have found it. Returns why it is not used, if they know
std::string use_dsp(const rife_gpu& g, rife_feature& f) {
  std::string why;
  for (const rife_check& c : checks_of(g))
    if (with_dsp(c.kernels)) why = *c.detail ? c.detail : !std::strcmp(c.result, "unfinished") ? "the program ended during the check" : c.result;
  if (with_dsp(kernels_of(g)))
    f.present = 1, f.use = RIFE_USED, why.clear();
  else if (!why.empty())
    f.use = RIFE_NOT_USED;
  return why;
}

Json device_item(int place, const rife_gpu& g) {
  const std::string kernels = kernels_of(g);
  return Json()
      .add("id", place == RIFE_PROCESSOR ? kProcessor : std::to_string(place))
      .add("name", g.name)
      .add("uuid", g.id)
      .add("driver", g.driver)
      .add("kernels", kernels);
}

int gpu_of(const Arguments& a) {
  const bool other = a.has("backend") && a.text("backend") != kBackendHere;
  if (!a.given("device") && !other) {
    const int best = rife_best_gpu();
    static std::once_flag once;
    if (best == RIFE_PROCESSOR) std::call_once(once, [] { std::fprintf(stderr, "%s\n", without_gpu().c_str()); });
    return best;
  }
  const std::string& device = a.text("device");
  if (device == kProcessor && !other) return RIFE_PROCESSOR;
  if (device.empty() || device.size() > 2 || device.find_first_not_of("0123456789") != std::string::npos) {
    throw Error("no_device", "there is no device " + device + "; `rife device.list` lists them", kNotRun);
  }
  return std::stoi(device);
}

// The first one is what is taken where nobody chooses
Json list_devices(const Arguments& a, const Run&) {
  const std::string& backend = a.text("backend");
  const int n = gpu_count(backend);
  const std::string why = n < 0 ? rife_error() : "";
  std::vector<int> order(std::max(n, 0));
  std::iota(order.begin(), order.end(), 0);
  if (backend == kBackendHere) {
    const int best = rife_best_gpu();
    if (best != RIFE_PROCESSOR && !rife_describe_gpu(RIFE_PROCESSOR)->missing) order.push_back(RIFE_PROCESSOR);
    order.erase(std::remove(order.begin(), order.end(), best), order.end());
    if (best < std::max(n, 0)) order.insert(order.begin(), best);
  }
  if (n < 0 && order.empty()) throw Error("no_device", why, kNotRun);
  Json::Array items;
  for (const int i : order) items.push_back(device_item(i, described_gpu(backend, i)));
  return Json().add("items", items);
}

Json::Array gain_items(const rife_gain* gains, int count) {
  Json::Array items;
  for (int i = 0; i < count; ++i) {
    const rife_gain& g = gains[i];
    items.push_back(Json()
                        .add("width", g.width)
                        .add("height", g.height)
                        .add("level", name_of({0, g.lines, g.blocks - 1, std::min(g.width, g.height)}))
                        .add("before_ms", Json::hundredths(g.before_ms))
                        .add("after_ms", Json::hundredths(g.after_ms)));
  }
  return items;
}

Json describe_device(const Arguments& a, const Run&) {
  const int gpu = gpu_of(a);
  const rife_gpu* const g = &described_gpu(a.text("backend"), gpu);
  static const char* const kUses[] = {"not_used", "used", "needed", "on_request"};
  const std::string kernels = kernels_of(*g);
  const auto given_up = [&](const char* kind) { return !std::strncmp(g->kernels, kind, std::strlen(kind)) && kernels.rfind(kind, 0) != 0; };
  Json::Array features;
  for (int i = 0; i < g->feature_count; ++i) {
    rife_feature f = g->features[i];
    if (f.use == RIFE_USED && ((!std::strcmp(f.id, "matrix") && given_up("matrix")) || (!std::strcmp(f.id, "fp16") && kernels == "plain fp32")))
      f.use = RIFE_NOT_USED;  // since the checks
    const std::string why = std::strcmp(f.id, "dsp") ? "" : use_dsp(*g, f);
    features.push_back(
        Json().add("id", f.id).add("name", f.name).add("technical", f.technical).add("value", f.value).add("present", f.present != 0).add("use", kUses[f.use]));
    if (!why.empty()) features.back().add("why", why);
  }
  Json result =
      device_item(gpu, *g).add("kind", g->kind).add("vulkan", g->vulkan).add("memory_gb", static_cast<double>(g->memory) / (1 << 30)).add("runs", !g->missing);
  if (g->missing) result.add("missing", g->missing);
  Json::Array checks;
  for (const rife_check& c : checks_of(*g)) {
    checks.push_back(Json().add("model", c.model).add("kernels", c.kernels).add("result", c.result));
    if (!std::strcmp(c.result, "right") || !std::strcmp(c.result, "wrong")) checks.back().add("db", c.db);
    if (*c.detail) checks.back().add("detail", c.detail);
  }
  if (!checks.empty()) result.add("checks", checks);
  const rife_gain* gains = nullptr;
  if (const int n = rife_gains(g, nullptr, &gains)) result.add("tuned", Json().add("current", n > 0).add("items", gain_items(gains, std::max(n, 0))));
  return result.add("features", features);
}

// Where the driver hangs only the whole program can end; the line of the check without an end stays behind
Json try_device(const Arguments& a, const Run& run) {
  const std::string model = file_of_model(a.text("model"));
  const int gpu = gpu_of(a);
  described_gpu(kBackendHere, gpu);
  if (run.dry_run) return Json();
  std::thread([most = a.number("seconds")] {
    std::this_thread::sleep_for(std::chrono::duration<double>(most));
    Process::abandon();
  }).detach();
  rife_options options = {};
  options.model = model.c_str(), options.gpu = gpu, options.npu_wait = a.text("npu_wait").c_str();
  std::future<rife_status> checked = std::async(std::launch::async, [&] {
    const rife_status s = rife_try_kernels_sized(&options, sizeof(options));
    if (s == RIFE_BAD_ARGUMENT) throw Error("bad_argument", rife_error(), kNotRun);
    if (s) throw Error(s == RIFE_WRONG_PICTURE ? "wrong_picture" : "device_failed", rife_error());
    return s;
  });
  while (checked.wait_for(std::chrono::milliseconds(20)) != std::future_status::ready)
    if (const Compiled k = compiled(nullptr, 0); k.needed) run.tell("kernels", Json().add("test_picture", Json::Array{k.done, k.needed}));
  checked.get();
  return device_item(gpu, described_gpu(kBackendHere, gpu));
}

Json tune_device(const Arguments& a, const Run& run) {
  const std::string model = file_of_model(a.text("model"));
  const int gpu = gpu_of(a);
  const rife_gpu& g = described_gpu(kBackendHere, gpu);
  if (run.dry_run) return Json().add("items", Json::Array());
  check_kernels(model, gpu, a.text("npu_wait"));
  rife_options options = {};
  options.model = model.c_str(), options.gpu = gpu, options.realtime = 1;
  rife_video videos[2] = {};
  for (int i = 0; i < 2; ++i) videos[i].width = 1920 << i, videos[i].height = 1080 << i, videos[i].bits = 8, videos[i].subsample_x = videos[i].subsample_y = 1;
  struct Told {
    const Run& run;
    std::chrono::steady_clock::time_point begin;
  } told{run, std::chrono::steady_clock::now()};
  const auto progress = [](void* user, double done) {
    const auto& [run, begin] = *static_cast<const Told*>(user);
    const double passed = std::chrono::duration<double>(std::chrono::steady_clock::now() - begin).count();
    run.progress(done, done > 0 ? passed * (1 - done) / done : -1);
    return cancelled() ? 0 : 1;
  };
  if (const rife_status s = rife_tune(&options, videos, 2, progress, &told)) throw Error(s == RIFE_BUSY ? "device_busy" : "device_failed", rife_error());
  const rife_gain* gains = nullptr;
  const int n = rife_gains(&g, nullptr, &gains);
  return Json().add("items", gain_items(gains, n));
}

Json untune_device(const Arguments& a, const Run& run) {
  if (const rife_gpu& g = described_gpu(kBackendHere, gpu_of(a)); !run.dry_run && rife_untune(&g, nullptr)) throw Error("output_unwritable", rife_error());
  return Json::Object();
}

Json measure_device(const Arguments& a, const Run& run) {
  rife_rates r{};
  if (!run.dry_run && rife_measure_gpu(gpu_of(a), &r) != RIFE_OK)
    throw Error(rife_error_code() == RIFE_NO_DEVICE ? "no_device" : "device_failed", rife_error(), rife_error_code() == RIFE_NO_DEVICE ? kNotRun : kFailed);
  return rates(r);
}

// ------------------------------------------------------------------------------------------------------------ files

const char* end_for(const std::string& input) {
  const std::string end = end_of(input);
  return end == ".mp4" ? ".mp4" : end == ".mov" ? ".mov" : end == ".m4v" ? ".m4v" : ".mkv";
}

// Also where files may be replaced, the source is not among them
void spare_source(const Arguments& a, const std::string& output) {
  std::error_code none;
  for (const char* const source : {"input", "first", "second"})
    if (a.has(source) && fs::equivalent(fs::u8path(a.text(source)), fs::u8path(output), none))
      throw Error("bad_argument", "the output " + output + " is the source itself; give it another name", kNotRun);
}

// `output`, or the input's name with an addition; an error if it exists and must not be replaced
std::string output_of(const Arguments& a, const Run& run, const std::string& addition, const std::string& end) {
  std::string out;
  if (a.has("output")) {
    out = a.text("output");
  } else {
    const fs::path in = fs::u8path(a.text("input"));
    out = (in.parent_path() / fs::u8path(in.stem().u8string() + addition + end)).u8string();
  }
  spare_source(a, out);
  std::error_code none;
  if (fs::exists(fs::u8path(out), none) && !run.replace && !run.dry_run) throw Error("output_exists", out + " exists; use --yes to replace it");
  const fs::path folder = fs::u8path(out).parent_path();
  if (!folder.empty() && !fs::is_directory(folder, none)) throw Error("output_unwritable", "there is no folder " + folder.u8string());
  return out;
}

void make_folder(const std::string& path, const Run& run) {
  std::error_code wrong;
  fs::create_directories(fs::u8path(path), wrong);
  if (wrong) throw Error("output_unwritable", "cannot make the folder " + path + ": " + wrong.message());
  if (!fs::is_empty(fs::u8path(path)) && !run.replace) throw Error("output_exists", path + " is not empty; use --yes to write into it");
}

Computing computing_of(const Arguments& a) {
  int off = 0;
  try {
    if (a.has("off")) off = parts_of(a.text("off"));
  } catch (const Failure& e) {
    throw Error("bad_argument", e.what(), kNotRun);
  }
  const auto given = [&](const char* name) { return a.has(name) ? a.text(name) : std::string(); };
  const std::string level = a.has("level") ? a.text("level") : kPresets[QUALITY];
  if (Levels(std::vector<Level>(1)).find(level).level < 0) throw Error("bad_argument", no_level(level), kNotRun);
  return {file_of_model(a.text("model")),
          gpu_of(a),
          a.given("device") || a.text("backend") != kBackendHere,
          level,
          off,
          given("output_filter"),
          given("arithmetic"),
          a.has("gpu_mhz") ? a.integer("gpu_mhz") : 0,
          a.text("backend"),
          a.text("npu_wait")};
}

Json benchmark_device(const Arguments& a, const Run& run) {
  const Benchmark b{computing_of(a), a.integer("width"), a.integer("height"), a.number("fps"), a.number("seconds")};
  return run.dry_run ? Json().add("items", Json::Array()) : benchmark(b, run);
}

Json device_presets(const Arguments& a, const Run& run) {
  if (a.has("known")) {
    const std::string model = file_of_model(a.text("model"));
    try {
      return presets_of(model, a.text("known"));
    } catch (const std::exception& e) {
      throw Error("bad_argument", std::string("known is not the sizes of a result: ") + e.what(), kNotRun);
    }
  }
  return run.dry_run ? Json().add("sizes", Json::Array()) : find_presets(computing_of(a), a.text("extent") == "brief", run);
}

Json probe_video(const Arguments& a, const Run&) {
  const Video v = probe(a.text("input"));
  return Json()
      .add("width", v.width)
      .add("height", v.height)
      .add("fps", v.fps.value())
      .add("duration_s", Json::hundredths(v.duration_s))
      .add("frames", v.frames)
      .add("codec", v.codec)
      .add("bits", v.depth)
      .add("size_mb", v.size_mb)
      .add("sound", !v.sound.empty());
}

// ------------------------------------------------------------------------------------------------------------ new frames

Job job_of(const Arguments& a) {
  Job job;
  job.input = a.text("input");
  job.video = probe(job.input);
  if (job.video.dolby_vision == DolbyVision::kAlone) {
    throw Error("dolby_vision_only",
                job.input + " has only colours of Dolby Vision (profile 5, or another one without a compatible picture), which would be wrong in the result");
  }
  job.computing = computing_of(a);
  return job;
}

Fraction rate_given(const std::string& text, const Fraction& own) {
  try {
    return rate_of(text, own);
  } catch (const Failure& e) {
    throw Error("bad_argument", e.what(), kNotRun);
  }
}

// The encoder, and the file with the end that it needs
void choose_output(Job& job, const Arguments& a, const Run& run, const std::string& addition) {
  job.editing = a.has("format") && a.text("format") == "editing";
  const bool named = a.has("output");
  std::string end = named ? end_of(a.text("output")) : end_for(job.input);
  if (named && end.empty())
    throw Error("bad_argument", "output=" + a.text("output") + " needs an ending that says the kind of file, such as .mp4 or .mkv", kNotRun);
  if (job.editing && named && end != ".mov" && end != ".mkv") throw Error("bad_argument", "format=editing writes .mov or .mkv files", kNotRun);
  if (named) job.output = output_of(a, run, addition, end);  // tells what is wrong with it before encoders are tried
  Video like = job.video;
  if (!job.right.empty() && like.bits == 8) like.codec = "h264";  // to be played, which every computer does
  job.choice = choose_encoder(like, job.editing, end, !named);
  if (named) return;
  if (job.choice.encoder.codec == "prores" && (job.editing || end_of(job.input) != ".mkv")) end = ".mov";
  job.output = output_of(a, run, addition, end);
}

std::string short_text(double v) { return Json(std::round(v * 100) / 100).text(); }

Json change_rate(const Arguments& a, const Run& run, const std::string& right) {
  Job job = job_of(a);
  job.right = right;
  job.fps = rate_given(a.text("fps"), job.video.fps);
  if (!changes(job.fps, job.video.fps, job.video.grid)) {
    throw Error("rate_reached", "the video has " + short_text(job.video.fps.value()) + " frames per second already, so every frame would stay as it is");
  }
  choose_output(job, a, run, "_" + short_text(job.fps.value()) + (right.empty() ? "fps" : "fps_" + right));
  return interpolate(job, run);
}
Json interpolate_video(const Arguments& a, const Run& run) { return change_rate(a, run, ""); }
Json compare_video(const Arguments& a, const Run& run) { return change_rate(a, run, a.text("right")); }

Json retime_video(Job job, const Arguments& a, const Run& run, const std::string& addition) {
  job.sound = a.text("sound");
  job.fps = a.has("fps") ? rate_given(a.text("fps"), job.video.fps) : job.video.fps;
  choose_output(job, a, run, addition);
  return interpolate(job, run);
}

Json slow_video(const Arguments& a, const Run& run) {
  Job job = job_of(a);
  job.retimed = true, job.curve = SpeedCurve(1 / a.number("slowdown"));
  return retime_video(std::move(job), a, run, "_slow" + short_text(a.number("slowdown")) + "x");
}

// The text of a curve, or a file {"points": [[0, 1], ["50%", 0.25]]} as the same text
std::string curve_text(const std::string& given) {
  if (end_of(given) != ".json") return given;
  require_file(given);
  std::ifstream file(fs::u8path(given));
  std::string text;
  try {
    const Json curve = Json::read({std::istreambuf_iterator<char>(file), {}});
    for (const Json& p : curve["points"].array()) {
      const Json& time = p.array().at(0);
      text += (time.is_text() ? time.string() : time.text()) + ':' + p.array().at(1).text() + ' ';
    }
  } catch (const std::exception&) {
    throw Error("bad_argument", given + R"( is not like {"points": [[0, 1], [2, 0.25], ["100%", 1]]})", kNotRun);
  }
  return text;
}

Json change_speed(const Arguments& a, const Run& run) {
  Job job = job_of(a);
  job.retimed = true, job.from = a.number("from");
  if (a.has("to")) job.to = a.number("to");
  const double seconds = std::min(job.to, job.video.duration_s) - job.from;
  if (seconds <= 0) throw Error("bad_argument", "nothing of the video lies between from and to", kNotRun);
  try {
    job.curve = SpeedCurve(speed_points(curve_text(a.text("curve")), seconds));
  } catch (const Failure& e) {
    throw Error("bad_argument", e.what(), kNotRun);
  }
  return retime_video(std::move(job), a, run, "_speed");
}

// ------------------------------------------------------------------------------------------------------------ picture files

Json interpolate_pictures(const Arguments& a, const Run& run) {
  const std::string &input = a.text("input"), &output = a.text("output"), &names = a.text("names");
  std::error_code wrong;
  std::vector<std::string> files;
  for (const fs::directory_entry& e : fs::directory_iterator(fs::u8path(input), wrong))
    if (e.is_regular_file() && is_picture(e.path().filename().u8string())) files.push_back(e.path().filename().u8string());
  if (wrong) throw Error("input_missing", "there is no folder " + input);
  spare_source(a, output);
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
  make_folder(output, run);
  interpolate(job, run);
  return result;
}

Json picture_between(const Arguments& a, const Run& run) {
  const std::string output = output_of(a, run, "", "");
  if (!is_picture(output)) throw Error("bad_argument", "output=" + output + " does not end in png, jpg, jpeg or webp", kNotRun);
  PictureJob job;
  job.computing = computing_of(a);
  job.inputs = {a.text("first"), a.text("second")};
  job.outputs = {{0, static_cast<float>(a.number("time")), output}};
  job.webp_quality = static_cast<float>(a.number("webp_quality"));
  if (!run.dry_run) interpolate(job, run);
  return Json().add("output", output);
}

// ------------------------------------------------------------------------------------------------------------ pictures of a video

Json video_frames(const Arguments& a, const Run& run) {
  const std::string &input = a.text("input"), &output = a.text("output");
  require_file(input);
  const std::string rate = a.has("fps") ? a.text("fps") : "1x";
  Video v{};  // asking for it takes longer than the first picture, and the panel knows size and rate already
  if (rate.back() == 'x' || !a.has("width") || !a.has("height")) v = probe(input);
  const Fraction fps = rate_given(rate, v.fps);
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
    make_folder(output, run);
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
const Parameter kModel{"model", Parameter::kString, "network that makes the frames", kDefaultModel, false, {}, {}, "model.list"};
const Parameter kLevel{"level",
                       Parameter::kString,
                       "speed or quality: a preset, or the most lines that the network sees and how many of its blocks run, such as 720-5 or full-5; a size of "
                       "video without that one takes the best one that is no larger",
                       kPresets[QUALITY],
                       false,
                       {},
                       {"smooth", "balanced", "quality", "720-5", "full-5"},
                       ""};
const Parameter kDevice{"device", Parameter::kString, "GPU, or cpu for the processor; without a choice the first of device.list", "0", false, {},
                        {},       "device.list"};
const Parameter kClock{
    "gpu_mhz", Parameter::kInteger, "an Adreno GPU works at about this clock, which saves power; 0: as its driver wants", 0, false, {}, {}, "", 0, 10000};
const Parameter kNpuWait{
    "npu_wait", Parameter::kString, "how the GPU waits for the NPU with shared memory (docs/hexagon.md)", "event", false, {"event", "semaphore"}, {}, "", 0, 0,
    true};
const Parameter kBackend{"backend",
                         Parameter::kString,
#ifdef RIFE_METAL
                         "what computes: vulkan needs a layer over Metal, has its own file beside this program, and counts the devices itself (docs/metal.md)",
#else
                         "what computes: cuda is for NVIDIA GPUs only, has its own file beside this program, and counts the devices itself (docs/cuda.md)",
#endif
                         kBackendHere,
                         false,
                         {kBackendHere, kOtherBackend},
                         {},
                         "",
                         0,
                         0,
                         true};
const Parameter kOff{"off",
                     Parameter::kString,
                     "parts of the engine to leave out, with commas between them: shared_run, local_correction, correction, sparse_motion; or all, "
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
const Parameter kFps{"fps",
                     Parameter::kString,
                     "frames per second of the result, or a multiple of the present rate",
                     "60",
                     false,
                     {},
                     {"23.976", "24", "25", "29.97", "30", "50", "59.94", "60", "2x", "4x"},
                     ""};
const Parameter kSameFps{
    "fps", Parameter::kString, "frames per second of the result, or a multiple of the present rate; default: the present rate", {}, false, {}, {"60", "2x"},
    ""};
const Parameter kFormat{
    "format",
    Parameter::kString,
    "source: the codec of the video, or the next one that keeps its depth; editing: ProRes 422 HQ with PCM sound in a .mov file, which editing "
    "programs take best",
    "source",
    false,
    {"source", "editing"},
    {},
    ""};
const Parameter kRight{
    "right",
    Parameter::kString,
    "what the right half shows; film: the nearest frame of the video; dis: new frames by optical flow; memc: by motion compensation in blocks",
    "film",
    false,
#ifdef RIFE_OPPONENTS
    {"film", "dis", "memc"},
#else
    {"film"},
#endif
    {},
    ""};
const Parameter kWebp{"webp_quality", Parameter::kNumber, "of WebP files; 100: without loss", 100, false, {}, {}, "", 0, 100};

const Parameter kPlayer{"player", Parameter::kString, "folder of the player", {}, true, {}, {}, "player.list"};

// These and those of computing_of
std::vector<Parameter> and_computing(std::vector<Parameter> own) {
  own.insert(own.end(), {kModel, kLevel, kDevice, kOff, kFilter, kArithmetic, kBackend, kNpuWait});
  return own;
}

}  // namespace

const std::vector<Action>& actions() {
  static const std::vector<Action> all = {
      {"video.interpolate", "Gives a video another frame rate, higher or lower, with new frames for the times that it has none for.", true,
       and_computing({kInput, kOutput, kFps, kFormat}), interpolate_video},
      {"video.compare", "Raises the frame rate of a video in its left half; the right half shows it as it is, or new frames by another method.", true,
       and_computing({kInput, kOutput, kFps, kRight}), compare_video},
      {"video.slow_motion", "Makes a video last longer and fills it with new frames.", true,
       and_computing(
           {kInput,
            kOutput,
            {"slowdown", Parameter::kNumber, "the video takes this many times as long", 2, false, {}, {"2", "4", "8"}, "", 1.01, 100},
            {"sound", Parameter::kString, "slow: with the picture, same pitch; keep: at its own speed; none", "slow", false, {"slow", "keep", "none"}, {}, ""},
            kSameFps,
            kFormat}),
       slow_video},
      {"video.speed", "Changes the speed of a video along a curve: slow motion with new frames, fast motion, and what lies between.", true,
       and_computing(
           {kInput,
            kOutput,
            {"curve",
             Parameter::kString,
             "points time:speed with spaces between them, in seconds or percent of the part that is used, speeds from 0.05 to 20; or a shape by name; or a "
             ".json file (docs/cli.md)",
             {},
             true,
             {},
             {"hero", "bullet", "jump", "ease_in", "ease_out", "0:1 2:0.25 4:1"},
             ""},
            {"from", Parameter::kNumber, "s of the video at which the result begins; the times of the curve count from there", 0, false, {}, {}, ""},
            {"to", Parameter::kNumber, "s of the video at which the result ends; default: its end", {}, false, {}, {}, ""},
            {"sound", Parameter::kString, "follow: with the picture, same pitch; none", "follow", false, {"follow", "none"}, {}, ""},
            kSameFps,
            kFormat}),
       change_speed},
      {"images.interpolate", "Makes more pictures of a folder of them, in the order of their names, with new ones in between.", true,
       and_computing({{"input", Parameter::kString, "folder with png, jpg or webp files", {}, true, {}, {}, ""},
                      {"output", Parameter::kString, "folder to write to", {}, true, {}, {}, ""},
                      {"count", Parameter::kInteger, "pictures to write; default: twice as many", {}, false, {}, {}, "", 1, 1e8},
                      {"names", Parameter::kString, "of the files, which are counted from 1", "%08d.png", false, {}, {"%08d.png", "%08d.jpg", "%08d.webp"}, ""},
                      kWebp}),
       interpolate_pictures},
      {"images.between", "Makes the picture between two others.", true,
       and_computing({{"first", Parameter::kString, "png, jpg or webp file", {}, true, {}, {}, ""},
                      {"second", Parameter::kString, "png, jpg or webp file of the same size", {}, true, {}, {}, ""},
                      {"output", Parameter::kString, "png, jpg or webp file to write", {}, true, {}, {}, ""},
                      {"time", Parameter::kNumber, "0: as the first one, 1: as the second one", 0.5, false, {}, {}, "", 0.001, 0.999},
                      kWebp}),
       picture_between},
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
      {"device.list", "GPUs that can make frames, and the processor. The first one does where no device is chosen.", false, {kBackend}, list_devices},
      {"device.describe", "What a GPU or the processor is, what of it the engine uses, and what it lacks.", false, {kDevice, kBackend}, describe_device},
      {"device.try",
       "Computes the test picture of a model on a GPU that is new to it, and finds the fastest kernels with which it is right.",
       false,
       {kModel,
        kDevice,
        kNpuWait,
        {"seconds", Parameter::kNumber, "after which the program ends, whatever the driver does", 120, false, {}, {}, "", 0.1, 3600}},
       try_device},
      {"device.tune",
       "Finds the fastest way for each layer of the network on a GPU and keeps it for every program. Close games and videos before.",
       false,
       {kModel, kDevice, kNpuWait},
       tune_device},
      {"device.untune", "Forgets what device.tune has found: the GPU computes in the usual way again.", false, {kDevice}, untune_device},
      {"device.rates", "Measures memory, arithmetic and sampler of a GPU, a few seconds.", false, {kDevice}, measure_device},
      {"device.benchmark",
       "New frames per second at full speed and late frames during playback at each level.",
       false,
       {kModel,
        kDevice,
        {"width", Parameter::kInteger, "of the picture", 1920, false, {}, {"1920", "3840"}, "", 16, 16384},
        {"height", Parameter::kInteger, "of the picture", 1080, false, {}, {"1080", "2160"}, "", 16, 16384},
        {"fps", Parameter::kNumber, "frames per second on the screen; the film has 24", 60, false, {}, {}, "", 24.5, 1000},
        {"seconds", Parameter::kNumber, "each for warm-up, full speed and playback per level", 5, false, {}, {}, "", 0.1, 600},
        kClock,
        kOff,
        kFilter,
        kArithmetic,
        kBackend,
        kNpuWait},
       benchmark_device},
      {"device.presets",
       "Times the levels of the model for 1080p, 1440p and 4K, and says which ones smooth, balanced and quality are here. About ten seconds.",
       false,
       {kModel,
        kDevice,
        {"extent",
         Parameter::kString,
         "brief: 1080p only, with short looks; about two seconds, once the kernels are compiled",
         "all",
         false,
         {"all", "brief"},
         {},
         ""},
        {"known", Parameter::kString, "sizes of an earlier result as JSON: says what the presets are by its times, and times nothing", {}, false, {}, {}, ""},
        kClock,
        kBackend,
        kNpuWait},
       device_presets},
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
      {"player.list",
       "Video players on this computer, and whether they can have or already have new frames from this program.",
       false,
       {{"folder", Parameter::kString, "look only in this one and two levels of folders in it", {}, false, {}, {}, ""}},
       list_players},
      {"player.setup",
       "Puts the plugin, a model and the keys into a player, or renews them. player.restore takes everything back. With --dry-run: what would change.",
       true,
       {kPlayer,
        kModel,
        kLevel,
        {"start", Parameter::kString, "always: every video gets new frames; key: after a key is pressed", "always", false, {"always", "key"}, {}, ""},
        {"known", Parameter::kString, "sizes of a result of device.presets as JSON: the presets become what was measured there", {}, false, {}, {}, ""}},
       set_up_player},
      {"player.restore", "Makes the files of a player what they were before player.setup.", true, {kPlayer}, restore_player},
      {"player.check",
       "Lets a player that is set up play a short clip without a window, and counts the new frames.",
       false,
       {kPlayer, {"seconds", Parameter::kNumber, "after which it is stopped", 180, false, {}, {}, "", 1, 3600}},
       check_player},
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
