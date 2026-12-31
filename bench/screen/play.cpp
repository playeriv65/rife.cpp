// A video on the screen of an Android phone at 60 Hz: its decoder's buffers and those of the library go straight to the display. Nothing is installed:
// Show.java makes the layer. Called by show.sh, which build.sh writes.
#include <android/data_space.h>
#include <android/hardware_buffer.h>
#include <android/surface_control.h>
#include <android/surface_control_jni.h>
#include <android/sync.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <jni.h>
#include <media/NdkImageReader.h>
#include <media/NdkMediaCodec.h>
#include <media/NdkMediaExtractor.h>
#include <poll.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <ctime>
#include <deque>
#include <fstream>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "../../src/core/times.h"
#include "rife.h"

namespace {

const char* const kUsage = R"(show.sh <video.mp4> <seconds> <frames per second> [options]     without a model: the video as it is, frame by frame
  --model <file>     new frames so that there are 60 per second
  --level <level>    speed of the model for playback, by number, 0 is the fastest, or by name, 720-5; default: the best one
  --network <lines>  rife_options.network_height
  --height <lines>   the frames are scaled down to this many; a phone's screen has fewer than a 4K video
  --mhz <n>          rife_options.gpu_megahertz
  --again            60 per second without the network, what these pictures cost by themselves: with --model a copy of the frame before in place of every new
                     one, without it the buffer of the decoder once more
  --jumps <n>        then so many jumps in the video, each until the first new frame after it is there, and the library closed and opened again
  --unturned         the display controller cannot turn the new frames: the system's GPU does it, as a player would that draws them itself
Per source frame: ms from its turn until the new frames after it are there; late: more than its time. screen: ms from one picture to the next one there)";

#define NEED(x)                                                    \
  do {                                                             \
    if (!(x)) {                                                    \
      std::printf("error: line %d: " #x "\n", __LINE__), _exit(1); \
    }                                                              \
  } while (0)

using Clock = std::chrono::steady_clock;  // CLOCK_MONOTONIC, as the display's times
int64_t now() { return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now().time_since_epoch()).count(); }

struct Frame {
  AImage* image = nullptr;
  AHardwareBuffer* buffer = nullptr;
  uint64_t id = 0;
  Frame() = default;
  Frame(const Frame&) = delete;
  Frame& operator=(const Frame&) = delete;
  ~Frame() {
    if (image) AImage_delete(image);
  }
};
using Shared = std::shared_ptr<Frame>;

class Decoder {  // the video from the start again and again
 public:
  Decoder(const std::string& path, int fps) : file_(open(path.c_str(), O_RDONLY)), video_(AMediaExtractor_new()) {
    struct stat s = {};
    NEED(file_ >= 0 && !fstat(file_, &s) && !AMediaExtractor_setDataSourceFd(video_, file_, 0, s.st_size));
    AMediaFormat* f = AMediaExtractor_getTrackFormat(video_, 0);
    AMediaExtractor_selectTrack(video_, 0);
    const char* kind = nullptr;
    NEED(AMediaFormat_getString(f, AMEDIAFORMAT_KEY_MIME, &kind) && AMediaFormat_getInt32(f, AMEDIAFORMAT_KEY_WIDTH, &width) &&
         AMediaFormat_getInt32(f, AMEDIAFORMAT_KEY_HEIGHT, &height));
    AMediaFormat_getInt64(f, AMEDIAFORMAT_KEY_DURATION, &length_);
    AMediaFormat_setInt32(f, AMEDIAFORMAT_KEY_OPERATING_RATE, fps);
    constexpr uint64_t kUse = AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE | AHARDWAREBUFFER_USAGE_COMPOSER_OVERLAY;
    NEED(!AImageReader_newWithUsage(width, height, AIMAGE_FORMAT_PRIVATE, kUse, 14, &reader_));
    ANativeWindow* window = nullptr;
    NEED(!AImageReader_getWindow(reader_, &window));
    codec_ = AMediaCodec_createDecoderByType(kind);
    NEED(codec_ && !AMediaCodec_configure(codec_, f, window, nullptr, 0) && !AMediaCodec_start(codec_));
    thread_ = std::thread([this] { run(); });
  }
  Decoder(const Decoder&) = delete;
  Decoder& operator=(const Decoder&) = delete;
  ~Decoder() {
    {
      const std::lock_guard<std::mutex> lock(mutex_);
      stop_ = true;
    }
    change_.notify_all(), thread_.join(), ready_.clear();
    AMediaCodec_stop(codec_), AMediaCodec_delete(codec_), AMediaExtractor_delete(video_), close(file_);
  }
  Shared next() {
    std::unique_lock<std::mutex> lock(mutex_);
    NEED(change_.wait_for(lock, std::chrono::seconds(10), [&] { return jump_ < 0 && !ready_.empty(); }));
    Shared f = ready_.front();
    ready_.pop_front(), change_.notify_all();
    return f;
  }
  void jump(double to) {  // 0 to 1: a place of the video
    const std::lock_guard<std::mutex> lock(mutex_);
    jump_ = static_cast<int64_t>(to * static_cast<double>(length_)), change_.notify_all();
  }
  int width = 0, height = 0;

