#include "interpolate.h"

#include <chrono>
#include <cmath>
#include <future>

#include "../src/core/compare.h"
#include "rife.h"

namespace {

int matrix_of(const Video& v) {  // ITU-T H.273
  if (v.matrix == "bt709") return 1;
  if (v.matrix == "smpte170m" || v.matrix == "bt470bg") return 6;
  if (v.matrix.rfind("bt2020", 0) == 0) return 9;
  return v.height > 576 ? 1 : 6;
}

int chroma_location_of(const Video& v) {
  const char* const names[] = {"left", "center", "topleft", "top", "bottomleft", "bottom"};
  for (int i = 0; i < 6; ++i)
    if (v.chroma_location == names[i]) return i;
  return 0;
}

template <class Out, class Bytes>
void planes(const Video& v, Bytes* data, Out& out) {
  const ptrdiff_t sample = v.bits > 8 ? 2 : 1, half_w = (v.width + v.subsample_x) >> v.subsample_x, half_h = (v.height + v.subsample_y) >> v.subsample_y;
  out.stride[0] = v.width * sample, out.stride[1] = out.stride[2] = half_w * sample;
  out.plane[0] = data, out.plane[1] = data + out.stride[0] * v.height, out.plane[2] = static_cast<Bytes*>(out.plane[1]) + out.stride[1] * half_h;
}

// The network for one video, and the two frames that the next output frames lie between
class Network {
 public:
  Network(const Job& job) : video_(job.video), kind_{job.video.width, job.video.height, job.video.bits, job.video.subsample_x, job.video.subsample_y} {
    const rife_options options{job.model.c_str(), job.gpu, 0, nullptr};
    r_ = rife_open(&options, &kind_);
    if (!r_) {
      const int why = rife_error_code();
      throw Error(why == RIFE_BAD_MODEL   ? "model_missing"
                  : why == RIFE_NO_DEVICE ? "no_device"
                                          : "device_failed",
                  rife_error(), why == RIFE_FAILED ? kFailed : kNotRun);
    }
    level_ = job.level < 0 ? rife_levels(r_) - 1 : job.level;
  }
  ~Network() { rife_close(r_); }
  Network(const Network&) = delete;
  Network& operator=(const Network&) = delete;

  // Whether there is anything to compute between them
  bool moves(const Picture& a, const Picture& b) const {
    const rife_frame fa = frame(a), fb = frame(b);
    const rife_change c = rife_compare(&kind_, &fa, &fb);
    return c.cut <= kCut && c.brightest >= kSame;
  }
  std::shared_ptr<const Picture> between(const Picture& a, const Picture& b, double t) const {
    auto out = std::make_shared<Picture>();
    out->data.resize(a.data.size());
    const rife_frame fa = frame(a), fb = frame(b);
    rife_output o{};
    planes(video_, out->data.data(), o);
    if (rife_interpolate(r_, &fa, &fb, static_cast<float>(t), level_, &o)) throw Error("device_failed", rife_error());
    return out;
  }

 private:
  rife_frame frame(const Picture& p) const {
    rife_frame f{};
    f.id = p.number;
    planes(video_, p.data.data(), f);
    f.matrix = matrix_of(video_), f.full_range = video_.range == "pc", f.chroma_location = chroma_location_of(video_);
    return f;
  }
  const Video& video_;
  rife_video kind_;
  rife* r_;
  int level_;
};

std::vector<std::string> encode_command(const Job& job, const Choice& choice, double start) {
  const Video& v = job.video;
  const bool slow = job.slowdown != 1;
  std::vector<std::string> c = {"-f",         "rawvideo",    "-pix_fmt", v.pixels(), "-video_size", std::to_string(v.width) + 'x' + std::to_string(v.height),
                                "-framerate", job.fps.text()};
  const auto add = [&](std::vector<std::string> more) { c.insert(c.end(), more.begin(), more.end()); };
  const auto tags = [&] {
    if (!v.range.empty()) add({"-color_range", v.range});
    if (!v.matrix.empty()) add({"-colorspace", v.matrix});
    if (!v.primaries.empty()) add({"-color_primaries", v.primaries});
    if (!v.transfer.empty()) add({"-color_trc", v.transfer});
    if (!v.chroma_location.empty()) add({"-chroma_sample_location", v.chroma_location});
  };
  tags();
  add({"-itsoffset", Json(start * job.slowdown).text(), "-i", "pipe:0", "-i", job.input, "-map", "0:v"});
  if (!slow) {
    add({"-map", "1:a?", "-map", "1:s?", "-map", "1:t?", "-map_chapters", "1", "-c", "copy"});
  } else if (job.sound != "none" && v.sound) {  // subtitles and chapters would come at the wrong time
    add({"-map", "1:a?", "-map_chapters", "-1"});
    if (job.sound == "keep") {
      add({"-c:a", "copy"});
    } else {
      std::string filter;
      const int halves = static_cast<int>(std::log2(job.slowdown));  // one atempo goes down to 0.5
      for (int i = 0; i < halves; ++i) filter += "atempo=0.5,";
      add({"-af", filter + "atempo=" + Json(std::pow(2, halves) / job.slowdown).text(), "-c:a", "aac", "-b:a", "192k"});
    }
  }
  add({"-map_metadata", "1"});
  add(choice.encoder.options("high", v));
  add({"-pix_fmt", choice.pixels});
  tags();
  return c;
}

using Clock = std::chrono::steady_clock;
double seconds_since(Clock::time_point t) { return std::chrono::duration<double>(Clock::now() - t).count(); }

}  // namespace

