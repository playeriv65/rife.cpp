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

#include "../src/core/new_rate.h"
#include "process.h"

std::string program(const char* name);  // ffmpeg or ffprobe: RIFE_FFMPEG and its folder, beside this program, in the folders of PATH; throws ffmpeg_missing
std::string own_program();              // its file
std::string own_folder();

enum class DolbyVision {
  kNone,
  kBeside,  // its data lie beside a picture that others show as HDR10, HLG or SDR
  kAlone,   // the picture has colours of its own (IPT-PQ-c2) and is wrong without the data: profile 5, and 10 and 20 with compatibility 0
};

struct Video {  // the first video stream of a file
  std::string codec;
  int width, height;  // as shown: rotated, square pixels
  int depth;          // bits per sample in the file
  int bits;           // the same as it is read: 8, 10, 12 or 16
  int subsample_x, subsample_y;
  bool alpha;
  bool converted;  // from RGB or gray, to the matrix and range below
  Fraction fps;    // mean
  Fraction grid;   // the frames' times are multiples of 1 / grid, unless the durations are arbitrary
  double tick;     // times are rounded to this
  double duration_s, size_mb;
  int64_t frames;                                                   // counted from duration and rate where the file does not say
  std::vector<std::string> sound, subtitles;                        // codecs of the streams
  std::vector<int> channels;                                        // of the sound
  std::string range, matrix, primaries, transfer, chroma_location;  // as ffmpeg names them, empty: not said
  std::vector<std::string> hdr;  // mastering display and MaxCLL / MaxFALL, as options of ffmpeg for its input; empty: not said, or no HDR
  bool hdr10_plus;               // it has data for every scene, which no encoder here is given
  DolbyVision dolby_vision;      // the same
  std::string pixels() const;    // ffmpeg's name of its planar format
};
void require_file(const std::string& input);  // throws input_missing
Video probe(const std::string& input);

struct Picture {
  uint64_t number;            // in the video
  double time;                // seconds, as the file has it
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
  // compared: the loss must not be seen in a comparison, and players step back through it
  std::vector<std::string> options(const Video& video, bool compared = false) const;
};

struct Choice {
  Encoder encoder;
  std::string pixels;
  bool hdr;  // this ffmpeg takes Video::hdr
};
// What this computer encodes the result with; `end` is that of its file. Editing formats, and all with `editing`, become ProRes 422 HQ. Else the codec of the
// video or the next one that keeps the depth, 10 bits for everything above 8, ProRes if there is none, which may need `.mov`; 8 bits only where nothing else is
// left. Throws no_encoder
Choice choose_encoder(const Video& video, bool editing, const std::string& end, bool may_become_mov);
// What of the video the result will not have: alpha, 4:4:4 or 4:2:2, 12 bit, HDR metadata, HDR10+, Dolby Vision, subtitles
std::vector<std::string> not_kept(const Video& video, const Choice& choice, const std::string& end);
bool holds_subtitles(const Video& video, const std::string& end);
std::string end_of(const std::string& file);  // .mp4, in small letters

// A run of ffmpeg that writes a file: under another name until it is complete
class Sink {
 public:
  // `arguments` between `ffmpeg` and the output file
  Sink(std::vector<std::string> arguments, const std::string& output);
  ~Sink();  // removes the unfinished file
  void write(const std::vector<uint8_t>& frame);
  void finish();  // throws ffmpeg_failed, disk_full, output_unwritable

 private:
  [[noreturn]] void fail();
  std::string output_, part_;
  Process ffmpeg_;
  std::string errors_;
  std::thread errors_thread_;
  bool finished_ = false;
};