 private:
  // What is on its way out of the decoder is thrown away
  void jump_now(int& coming) {
    AMediaCodec_flush(codec_);
    for (int tries = 0; coming && tries < 200; ++tries) {
      AImage* old = nullptr;
      if (AImageReader_acquireNextImage(reader_, &old))
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
      else
        AImage_delete(old), --coming;
    }
    const std::lock_guard<std::mutex> lock(mutex_);
    AMediaExtractor_seekTo(video_, jump_, AMEDIAEXTRACTOR_SEEK_CLOSEST_SYNC);
    ready_.clear(), jump_ = -1;
  }
  void run() {
    constexpr size_t kAhead = 4;
    uint64_t id = 0;
    int64_t begin = 0, last = 0;  // us
    bool jumps = false;
    for (int coming = 0;;) {
      {
        std::unique_lock<std::mutex> lock(mutex_);
        change_.wait(lock, [&] { return stop_ || jump_ >= 0 || ready_.size() < kAhead; });
        if (stop_) return;
        jumps = jump_ >= 0;
      }
      if (jumps) jump_now(coming);
      const ssize_t in = AMediaCodec_dequeueInputBuffer(codec_, 0);
      if (in >= 0) {
        size_t room = 0;
        uint8_t* to = AMediaCodec_getInputBuffer(codec_, in, &room);
        ssize_t bytes = AMediaExtractor_readSampleData(video_, to, room);
        if (bytes < 0) {
          AMediaExtractor_seekTo(video_, 0, AMEDIAEXTRACTOR_SEEK_CLOSEST_SYNC);
          begin = last + 40000, bytes = AMediaExtractor_readSampleData(video_, to, room);
        }
        NEED(bytes >= 0 && static_cast<size_t>(bytes) <= room);
        const int64_t t = begin + AMediaExtractor_getSampleTime(video_);
        last = std::max(last, t);
        NEED(!AMediaCodec_queueInputBuffer(codec_, in, 0, bytes, t, 0));
        AMediaExtractor_advance(video_);
      }
      AMediaCodecBufferInfo info;
      const ssize_t out = AMediaCodec_dequeueOutputBuffer(codec_, &info, 4000);
      if (out >= 0) AMediaCodec_releaseOutputBuffer(codec_, out, true), ++coming;
      for (auto f = std::make_shared<Frame>(); coming && !AImageReader_acquireNextImage(reader_, &f->image); f = std::make_shared<Frame>()) {
        --coming;
        NEED(!AImage_getHardwareBuffer(f->image, &f->buffer));
        f->id = ++id;
        const std::lock_guard<std::mutex> lock(mutex_);
        ready_.push_back(f), change_.notify_all();
      }
    }
  }
  int file_;
  AMediaExtractor* video_;
  AImageReader* reader_ = nullptr;
  AMediaCodec* codec_ = nullptr;
  std::mutex mutex_;
  std::condition_variable change_;
  std::deque<Shared> ready_;
  bool stop_ = false;
  int64_t length_ = 0, jump_ = -1;  // us; where to, or not at all
  std::thread thread_;
};