Json interpolate(const Job& job, const Run& run) {
  const Video& v = job.video;
  const double duration = v.duration_s * job.slowdown, rate = job.fps.value();
  int64_t frames = std::llround(duration * rate);
  const Choice choice = choose_encoder(v.codec, v, true);
  const Network network(job);

  Json result;
  const auto report = [&](double size_mb) {
    result.add("output", job.output)
        .add("frames", frames)
        .add("fps", rate)
        .add("duration_s", static_cast<double>(frames) / rate)
        .add("codec", choice.encoder.codec)
        .add("size_mb", size_mb);
  };
  if (run.dry_run) {
    // Two frames of the video, computed a few times: the encoder usually works beside the network and is not the slower one
    Source source(job.input, v);
    const std::shared_ptr<const Picture> a = source.next(), b = source.next();
    double each = 0;
    if (a && b) {
      network.between(*a, *b, 0.5);
      const Clock::time_point from = Clock::now();
      for (int i = 1; i <= 4; ++i) network.between(*a, *b, i / 5.);
      each = seconds_since(from) / 4;
    }
    const double made = static_cast<double>(frames) * std::max(0., 1 - v.fps.value() / job.slowdown / rate);
    report(v.size_mb * job.slowdown * std::sqrt(rate / v.fps.value() * job.slowdown));
    return result.add("expected_s", made * each + v.duration_s / 20);
  }

  Source source(job.input, v);
  std::shared_ptr<const Picture> a = source.next(), b = source.next();
  if (!a) throw Error("input_unreadable", job.input + " has no frame that ffmpeg can decode");
  const double start = a->time;
  Sink sink(encode_command(job, choice, start), job.output, true);

  // Output frames in their order, computed by up to three threads: one copies in, one computes, one copies out
  std::deque<std::future<std::shared_ptr<const Picture>>> made;
  int64_t written = 0;
  const Clock::time_point begin = Clock::now();
  const auto write_oldest = [&] {
    sink.write(made.front().get()->data);
    made.pop_front();
    const double done = std::min(1., static_cast<double>(++written) / static_cast<double>(std::max<int64_t>(frames, 1)));
    run.progress(done, written < 10 ? -1 : seconds_since(begin) * (1 - done) / done);
  };
  bool compared = false, moves = false;  // a and b
  int64_t n = 0;
  for (; !cancelled(); ++n) {
    const double time = start + static_cast<double>(n) / rate / job.slowdown;
    while (b && b->time <= time + 1e-6) a = b, b = source.next(), compared = false;
    if (!b && time >= a->time + 1 / v.fps.value() - 1e-6) break;
    constexpr double kNear = 1e-3;
    const double t = b ? (time - a->time) / (b->time - a->time) : 0;
    if (t > kNear && !compared) moves = network.moves(*a, *b), compared = true;
    const bool compute = t > kNear && t < 1 - kNear && moves;
    std::shared_ptr<const Picture> shown = t >= 1 - kNear && moves ? b : a;
    made.push_back(compute ? std::async(std::launch::async, [&network, a, b, t] { return network.between(*a, *b, t); })
                           : std::async(std::launch::deferred, [shown = std::move(shown)] { return shown; }));
    if (made.size() > 3) write_oldest();
  }
  while (!made.empty() && !cancelled()) write_oldest();
  made.clear();
  sink.finish();
  run.progress(1, 0);
  frames = n;
  report(probe(job.output).size_mb);
  return result;
}
