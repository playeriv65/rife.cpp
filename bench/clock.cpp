// Whether the GPU of an Android phone stays at the clock that rife_options.gpu_megahertz asks for, also after another program has used it: clock <model.gguf>
// [MHz]. The other program is a second process that works at the clock that its driver wants. Prints ms per new frame, and fails if ours come as fast as its.
#include <sys/wait.h>
#include <unistd.h>

#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <thread>
#include <vector>

#include "rife.h"

#define NEED(x)                                                                                  \
  do {                                                                                           \
    if (!(x)) std::printf("error: line %d: " #x ": %s\n", __LINE__, rife_error()), std::exit(1); \
  } while (0)

constexpr int kWidth = 1920, kHeight = 1080, kFrames = 100;
constexpr double kSlower = 1.4;  // 700 of 1200 MHz: 1.7

struct Engine {
  Engine(const char* model, int megahertz) {
    rife_options options = {};
    options.model = model, options.gpu_megahertz = megahertz, options.cache = ".";
    rife_video video = {};
    video.width = kWidth, video.height = kHeight, video.bits = 8, video.subsample_x = video.subsample_y = 1;
    rife = rife_open(&options, &video);
    NEED(rife);
    level = rife_find_level(rife, "720/4").level;
    NEED(level >= 0);
    work(0);
  }
  ~Engine() { rife_close(rife); }
  // Mean ms of a new frame, one every `pace` ms
  double work(int pace) {
    double sum = 0;
    auto next = std::chrono::steady_clock::now();
    for (int i = 0; i < kFrames; ++i, ++id) {
      std::this_thread::sleep_until(next += std::chrono::milliseconds(pace));
      const rife_frame a = frame(id), b = frame(id + 1);
      rife_output out = {};
      out.plane[0] = result.data(), out.plane[1] = result.data() + kWidth * kHeight, out.plane[2] = result.data() + kWidth * kHeight * 5 / 4;
      out.stride[0] = kWidth, out.stride[1] = out.stride[2] = kWidth / 2;
      NEED(rife_interpolate(rife, &a, &b, .5f, level, &out) == RIFE_OK);
      sum += out.milliseconds;
    }
    return sum / kFrames;
  }

 private:
  rife_frame frame(uint64_t n) const {
    rife_frame f = {};
    f.id = n, f.plane[0] = pixels.data(), f.plane[1] = pixels.data() + kWidth * kHeight, f.plane[2] = pixels.data() + kWidth * kHeight * 5 / 4;
    f.stride[0] = kWidth, f.stride[1] = f.stride[2] = kWidth / 2;
    return f;
  }
  struct rife* rife = nullptr;
  int level = 0;
  uint64_t id = 1;
  std::vector<uint8_t> pixels = std::vector<uint8_t>(kWidth * kHeight * 3 / 2, 128), result = pixels;
};

int main(int argc, char** argv) {
  if (argc < 2) return std::printf("usage: clock <model.gguf> [MHz]\n"), 2;
  int start[2], answer[2];
  NEED(!pipe(start) && !pipe(answer));
  const pid_t other = fork();  // before either has opened the GPU
  if (!other) {
    char go;
    NEED(read(start[0], &go, 1) == 1);
    const double ms = Engine(argv[1], 0).work(0);
    return write(answer[1], &ms, sizeof(ms)) != sizeof(ms);
  }
  Engine ours(argv[1], argc > 2 ? std::atoi(argv[2]) : 700);
  constexpr int kPace = 25;  // the GPU rests between two frames, but never long enough to sleep, which would repair a lost limit
  const double before = ours.work(kPace);
  NEED(write(start[1], "", 1) == 1);
  int status = -1;
  while (!waitpid(other, &status, WNOHANG)) ours.work(kPace);
  double full = 0;
  NEED(!status && read(answer[0], &full, sizeof(full)) == sizeof(full));
  ours.work(kPace);
  const double after = ours.work(kPace);
  const bool right = before > kSlower * full && after > kSlower * full;
  std::printf("the other program %.1f ms; ours before it %.1f, after it %.1f: %s\n", full, before, after, right ? "ok" : "FAILED, the clock is not kept");
  return !right;
}