class Screen {  // the video lies on its side, as wide as the phone is long
 public:
  Screen(ASurfaceControl* layer, int screen_w, int screen_h, int w, int h) : layer_(layer) {
    const int across = std::min(screen_w, screen_h * h / w), along = across * w / h;
    to_ = {(screen_w - across) / 2, (screen_h - along) / 2, (screen_w + across) / 2, (screen_h + along) / 2};
    thread_ = std::thread([this] { collect(); });
  }
  Screen(const Screen&) = delete;
  Screen& operator=(const Screen&) = delete;
  ~Screen() { stop_ = true, thread_.join(); }

  void show(AHardwareBuffer* b, Shared keep, int64_t when) {  // a buffer in landscape is turned by the system
    AHardwareBuffer_Desc d;
    AHardwareBuffer_describe(b, &d);
    const bool ours = d.format == AHARDWAREBUFFER_FORMAT_R8G8B8A8_UNORM;
    const int colours = ADATASPACE_STANDARD_BT709 | ADATASPACE_TRANSFER_SMPTE_170M | (ours ? ADATASPACE_RANGE_FULL : ADATASPACE_RANGE_LIMITED);
    ASurfaceTransaction* t = ASurfaceTransaction_create();
    ASurfaceTransaction_setBuffer(t, layer_, b, -1);
    ASurfaceTransaction_setBufferDataSpace(t, layer_, static_cast<ADataSpace>(colours));
    ASurfaceTransaction_setBufferTransparency(t, layer_, ASURFACE_TRANSACTION_TRANSPARENCY_OPAQUE);
    ASurfaceTransaction_setGeometry(t, layer_, {0, 0, static_cast<int>(d.width), static_cast<int>(d.height)}, to_,
                                    d.width > d.height ? ANATIVEWINDOW_TRANSFORM_ROTATE_90 : ANATIVEWINDOW_TRANSFORM_IDENTITY);
    ASurfaceTransaction_setDesiredPresentTime(t, when);
    ASurfaceTransaction_setFrameRate(t, layer_, 60, ANATIVEWINDOW_FRAME_RATE_COMPATIBILITY_FIXED_SOURCE);  // as a player for films does
    struct Sent {
      Screen* screen;
      Shared keep;
    };
    ASurfaceTransaction_setOnComplete(t, new Sent{this, std::move(keep)}, [](void* context, ASurfaceTransactionStats* stats) {
      const std::unique_ptr<Sent> sent(static_cast<Sent*>(context));
      Screen& s = *sent->screen;
      const std::lock_guard<std::mutex> lock(s.mutex_);
      const int fence = ASurfaceTransactionStats_getPresentFenceFd(stats);
      if (fence >= 0) s.fences_.push_back(fence);
      s.shown_.push_back(std::move(sent->keep));  // the display may still read the two last ones
      if (s.shown_.size() > 2) s.shown_.pop_front();
    });
    ASurfaceTransaction_apply(t), ASurfaceTransaction_delete(t);
  }
  Times gaps(double longest) {  // since the last call
    const std::lock_guard<std::mutex> lock(mutex_);
    Times t;
    for (const double ms : gaps_) t.add(ms, longest);
    gaps_.clear();
    return t;
  }

 private:
  void collect() {
    for (int64_t last = 0; !stop_;) {
      std::this_thread::sleep_for(std::chrono::milliseconds(100));
      std::vector<int> fences;
      {
        const std::lock_guard<std::mutex> lock(mutex_);
        fences.swap(fences_);
      }
      for (const int f : fences) {
        pollfd p = {f, POLLIN, 0};
        poll(&p, 1, 1000);
        if (struct sync_file_info* i = sync_file_info(f)) {
          const int64_t at = i->num_fences ? static_cast<int64_t>(sync_get_fence_info(i)->timestamp_ns) : 0;
          const std::lock_guard<std::mutex> lock(mutex_);
          if (last && at > last) gaps_.push_back(static_cast<double>(at - last) / 1e6);
          last = std::max(at, last);
          sync_file_info_free(i);
        }
        close(f);
      }
    }
  }
  ASurfaceControl* layer_;
  ARect to_;
  std::mutex mutex_;
  std::vector<int> fences_;
  std::deque<Shared> shown_;
  std::vector<double> gaps_;
  std::atomic<bool> stop_{false};
  std::thread thread_;
};

