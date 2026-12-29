#include "sound.h"

#include <algorithm>
#include <cmath>
#include <cstdint>

#include "action.h"
#include "media.h"

namespace {

constexpr int kRate = 48000;
constexpr int64_t kBlock = 1024;  // samples, 21 ms
constexpr int64_t kReach = 384;   // the middle of a block may be this far from its time, 8 ms: a whole period of 63 Hz lies within
constexpr int kEvery = 4;         // of the samples, in the first look for a place

// Decoded sound from its beginning; silence behind its end. The ffmpeg that ships with RIFE Kit writes 24 bits, and `rawvideo` is its only format without a
// head
class Samples {
 public:
  Samples(const std::string& input, int stream, int channels)
      : channels_(channels),
        ffmpeg_({program("ffmpeg"), "-v", "error", "-i", input, "-map", "0:a:" + std::to_string(stream), "-af",
                 "aresample=" + std::to_string(kRate) + ":async=1:first_pts=0", "-c:a", "pcm_s24le", "-f", "rawvideo", "-"},
                Process::kClosed, Process::kPipe, Process::kInherit) {}

  // `count` samples of all channels from here on; valid until the next call. What lies more than a second before is forgotten
  const float* at(int64_t from, int64_t count) {
    while (first_ + size() < from + count) {
      const int64_t had = size();
      std::vector<uint8_t> bytes(static_cast<size_t>(kRate) * channels_ * 3);
      const auto got = static_cast<int64_t>(ffmpeg_.read(bytes.data(), bytes.size()) / 3 / channels_);
      data_.resize((had + kRate) * channels_);
      for (int64_t i = 0; i < got * channels_; ++i) {
        const uint8_t* const b = &bytes[3 * i];
        data_[had * channels_ + i] = static_cast<float>(static_cast<int32_t>(uint32_t{b[0]} << 8 | uint32_t{b[1]} << 16 | uint32_t{b[2]} << 24)) / 2147483648.F;
      }
      if (got < kRate && end_ < 0) end_ = first_ + had + got;
      if (const int64_t old = std::min(from - kRate - first_, size()); old > kRate) data_.erase(data_.begin(), data_.begin() + old * channels_), first_ += old;
    }
    return data_.data() + (from - first_) * channels_;
  }
  bool ended(int64_t at) const { return end_ >= 0 && at >= end_; }

 private:
  int64_t size() const { return static_cast<int64_t>(data_.size()) / channels_; }
  int channels_;
  Process ffmpeg_;
  std::vector<float> data_;
  int64_t first_ = 0, end_ = -1;  // of data_; of the sound, once it is known
};

std::vector<float> mixed(const float* samples, int64_t count, int channels) {
  std::vector<float> one(count);
  for (int64_t i = 0; i < count; ++i)
    for (int c = 0; c < channels; ++c) one[i] += samples[i * channels + c];
  return one;
}

// Where within kReach of `wanted` the sound is most like that from `next` on, by normalized correlation
int64_t most_alike(Samples& sound, int channels, int64_t next, int64_t wanted) {
  const int64_t first = std::max<int64_t>(wanted - kReach, 0), places = wanted + kReach - first + 1;
  const std::vector<float> like = mixed(sound.at(next, kBlock), kBlock, channels), all = mixed(sound.at(first, places + kBlock), places + kBlock, channels);
  int64_t found = wanted - first;
  const auto look = [&](int64_t from, int64_t to, int step) {
    double best = 0;
    for (int64_t p = std::max<int64_t>(from, 0); p < std::min(to, places); p += step) {
      double product = 0, energy = 1e-9;
      for (int64_t i = 0; i < kBlock; i += step) product += like[i] * all[p + i], energy += all[p + i] * all[p + i];
      if (product / std::sqrt(energy) > best) best = product / std::sqrt(energy), found = p;
    }
  };
  look(0, places, kEvery);
  look(found - kEvery + 1, found + kEvery, 1);
  return first + found;
}

}  // namespace

// WSOLA (Verhelst and Hermans, 1993): the sound goes on at its own speed until it is kReach away from its time, then it fades within a block to a place near
// that time where its wave goes on in the same way
void retime_sound(const std::string& input, int stream, int channels, const std::function<double(double)>& source, double to,
                  const std::vector<std::string>& codec, const std::string& output) {
  Samples sound(input, stream, channels);
  std::vector<std::string> write = {"-f", "f32le", "-ar", std::to_string(kRate), "-ac", std::to_string(channels), "-i", "pipe:0"};
  write.insert(write.end(), codec.begin(), codec.end());
  Sink sink(write, output);
  std::vector<uint8_t> bytes(kBlock * channels * sizeof(float));
  auto* const block = reinterpret_cast<float*>(bytes.data());
  int64_t next = 0;  // the sound goes on here
  for (int64_t n = 0; !cancelled(); ++n) {
    const double time = source(static_cast<double>(n * kBlock) / kRate), middle = source((static_cast<double>(n) + 0.5) * kBlock / kRate);
    const int64_t now = std::llround(time * kRate), wanted = std::max<int64_t>(std::llround(middle * kRate) - kBlock / 2, 0);
    sound.at(std::max(now, wanted), 1);
    if (time >= to || sound.ended(now)) break;
    if (!n) next = wanted;
    const int64_t place = std::abs(next - wanted) <= kReach ? next : most_alike(sound, channels, next, wanted);
    const int64_t first = std::min(place, next);
    const float* const samples = sound.at(first, std::max(place, next) - first + kBlock);
    for (int64_t i = 0; i < kBlock; ++i) {
      const double in = 0.5 - 0.5 * std::cos(3.14159265358979 * (static_cast<double>(i) + 0.5) / kBlock);
      for (int c = 0; c < channels; ++c) {
        const float a = samples[(next - first + i) * channels + c], b = samples[(place - first + i) * channels + c];
        block[i * channels + c] = static_cast<float>(a + in * (b - a));
      }
    }
    sink.write(bytes);
    next = place + kBlock;
  }
  sink.finish();
}
