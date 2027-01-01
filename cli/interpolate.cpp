#include "interpolate.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <filesystem>
#include <future>
#include <map>
#include <thread>

#include "../src/core/compare.h"
#include "../src/core/halves.h"
#include "network.h"
#include "pictures.h"
#include "rife.h"
#include "sound.h"

namespace {

int chroma_location_of(const Video& v) {
  const char* const names[] = {"left", "center", "topleft", "top", "bottomleft", "bottom"};
  for (int i = 0; i < 6; ++i)
    if (v.chroma_location == names[i]) return i;
  return 0;
}

// White on paper: in HDR as bright as ITU-R BT.2408 has it, 203 cd/m2
int white_of(const Video& v) {
  const double signal = v.transfer == "smpte2084" ? 0.58 : v.transfer == "arib-std-b67" ? 0.75 : 1;
  return static_cast<int>(v.range == "pc" ? signal * ((1 << v.bits) - 1) : (16 + 219 * signal) * (1 << (v.bits - 8)));
}

// A line two pixels wide between the halves
void draw_line(const rife_video& v, int white, uint8_t* picture) {
  rife_output o{};
  planes(v, picture, o);
  for (int i = 0; i < 3; ++i) {
    const int sub_x = i ? v.subsample_x : 0, sub_y = i ? v.subsample_y : 0, h = (v.height + sub_y) >> sub_y, value = i ? 1 << (v.bits - 1) : white;
    for (int y = 0; y < h; ++y)
      for (int x = middle(v) >> sub_x; x < (middle(v) + 2) >> sub_x; ++x) {
        uint8_t* const at = static_cast<uint8_t*>(o.plane[i]) + y * o.stride[i];
        if (v.bits > 8)
          reinterpret_cast<uint16_t*>(at)[x] = static_cast<uint16_t>(value);
        else
          at[x] = static_cast<uint8_t>(value);
      }
  }
}

// The network for the frames of one job
class Between {
 public:
  // right: Job::right
  Between(const Computing& c, const rife_video& kind, int full_range, int chroma_location, const std::string& right = "")
      : kind_(kind),
        full_range_(full_range),
        chroma_location_(chroma_location),
        network_(c, kind_, false),
        backend_(c.backend),
        level_(network_.level(c.level)),
        beside_(right == "dis"    ? 1
                : right == "memc" ? 2
                                  : 0) {}

  // Whether there is anything to compute between them
  bool moves(const Picture& a, const Picture& b) const {
    const rife_frame fa = frame(a), fb = frame(b);
    return rife_motion_of(rife_compare(&kind_, &fa, &fb)) == RIFE_MOVES;
  }
  // What computes: the level and the device, by their names
  Json described() const {
    const int gpu = network_.gpu();
    return Json().add("level", network_.name(level_)).add("device", described_gpu(backend_, gpu).name).add("processor", gpu == RIFE_PROCESSOR);
  }
  std::shared_ptr<const Picture> at(const Picture& a, const Picture& b, double t, int outputs) const {
    auto out = std::make_shared<Picture>();
    out->data.resize(a.data.size());
    rife_output o{};
    planes(kind_, out->data.data(), o);
    network_.interpolate(frame(a), frame(b), t, level_, outputs, o, beside_);
    return out;
  }
  // `made` with a line in the middle; the film: with the right half of `plain`
  std::shared_ptr<const Picture> halved(const Picture& made, const Picture& plain, int white) const {
    auto out = std::make_shared<Picture>(made);
    if (!beside_) {
      rife_output o{};
      planes(kind_, out->data.data(), o);
      const rife_frame from = frame(plain);
      take_right_half(kind_, from.plane, from.stride, o);
    }
    draw_line(kind_, white, out->data.data());
    return out;
  }