std::string text(const Times& t) {
  char s[200];
  std::snprintf(s, sizeof(s), R"("count": %zu, "mean_ms": %.2f, "p90_ms": %.2f, "p95_ms": %.2f, "p99_ms": %.2f, "max_ms": %.2f, "late": %d)", t.ms.size(),
                t.mean(), at_share(t.ms, 0.9), at_share(t.ms, 0.95), at_share(t.ms, 0.99), at_share(t.ms, 1), static_cast<int>(t.late));
  return s;
}

struct Options {
  std::string video, model, level;
  double seconds = 0;
  int fps = 0, network = 0, height = 0, mhz = 0, jumps = 0;
  bool turned = true, again = false;

  explicit Options(const std::vector<std::string>& a) {
    if (a.size() < 3) std::printf("%s\n", kUsage), _exit(1);
    video = a[0], seconds = std::stod(a[1]), fps = std::stoi(a[2]);
    for (size_t i = 3; i < a.size(); ++i) {
      if (a[i] == "--unturned") {
        turned = false;
        continue;
      }
      if (a[i] == "--again") {
        again = true;
        continue;
      }
      NEED(i + 1 < a.size());
      const std::string &o = a[i], &v = a[++i];
      if (o == "--model") {
        model = v;
        continue;
      }
      if (o == "--level") {
        level = v;
        continue;
      }
      int* const to = o == "--network" ? &network : o == "--height" ? &height : o == "--mhz" ? &mhz : o == "--jumps" ? &jumps : nullptr;
      if (!to) std::printf("error: what is %s?\n%s\n", o.c_str(), kUsage), _exit(1);
      *to = std::stoi(v);
    }
  }
};

