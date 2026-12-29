// The functions of Native.kt: rife.cpp for bitmaps and hardware buffers of Android
#include <android/bitmap.h>
#include <android/hardware_buffer_jni.h>
#include <jni.h>
#include <rife.h>
#include <stdlib.h>
#include <string.h>

#define NATIVE(name) JNICALL Java_com_playeriv65_rife_Native_##name

typedef struct session {
  rife* engine;
  int width, height, level;
} session;

typedef struct picture {
  uint8_t* pixels;  // R, G, B, multiplied by the fourth, the opacity
  ptrdiff_t stride;
  int opaque;
} picture;

static void throw(JNIEnv * env, const char* type, const char* why) { (*env)->ThrowNew(env, (*env)->FindClass(env, type), why); }
static void fail(JNIEnv* env) {
  throw(env, rife_error_code() == RIFE_BAD_ARGUMENT ? "java/lang/IllegalArgumentException" : "java/lang/IllegalStateException", rife_error());
}

JNIEXPORT jstring NATIVE(missingGpu)(JNIEnv* env, jclass type) {
  const rife_gpu* const gpu = rife_gpu_count() > 0 ? rife_describe_gpu(0) : NULL;
  const char* const why = gpu ? gpu->missing : "no Vulkan";
  return why ? (*env)->NewStringUTF(env, why) : NULL;
}

JNIEXPORT jlong NATIVE(open)(JNIEnv* env, jclass type, jstring model, jstring cache, jstring level, jint width, jint height, jint given_width,
                             jint given_height, jint bits, jboolean bitmaps, jboolean warm_up) {
  rife_video video = {.width = width, .height = height, .given_width = given_width, .given_height = given_height, .bits = bits};
  if (bitmaps)
    video.rgb = 1, video.order = RIFE_RGBA;
  else
    video.subsample_x = video.subsample_y = 1;
  const char* const texts[] = {(*env)->GetStringUTFChars(env, model, NULL), (*env)->GetStringUTFChars(env, cache, NULL),
                               (*env)->GetStringUTFChars(env, level, NULL)};
  const rife_options options = {.model = texts[0], .cache = texts[1], .realtime = warm_up};
  session* s = calloc(1, sizeof(session));
  s->width = width, s->height = height, s->engine = rife_open(&options, &video);
  s->level = s->engine ? rife_find_level(s->engine, texts[2]).level : -1;
  (*env)->ReleaseStringUTFChars(env, model, texts[0]), (*env)->ReleaseStringUTFChars(env, cache, texts[1]);
  (*env)->ReleaseStringUTFChars(env, level, texts[2]);
  if (s->level >= 0) return (jlong)(intptr_t)s;
  fail(env), rife_close(s->engine), free(s);
  return 0;
}

JNIEXPORT void NATIVE(close)(JNIEnv* env, jobject self, jlong handle) {
  session* const s = (session*)(intptr_t)handle;
  rife_close(s->engine), free(s);
}

JNIEXPORT jboolean NATIVE(ready)(JNIEnv* env, jobject self, jlong handle) {
  const session* const s = (const session*)(intptr_t)handle;
  const int is = rife_level_ready(s->engine, s->level);
  if (is < 0) fail(env);
  return is > 0;
}

// The numbers of the frames: the colours of picture n are frame 2n, its opacity is frame 2n + 1
static rife_status between(const session* s, const picture p[3], const jlong id[2], int opacity, float t) {
  rife_frame f[2] = {{0}};
  for (int i = 0; i < 2; ++i) f[i] = (rife_frame){.id = 2 * (uint64_t)id[i] + opacity, .plane = {p[i].pixels}, .stride = {p[i].stride}, .full_range = 1};
  rife_output out = {.plane = {p[2].pixels}, .stride = {p[2].stride}};
  return rife_interpolate(s->engine, &f[0], &f[1], t, s->level, &out);
}

