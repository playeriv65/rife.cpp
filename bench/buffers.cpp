// Whether frames in buffers of Android (AHardwareBuffer) are those in memory: buffers <model.gguf>. What comes back, upright and turned; what is given, in a
// buffer that is larger than the frame, as decoders make them.
#include <android/hardware_buffer.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>

#include "rife.h"

#define NEED(x)                                                                                  \
  do {                                                                                           \
    if (!(x)) std::printf("error: line %d: " #x ": %s\n", __LINE__, rife_error()), std::exit(1); \
  } while (0)

struct Planes {  // 4:2:0, 8 bits
  int w, h;
  std::vector<uint8_t> y, u, v;
  Planes(int width, int height) : w(width), h(height), y(size_t{1} * w * h), u(y.size() / 4), v(y.size() / 4) {}
};
Planes picture(int w, int h, int moved) {  // smooth, with all colours
  Planes p(w, h);
  for (int y = 0; y < h; ++y)
    for (int x = 0; x < w; ++x) p.y[y * w + x] = static_cast<uint8_t>(126 + 100 * std::sin((x - moved) * 0.031) * std::cos(y * 0.043));
  for (int y = 0; y < h / 2; ++y)
    for (int x = 0; x < w / 2; ++x)
      p.u[y * w / 2 + x] = static_cast<uint8_t>(16 + 224 * x / (w / 2)), p.v[y * w / 2 + x] = static_cast<uint8_t>(16 + 224 * y / (h / 2));
  return p;
}
rife_frame frame(const Planes& p, uint64_t id) {
  rife_frame f = {};
  f.id = id, f.plane[0] = p.y.data(), f.plane[1] = p.u.data(), f.plane[2] = p.v.data(), f.stride[0] = p.w, f.stride[1] = f.stride[2] = p.w / 2;
  f.chroma_location = 1;  // in the middle of its pixels
  return f;
}
float at(const std::vector<uint8_t>& plane, int w, int h, float x, float y) {  // bilinear
  const float cx = std::clamp(x - 0.5f, 0.f, w - 1.f), cy = std::clamp(y - 0.5f, 0.f, h - 1.f), fx = cx - std::floor(cx), fy = cy - std::floor(cy);
  const int x0 = static_cast<int>(cx), y0 = static_cast<int>(cy), x1 = std::min(x0 + 1, w - 1), y1 = std::min(y0 + 1, h - 1);
  return (plane[y0 * w + x0] * (1 - fx) + plane[y0 * w + x1] * fx) * (1 - fy) + (plane[y1 * w + x0] * (1 - fx) + plane[y1 * w + x1] * fx) * fy;
}

constexpr uint32_t kYv12 = 0x32315659;  // HAL_PIXEL_FORMAT_YV12: Android's decoders on the processor give it
AHardwareBuffer* decoded(const Planes& p, int w, int h, uint32_t format = AHARDWAREBUFFER_FORMAT_Y8Cb8Cr8_420) {  // with something else around the frame
  AHardwareBuffer_Desc d = {};
  d.width = static_cast<uint32_t>(w), d.height = static_cast<uint32_t>(h), d.layers = 1, d.format = format;
  d.usage = AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE | AHARDWAREBUFFER_USAGE_CPU_WRITE_OFTEN;
  AHardwareBuffer* buffer = nullptr;
  NEED(!AHardwareBuffer_allocate(&d, &buffer));
  AHardwareBuffer_Planes to = {};
  if (__builtin_available(android 29, *))  // the lab loads this program on Android 9 too
    NEED(!AHardwareBuffer_lockPlanes(buffer, AHARDWAREBUFFER_USAGE_CPU_WRITE_OFTEN, -1, nullptr, &to));
  NEED(to.planeCount == 3);
  const std::vector<uint8_t>* const from[] = {&p.y, &p.u, &p.v};
  for (int i = 0; i < 3; ++i) {
    const int s = i ? 1 : 0;
    const AHardwareBuffer_Plane& plane = to.planes[i];
    for (int y = 0; y < h >> s; ++y)
      for (int x = 0; x < w >> s; ++x)
        static_cast<uint8_t*>(plane.data)[size_t{1} * y * plane.rowStride + size_t{1} * x * plane.pixelStride] =
            x < p.w >> s && y < p.h >> s ? (*from[i])[size_t{1} * y * (p.w >> s) + x] : 255;
  }
  AHardwareBuffer_unlock(buffer, nullptr);
  return buffer;
}
// The most by which the frame that comes back (rife_pass) is off the one that is in the buffer
int passed(rife* r, const Planes& p, AHardwareBuffer* buffer, uint64_t id) {
  Planes back(p.w, p.h);
  rife_output out = {};
  out.plane[0] = back.y.data(), out.plane[1] = back.u.data(), out.plane[2] = back.v.data(), out.stride[0] = p.w, out.stride[1] = out.stride[2] = p.w / 2;
  rife_frame f = {};
  f.id = id, f.buffer = buffer;
  NEED(!rife_pass(r, &f, &out));
  int most = 0;
  const std::vector<uint8_t>* const planes[][2] = {{&p.y, &back.y}, {&p.u, &back.u}, {&p.v, &back.v}};
  for (const auto& [x, y] : planes)
    for (size_t i = 0; i < x->size(); ++i) most = std::max(most, std::abs((*x)[i] - (*y)[i]));
  return most;
}
bool given(const char* model, int w, int h, int buffer_w, int buffer_h) {
  const rife_video video = {w, h, 8, 1, 1, 0, 0, 0, 0};
  rife_options options = {};
  options.model = model, options.cache = ".";
  rife* const r = rife_open(&options, &video);
  NEED(r);
  const Planes p = picture(w, h, 0);
  AHardwareBuffer* const buffer = decoded(p, buffer_w, buffer_h);
  const int most = passed(r, p, buffer, 1);
  std::printf("{\"given\": \"%dx%d in %dx%d\", \"largest_difference\": %d}\n", w, h, buffer_w, buffer_h, most);
  AHardwareBuffer_release(buffer), rife_close(r);
  return !most;
}

// Films from two decoders one after the other in one engine: their buffers have different layouts
bool layouts(const char* model) {
  const int w = 1280, h = 720;
  const rife_video video = {w, h, 8, 1, 1, 0, 0, 0, 0};
  rife_options options = {};
  options.model = model, options.cache = ".";
  rife* const r = rife_open(&options, &video);
  NEED(r);
  bool right = true;
  uint64_t id = 0;
  for (const uint32_t format : {uint32_t{AHARDWAREBUFFER_FORMAT_Y8Cb8Cr8_420}, kYv12, uint32_t{AHARDWAREBUFFER_FORMAT_Y8Cb8Cr8_420}}) {
    const Planes p = picture(w, h, 12 * static_cast<int>(++id));
    AHardwareBuffer* const buffer = decoded(p, w, h, format);
    const int most = passed(r, p, buffer, id);
    std::printf("{\"format\": \"0x%x\", \"largest_difference\": %d}\n", format, most);
    right &= !most;
    AHardwareBuffer_release(buffer);
  }
  rife_close(r);
  return right;
}

AHardwareBuffer* screen(int w, int h) {  // for an output
  AHardwareBuffer_Desc d = {};
  d.width = static_cast<uint32_t>(w), d.height = static_cast<uint32_t>(h), d.layers = 1, d.format = AHARDWAREBUFFER_FORMAT_R8G8B8A8_UNORM;
  d.usage = AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE | AHARDWAREBUFFER_USAGE_GPU_DATA_BUFFER | AHARDWAREBUFFER_USAGE_CPU_READ_OFTEN;
  AHardwareBuffer* buffer = nullptr;
  NEED(!AHardwareBuffer_allocate(&d, &buffer));
  return buffer;
}
struct Matrix {  // luma of red and of blue
  float red, blue;
};
constexpr Matrix kBt601 = {0.299f, 0.114f}, kBt709 = {0.2126f, 0.0722f};
// The most by which RGB in a buffer is off that of the planes
float difference(AHardwareBuffer* buffer, const Planes& planes, bool turned, bool full_range, Matrix m) {
  const int w = planes.w, h = planes.h;
  AHardwareBuffer_Desc d = {};
  AHardwareBuffer_describe(buffer, &d);
  void* pixels = nullptr;
  NEED(!AHardwareBuffer_lock(buffer, AHARDWAREBUFFER_USAGE_CPU_READ_OFTEN, -1, nullptr, &pixels));
  const float black = full_range ? 0 : 16, light = full_range ? 255 : 219, colour = full_range ? 255 : 224;
  float most = 0;
  for (int y = 0; y < h; ++y)
    for (int x = 0; x < w; ++x) {
      const float luma = (planes.y[y * w + x] - black) / light, cb = (at(planes.u, w / 2, h / 2, (x + 0.5f) / 2, (y + 0.5f) / 2) - 128) / colour,
                  cr = (at(planes.v, w / 2, h / 2, (x + 0.5f) / 2, (y + 0.5f) / 2) - 128) / colour;
      const float red = luma + 2 * (1 - m.red) * cr, blue = luma + 2 * (1 - m.blue) * cb, green = (luma - m.red * red - m.blue * blue) / (1 - m.red - m.blue);
      const size_t place = turned ? size_t{1} * x * d.stride + (h - 1 - y) : size_t{1} * y * d.stride + x;
      const uint8_t* const p = static_cast<const uint8_t*>(pixels) + 4 * place;
      const float wanted[] = {red, green, blue};
      for (int i = 0; i < 3; ++i) most = std::max(most, std::abs(p[i] - 255 * std::clamp(wanted[i], 0.f, 1.f)));
    }
  AHardwareBuffer_unlock(buffer, nullptr);
  return most;
}
// Films of either range one after the other in one engine, as an app plays them. Nobody has named the matrix of these buffers: Adreno's driver says BT.601
// then. Frames in memory are BT.709, also after such a buffer
bool ranges(const char* model) {
  const int w = 1920, h = 1080;
  const rife_video video = {w, h, 8, 1, 1, 0, 0, 0, 0};
  rife_options options = {};
  options.model = model, options.cache = ".";
  rife* const r = rife_open(&options, &video);
  NEED(r);
  const Planes p = picture(w, h, 0);
  AHardwareBuffer *const buffer = decoded(p, w, h), *const shown = screen(w, h);
  bool right = true;
  uint64_t id = 0;
  for (const auto& [full, from_memory] : {std::pair(0, false), {1, false}, {0, true}, {1, true}, {0, false}}) {
    rife_frame f = {};
    f.id = ++id, f.full_range = full, f.chroma_location = 1;
    if (from_memory)
      f.plane[0] = p.y.data(), f.plane[1] = p.u.data(), f.plane[2] = p.v.data(), f.stride[0] = p.w, f.stride[1] = f.stride[2] = p.w / 2;
    else
      f.buffer = buffer;
    rife_output out = {};
    out.buffer = shown;
    NEED(!rife_pass(r, &f, &out));
    const float most = difference(shown, p, false, full != 0, from_memory ? kBt709 : kBt601);
    std::printf("{\"full_range\": %d, \"from_memory\": %d, \"largest_difference\": %.2f}\n", full, from_memory, most);
    right &= most < 1;
  }
  AHardwareBuffer_release(buffer), AHardwareBuffer_release(shown), rife_close(r);
  return right;
}

int main(int argc, char** argv) {
  NEED(argc == 2);
  bool right = true;
  const int inputs[][4] = {{1920, 1080, 1920, 1080}, {1920, 1012, 1920, 1024}, {1916, 800, 1920, 816}};  // frame, buffer
  for (const auto& [w, h, buffer_w, buffer_h] : inputs) right &= given(argv[1], w, h, buffer_w, buffer_h);
  right &= layouts(argv[1]);
  right &= ranges(argv[1]);
  const int sizes[][4] = {{1920, 1080, 1920, 1080}, {3840, 2160, 2260, 1272}, {1280, 718, 1280, 718}};  // of the frames, of the output
  for (const auto& [from_w, from_h, w, h] : sizes) {
    const rife_video video = {w, h, 8, 1, 1, 0, from_w, from_h, 0};
    rife_options options = {};
    options.model = argv[1], options.cache = ".";
    rife* const r = rife_open(&options, &video);
    NEED(r);
    const Planes first = picture(from_w, from_h, 0), second = picture(from_w, from_h, 12);
    const rife_frame a = frame(first, 1), b = frame(second, 2);
    Planes made(w, h);
    rife_output memory = {};
    memory.plane[0] = made.y.data(), memory.plane[1] = made.u.data(), memory.plane[2] = made.v.data(), memory.stride[0] = w,
    memory.stride[1] = memory.stride[2] = w / 2;
    NEED(!rife_interpolate(r, &a, &b, 0.4f, 0, &memory));
    for (const bool turned : {false, true}) {
      AHardwareBuffer* const buffer = screen(turned ? h : w, turned ? w : h);
      rife_output out = {};
      out.buffer = buffer;
      NEED(!rife_interpolate(r, &a, &b, 0.4f, 0, &out));
      const float most = difference(buffer, made, turned, false, kBt709);
      AHardwareBuffer_release(buffer);
      std::printf("{\"buffer\": \"%dx%d%s\", \"largest_difference\": %.2f}\n", w, h, turned ? ", turned" : "", most);
      right &= most < 1;
    }
    rife_close(r);
  }
  return right ? 0 : 1;
}