int play(ASurfaceControl* layer, int screen_w, int screen_h, const Options& o) {
  Decoder decoder(o.video, o.fps);
  const int h = o.height ? o.height : decoder.height, w = o.height ? decoder.width * h / decoder.height / 2 * 2 : decoder.width;
  rife* r = nullptr;
  std::vector<AHardwareBuffer*> buffers(12);
  int level = 0;
  const auto open_library = [&] {
    const rife_video v = {w, h, 8, 1, 1, 0, decoder.width, decoder.height, 0};
    rife_options ro = {};
    ro.model = o.model.c_str(), ro.network_height = o.network, ro.gpu_megahertz = o.mhz, ro.realtime = 1, ro.cache = ".";
    r = rife_open(&ro, &v);
    if (!r) std::printf("error: %s\n", rife_error()), _exit(1);
    const bool named = o.level.find_first_not_of("0123456789") != std::string::npos;
    level = o.level.empty() ? rife_levels(r) - 1 : named ? rife_find_level(r, o.level.c_str()).level : std::stoi(o.level);
  };
  if (!o.model.empty()) {
    open_library();
    for (AHardwareBuffer*& b : buffers) {
      const auto across = static_cast<uint32_t>(o.turned ? h : w), down = static_cast<uint32_t>(o.turned ? w : h);
      constexpr uint64_t kUse = AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE | AHARDWAREBUFFER_USAGE_GPU_DATA_BUFFER | AHARDWAREBUFFER_USAGE_COMPOSER_OVERLAY;
      const AHardwareBuffer_Desc d = {across, down, 1, AHARDWAREBUFFER_FORMAT_R8G8B8A8_UNORM, kUse, 0, 0, 0};
      NEED(!AHardwareBuffer_allocate(&d, &b));
    }
  }
  Screen screen(layer, screen_w, screen_h, w, h);
  Shared frame = decoder.next(), next = decoder.next();
  const auto between = [&](float t, AHardwareBuffer* to) {
    rife_frame a = {}, b = {};
    rife_output out = {};
    a.id = frame->id, a.buffer = frame->buffer, b.id = next->id, b.buffer = next->buffer, out.buffer = to;
    if (o.again ? rife_pass(r, &a, &out) : rife_interpolate(r, &a, &b, t, level, &out)) std::printf("error: %s\n", rife_error()), _exit(1);
  };
  if (r)
    for (const float t : {0.2f, 0.4f, 0.4f}) between(t, buffers[0]);  // compiles the kernels

  const bool sixty = r || o.again;
  const double source = 1e9 / o.fps, output = 1e9 / 60;  // ns
  const int64_t start = now() + 200000000, delay = static_cast<int64_t>(2 * source);
  Times work;
  std::clock_t cpu = std::clock();
  int64_t shown = 0, line = now();
  for (int64_t n = 0; n < static_cast<int64_t>(o.seconds * o.fps); ++n) {
    const double at = static_cast<double>(n) * source;
    const int64_t turn = start + static_cast<int64_t>(at);
    std::this_thread::sleep_until(Clock::time_point(std::chrono::nanoseconds(turn)));
    if (!sixty) screen.show(frame->buffer, frame, start + delay + static_cast<int64_t>(std::ceil(at / output) * output));
    for (; sixty && static_cast<double>(shown) * output < at + source - 1000; ++shown) {
      const double t = (static_cast<double>(shown) * output - at) / source;
      const int64_t when = start + delay + static_cast<int64_t>(static_cast<double>(shown) * output);
      AHardwareBuffer* const to = buffers[shown % static_cast<int64_t>(buffers.size())];
      const bool is_new = r && t > 0.01;
      if (is_new) between(static_cast<float>(t), to);
      is_new ? screen.show(to, nullptr, when) : screen.show(frame->buffer, frame, when);
    }
    work.add(static_cast<double>(now() - turn) / 1e6, source / 1e6);
    frame = next, next = decoder.next();
    if ((n + 1) % (10 * o.fps)) continue;
    double up = 0;
    std::ifstream("/proc/uptime") >> up;
    const double s = static_cast<double>(now() - line) / 1e9;
    std::printf("{\"play\": \"%d%s\", \"level\": \"%s\", \"s\": %d, %s, \"cpu_ms_per_s\": %.1f, \"screen\": {%s}, \"uptime\": [%.1f, %.1f]}\n", o.fps,
                !sixty    ? ""
                : o.again ? " again to 60"
                          : " to 60",
                r ? rife_level_name(r, level) : "", static_cast<int>((n + 1) / o.fps), text(work).c_str(),
                static_cast<double>(std::clock() - cpu) * 1e3 / CLOCKS_PER_SEC / s, text(screen.gaps(sixty ? 25 : 1500. / o.fps)).c_str(), up - s, up);
    work = Times(), cpu = std::clock(), line = now();
  }
  for (int i = 0; r && i < o.jumps; ++i) {
    const int64_t begin = now();
    decoder.jump((i * 7 % 10 + 0.5) / 10);  // forwards and back
    frame = decoder.next(), next = decoder.next();
    between(0.5F, buffers[i % 2]);
    std::printf("{\"jump_ms\": %.1f}\n", static_cast<double>(now() - begin) / 1e6);
    screen.show(buffers[i % 2], nullptr, now());
    std::this_thread::sleep_for(std::chrono::milliseconds(300));
  }
  if (r && o.jumps) {
    const int64_t begin = now();
    rife_close(r), open_library(), between(0.5F, buffers[0]);
    std::printf("{\"opened_again_ms\": %.1f}\n", static_cast<double>(now() - begin) / 1e6);
  }
  std::this_thread::sleep_for(std::chrono::milliseconds(200));
  frame = next = nullptr;
  rife_close(r);
  return 0;
}

}  // namespace

extern "C" JNIEXPORT jint JNICALL Java_Show_play(JNIEnv* env, jclass, jobject layer, jint screen_w, jint screen_h, jobjectArray args) {
  setvbuf(stdout, nullptr, _IOLBF, 0);
  std::vector<std::string> words;
  for (int i = 0; i < env->GetArrayLength(args); ++i) {
    auto* const s = static_cast<jstring>(env->GetObjectArrayElement(args, i));
    const char* c = env->GetStringUTFChars(s, nullptr);
    words.emplace_back(c), env->ReleaseStringUTFChars(s, c);
  }
  if (void* binder = dlopen("libbinder_ndk.so", RTLD_NOW))  // the decoder calls back
    if (const auto f = reinterpret_cast<void (*)()>(dlsym(binder, "ABinderProcess_startThreadPool"))) f();
  return play(ASurfaceControl_fromJava(env, layer), screen_w, screen_h, Options(words));
}