 private:
  rife_frame frame(const Picture& p) const {
    rife_frame f{};
    f.id = p.number;
    planes(kind_, p.data.data(), f);
    f.full_range = full_range_, f.chroma_location = chroma_location_;
    return f;
  }
  rife_video kind_;
  int full_range_, chroma_location_;
  Interpolator network_;
  std::string backend_;
  int level_, beside_;
};

// Sound that goes with the picture at its changing speed, in files of its own beside the result until that is complete
class Retimed {
 public:
  std::vector<std::string> files;
  Retimed() = default;
  Retimed(const Retimed&) = delete;
  Retimed& operator=(const Retimed&) = delete;
  ~Retimed() {
    std::error_code none;
    for (const std::string& f : files) std::filesystem::remove(std::filesystem::u8path(f), none);
  }
  void make(const Job& job) {
    const bool pcm = job.choice.encoder.codec == "prores";
    for (size_t i = 0; i < job.video.sound.size(); ++i) {
      files.push_back(job.output + ".sound" + std::to_string(i) + ".mka");
      retime_sound(
          job.input, static_cast<int>(i), job.video.channels[i], [&](double t) { return job.from + job.curve.source(t); }, job.to,
          pcm ? std::vector<std::string>{"-c:a", "pcm_s24le"} : std::vector<std::string>{"-c:a", "aac", "-b:a", "192k"}, files.back());
    }
  }
};

// lead: how long the sound is heard before the first picture
std::vector<std::string> encode_command(const Job& job, const Choice& choice, double lead, const std::vector<std::string>& sounds) {
  const Video& v = job.video;
  const bool prores = choice.encoder.codec == "prores";
  const std::string end = end_of(job.output);
  std::vector<std::string> c = {"-f",         "rawvideo",    "-pix_fmt", v.pixels(), "-video_size", std::to_string(v.width) + 'x' + std::to_string(v.height),
                                "-framerate", job.fps.text()};
  const auto add = [&](std::vector<std::string> more) { c.insert(c.end(), more.begin(), more.end()); };
  const auto tags = [&](const std::string& range) {
    if (!range.empty()) add({"-color_range", range});
    if (!v.matrix.empty()) add({"-colorspace", v.matrix});
    if (!v.primaries.empty()) add({"-color_primaries", v.primaries});
    if (!v.transfer.empty()) add({"-color_trc", v.transfer});
    if (!v.chroma_location.empty()) add({"-chroma_sample_location", v.chroma_location});
  };
  // Programs that edit want PCM and may refuse the rest. What is PCM already stays as it is, unless its speed changes
  const auto keep_sound = [&] {
    add({"-c:a", "copy"});
    for (size_t i = 0; job.editing && i < v.sound.size(); ++i)
      if (v.sound[i].rfind("pcm_s", 0) && v.sound[i].rfind("pcm_f", 0)) add({"-c:a:" + std::to_string(i), "pcm_s24le"});
  };
  tags(v.range);
  if (choice.hdr) add(v.hdr);
  add({"-itsoffset", Json(lead).text(), "-i", "pipe:0", "-i", job.input});
  for (const std::string& s : sounds) add({"-i", s});
  add({"-map", "0:v"});
  if (!job.retimed) {
    add({"-map", "1:a?", "-map_chapters", "1", "-c", "copy"});
    keep_sound();
    if (holds_subtitles(v, end)) add({"-map", "1:s?"});
    if (end == ".mkv") add({"-map", "1:t?"});
  } else {  // subtitles and chapters would come at the wrong time
    add({"-map_chapters", "-1"});
    if (job.sound == "keep") add({"-map", "1:a?"}), keep_sound();
    for (size_t i = 0; i < sounds.size(); ++i) {
      const std::string n = std::to_string(i);
      add({"-map", std::to_string(i + 2) + ":a", "-c:a:" + n, "copy", "-map_metadata:s:a:" + n, "1:s:a:" + n});
    }
  }
  add({"-map_metadata", "1"});
  add(choice.encoder.options(v, !job.right.empty()));
  add({"-pix_fmt", choice.pixels});
  if (!job.right.empty() && end == ".mkv") add({"-cluster_time_limit", "200", "-flush_packets", "1"});  // RIFE Kit plays it while it is written
  const bool full = prores && v.range == "pc";  // ProRes cannot say so, and players would take it for the usual range
  if (full) add({"-vf", "scale=in_range=pc:out_range=tv"});
  tags(full ? "tv" : v.range);
  return c;
}

using Clock = std::chrono::steady_clock;
double seconds_since(Clock::time_point t) { return std::chrono::duration<double>(Clock::now() - t).count(); }

}  // namespace