static int opaque(const session* s, const picture* p) {
  for (int y = 0; !p->opaque && y < s->height; ++y)
    for (int x = 0; x < s->width; ++x)
      if (p->pixels[y * p->stride + 4 * x + 3] != 255) return 0;
  return 1;
}

// The opacity gets a new frame of its own, as a grey picture. The colours are multiplied by it already, so they move in the same way
static rife_status add_opacity(const session* s, const picture p[3], const jlong id[2], float t) {
  const ptrdiff_t stride = 4 * (ptrdiff_t)s->width;
  uint8_t* const memory = malloc(3 * stride * s->height);
  if (!memory) return RIFE_FAILED;
  picture grey[3];
  for (int i = 0; i < 3; ++i) {
    grey[i] = (picture){memory + i * stride * s->height, stride, 0};
    for (int y = 0; i < 2 && y < s->height; ++y)
      for (int x = 0; x < s->width; ++x) memset(grey[i].pixels + y * stride + 4 * x, p[i].pixels[y * p[i].stride + 4 * x + 3], 4);
  }
  const rife_status status = between(s, grey, id, 1, t);
  for (int y = 0; !status && y < s->height; ++y)
    for (int x = 0; x < s->width; ++x) {
      uint8_t *const pixel = p[2].pixels + y * p[2].stride + 4 * x, alpha = grey[2].pixels[y * stride + 4 * x];
      for (int c = 0; c < 3; ++c)
        if (pixel[c] > alpha) pixel[c] = alpha;
      pixel[3] = alpha;
    }
  free(memory);
  return status;
}

JNIEXPORT void NATIVE(interpolate)(JNIEnv* env, jobject self, jlong handle, jobject first, jlong first_id, jobject second, jlong second_id, jfloat t,
                                   jobject out) {
  const session* const s = (const session*)(intptr_t)handle;
  const jobject bitmaps[] = {first, second, out};
  const jlong id[] = {first_id, second_id};
  picture p[3];
  int locked = 0;
  for (; locked < 3; ++locked) {
    AndroidBitmapInfo info;
    if (AndroidBitmap_getInfo(env, bitmaps[locked], &info) || AndroidBitmap_lockPixels(env, bitmaps[locked], (void**)&p[locked].pixels)) break;
    p[locked].stride = info.stride, p[locked].opaque = (info.flags & ANDROID_BITMAP_FLAGS_ALPHA_MASK) == ANDROID_BITMAP_FLAGS_ALPHA_OPAQUE;
  }
  const int all = locked == 3;
  rife_status status = all ? between(s, p, id, 0, t) : RIFE_OK;
  if (all && !status && !(opaque(s, &p[0]) && opaque(s, &p[1]))) status = add_opacity(s, p, id, t);
  while (locked) AndroidBitmap_unlockPixels(env, bitmaps[--locked]);
  if (!all) throw(env, "java/lang/IllegalArgumentException", "the pixels of a bitmap cannot be read");
  if (status) fail(env);
}

JNIEXPORT void NATIVE(interpolateBuffers)(JNIEnv* env, jobject self, jlong handle, jobject first, jlong first_id, jobject second, jlong second_id, jfloat t,
                                          jobject out) {
  const session* const s = (const session*)(intptr_t)handle;
  const rife_frame a = {.id = (uint64_t)first_id, .buffer = AHardwareBuffer_fromHardwareBuffer(env, first)};
  const rife_frame b = {.id = (uint64_t)second_id, .buffer = AHardwareBuffer_fromHardwareBuffer(env, second)};
  rife_output o = {.buffer = AHardwareBuffer_fromHardwareBuffer(env, out)};
  if (rife_interpolate(s->engine, &a, &b, t, s->level, &o)) fail(env);
}

// Only names an exception that nobody catches, in the last words of a program. The one of the runtime of C++ takes 138 KB; without a name that shows the raw
// one
char* __cxa_demangle(const char* name, char* out, size_t* size, int* status) { return NULL; }
