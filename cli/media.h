// Videos read, written and described by ffmpeg and ffprobe, which run as programs of their own.
#pragma once
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "process.h"

std::string program(const char* name);  // ffmpeg or ffprobe: RIFE_FFMPEG and its folder, beside this program, in the folders of PATH; throws ffmpeg_missing
std::string own_folder();

struct Fraction {
  int64_t num = 0, den = 1;
  double value() const { return static_cast<double>(num) / static_cast<double>(den); }
  std::string text() const { return std::to_string(num) + '/' + std::to_string(den); }
};
bool parse(const std::string& s, Fraction& f);  // 60, 59.94, 24000/1001

struct Video {  // the first video stream of a file
  std::string codec;
  int width, height;  // as shown: rotated, square pixels
  int bits;
  int subsample_x, subsample_y;
  Fraction fps;   // mean
  Fraction grid;  // the frames' times are multiples of 1 / grid, unless the durations are arbitrary
  double tick;    // times are rounded to this
  double duration_s, size_mb;
  int64_t frames;  // counted from duration and rate where the file does not say
  bool sound;
  double sound_kbps;
  std::string range, matrix, primaries, transfer, chroma_location;  // as ffmpeg names them, empty: not said
  std::string pixels() const;                                       // ffmpeg's name of its planar format
};
void require_file(const std::string& input);  // throws input_missing
Video probe(const std::string& input);

struct Picture {
  uint64_t number;            // in the video
  double time;                // seconds
  std::vector<uint8_t> data;  // planes behind each other, rows without gaps
};

// The frames of a video in the order they are shown. Reads ahead in a thread of its own.
class Source {
 public:
  Source(const std::string& input, const Video& video);
  ~Source();
  std::shared_ptr<const Picture> next();  // null at the end; throws ffmpeg_failed

 private:
  void read();
  Video video_;
  Process ffmpeg_;
  std::mutex mutex_;
  std::condition_variable change_;
  std::deque<std::shared_ptr<const Picture>> ready_;
  std::deque<double> times_;
  bool ended_ = false, no_more_times_ = false, closing_ = false;
  std::string errors_;
  std::thread times_thread_, frames_thread_;
};

struct Encoder {
  std::string codec, name;
  bool hardware;
  std::vector<std::string> options(const std::string& quality, const Video& video) const;  // quality: high, medium, low
};
const std::vector<Encoder>& encoders();  // the known ones, the preferred one of every codec first
bool works(const Encoder& e, const std::string& pixels, int width, int height);

struct Choice {
  Encoder encoder;
  std::string pixels;
};
// The first encoder on this computer for the codec and pixel format; else with 8 bits, 4:2:0; else, if `other` is allowed, for another codec. Throws no_encoder
Choice choose_encoder(const std::string& codec, const Video& video, bool other);

// A run of ffmpeg that writes a file: under another name until it is complete
class Sink {
 public:
  // `arguments` between `ffmpeg` and the output file; takes frames if `raw`
  Sink(std::vector<std::string> arguments, const std::string& output, bool raw);
  ~Sink();  // removes the unfinished file
  void write(const std::vector<uint8_t>& frame);
  void finish();                   // throws ffmpeg_failed, disk_full, output_unwritable
  bool position(double& seconds);  // not raw: how far the run is; waits for the next report, false at the end

 private:
  [[noreturn]] void fail();
  std::string output_, part_;
  Process ffmpeg_;
  bool raw_;
  std::string errors_;
  std::thread errors_thread_;
  bool finished_ = false;
};