Json interpolate(const Job& job, const Run& run) {
  const Video& v = job.video;
  const double rate = job.fps.value();
  NewRate times(v.fps, v.grid, v.tick, job.fps, job.curve, job.from, job.to);
  int64_t frames = times.expected(v.duration_s);
  const Choice& choice = job.choice;
  const std::vector<std::string> lost = not_kept(v, choice, end_of(job.output));
  if (!lost.empty() && run.not_kept && !run.dry_run) run.not_kept(lost);
  const Between between(job.computing, {v.width, v.height, v.bits, v.subsample_x, v.subsample_y, 0, 0, 0, 0}, v.range == "pc", chroma_location_of(v),
                        job.right);

  Json result = between.described();
  const auto report = [&](double size_mb) {
    result.add("output", job.output)
        .add("frames", frames)
        .add("fps", rate)
        .add("duration_s", Json::hundredths(static_cast<double>(frames) / rate))
        .add("codec", choice.encoder.codec)
        .add("encoder", choice.encoder.name)
        .add("not_kept", Json::Array(lost.begin(), lost.end()))
        .add("size_mb", size_mb);
  };
  if (run.dry_run) {
    // Two frames of the video, computed a few times: the encoder usually works beside the network and is not the slower one
    Source source(job.input, v);
    const std::shared_ptr<const Picture> a = source.next(), b = source.next();
    double each = 0;
    if (a && b) {
      between.at(*a, *b, 0.5, 1);
      const Clock::time_point from = Clock::now();
      for (int i = 1; i <= 4; ++i) between.at(*a, *b, i / 5., 4);
      each = seconds_since(from) / 4;
    }
    // The frames that lie between two of the video, if its frames all last the same time
    int64_t made = 0;
    for (int64_t n = 0; n < frames; ++n) {
      const double from = job.curve.source(static_cast<double>(n) / rate), place = (job.from + from) * v.fps.value(),
                   between = 1 / v.fps.value() / job.curve.speed(from);
      made += shown_at(0, between, (place - std::floor(place)) * between) == Shown::kNew;
    }
    const double longer = static_cast<double>(frames) / rate / v.duration_s;
    // 422 HQ has 220 Mbit/s at 1920 x 1080 and 29.97 frames per second, others go by the video
    report(choice.encoder.codec == "prores" ? 220. / 8 / 29.97 * v.width * v.height / (1920 * 1080) * static_cast<double>(frames)
                                            : v.size_mb * longer * std::sqrt(rate / v.fps.value() * longer));
    return result.add("expected_s", Json::hundredths(static_cast<double>(made) * each + v.duration_s / 20));
  }

  Source source(job.input, v);
  std::shared_ptr<const Picture> a, b;
  const auto read = [&] {
    a = b, b = source.next();
    b ? times.add(b->time) : times.end();
  };
  read();
  if (!b) throw Error("input_unreadable", job.input + " has no frame that ffmpeg can decode");
  Retimed sound;
  if (job.retimed && job.sound != "keep" && job.sound != "none") sound.make(job);
  Sink sink(encode_command(job, choice, times.lead(), sound.files), job.output);

  // Output frames in their order, computed by up to three threads: one copies in, one computes, one copies out
  std::deque<std::future<std::shared_ptr<const Picture>>> made;
  int64_t written = 0;
  Clock::time_point begin;  // when the first one was there: kernels are compiled before that
  const auto write_oldest = [&] {
    sink.write(made.front().get()->data);
    made.pop_front();
    if (!written) begin = Clock::now();
    const double done = std::min(1., static_cast<double>(++written) / static_cast<double>(std::max<int64_t>(frames, 1)));
    const double each = seconds_since(begin) / static_cast<double>(std::max<int64_t>(written - 1, 1));
    run.progress(done, written < 10 ? -1 : each * static_cast<double>(std::max<int64_t>(frames - written, 0)));
  };
  const int white = white_of(v);
  bool compared = false, moves = false;  // a and b
  int64_t n = 0;
  for (; !cancelled(); ++n) {
    for (; times.wants(n); compared = false) read();
    const std::optional<Position> at = times.at(n);
    if (!at) break;
    const double t = at->t;
    Shown what = times.shown(t);
    if (what == Shown::kNew && !compared) moves = between.moves(*a, *b), compared = true;
    if (what == Shown::kNew && !moves) what = Shown::kFirst;
    const bool compute = what == Shown::kNew;
    std::shared_ptr<const Picture> shown = what == Shown::kSecond ? b : a;
    // `plain` is the nearest frame, b in the middle: files round times, so that the middle can be a little before 0.5
    made.push_back(std::async(compute ? std::launch::async : std::launch::deferred,
                              [&, a, b, t, compute, outputs = times.beside(n), shown = std::move(shown), plain = t < 0.45 ? a : b] {
                                const std::shared_ptr<const Picture> frame = compute ? between.at(*a, *b, t, outputs) : shown;
                                return job.right.empty() ? frame : between.halved(*frame, *plain, white);
                              }));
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

void interpolate(const PictureJob& job, const Run& run) {
  const Image one = read_picture(job.inputs[0]);
  const Between between(job.computing, {one.width, one.height, 8, 0, 0, 1, 0, 0, 0}, 1, 0);

  using Reading = std::shared_future<std::shared_ptr<const Picture>>;
  std::map<size_t, Reading> pictures;  // each is read once
  const auto picture = [&](size_t i) {
    Reading& r = pictures[i];
    if (!r.valid())
      r = std::async(std::launch::async, [&, i] {
        Image image = read_picture(job.inputs[i]);
        if (image.width != one.width || image.height != one.height) throw Error("input_unreadable", job.inputs[i] + " has another size than " + job.inputs[0]);
        return std::make_shared<const Picture>(Picture{i, 0, std::move(image.planes)});
      });
    return r;
  };

  // One thread per output: most of the time goes into reading and writing files. The library lets the earliest one compute first
  const size_t threads = std::clamp(std::thread::hardware_concurrency(), 2U, 16U);
  std::deque<std::future<void>> working;
  const Clock::time_point begin = Clock::now();
  size_t n = 0;
  const auto finish_oldest = [&] {
    working.front().get();
    const PictureJob::Output& o = job.outputs[n - working.size()];
    working.pop_front();
    if (run.finished) run.finished(job.inputs[o.first] + ' ' + job.inputs[o.first + 1] + ' ' + std::to_string(o.t) + " -> " + o.file);
    const double done = static_cast<double>(n - working.size()) / static_cast<double>(job.outputs.size());
    run.progress(done, seconds_since(begin) * (1 - done) / done);
  };
  while (n < job.outputs.size() && !cancelled()) {
    const PictureJob::Output& o = job.outputs[n];
    const int outputs = new_frames_beside(static_cast<int64_t>(n++), [&](int64_t m) {
      const bool there = m < static_cast<int64_t>(job.outputs.size());
      return there ? std::optional<Position>({static_cast<int64_t>(job.outputs[m].first), job.outputs[m].t}) : std::nullopt;
    });
    pictures.erase(pictures.begin(), pictures.lower_bound(o.first));
    working.push_back(std::async(std::launch::async, [&, outputs, a = picture(o.first), b = picture(o.first + 1)] {
      const std::shared_ptr<const Picture>&x = a.get(), &y = b.get();
      const Shown what = shown_at(0, 1, o.t);
      const bool kept = what == Shown::kFirst || (job.cuts && !between.moves(*x, *y));
      const std::shared_ptr<const Picture> shown = what == Shown::kSecond ? y : kept ? x : between.at(*x, *y, o.t, outputs);
      write_picture(o.file, {one.width, one.height, shown->data}, job.webp_quality);
    }));
    if (working.size() == threads) finish_oldest();
  }
  while (!working.empty()) finish_oldest();
}
