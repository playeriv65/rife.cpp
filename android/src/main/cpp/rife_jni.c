// The functions of Native.kt: rife.cpp for bitmaps and hardware buffers of Android
#ifdef __ANDROID__
#define EGL_EGLEXT_PROTOTYPES
#define GL_GLEXT_PROTOTYPES
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>
#include <GLES2/gl2ext.h>
#endif
#include <android/bitmap.h>
#include <android/hardware_buffer_jni.h>
#ifdef __ANDROID__
#include <android/log.h>
#endif
#include <jni.h>
#include <rife.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define NATIVE(name) JNICALL Java_com_playeriv65_rife_Native_##name

typedef struct session {
  rife* engine;
  int width, height, level, on_processor;
} session;

static void throw(JNIEnv * env, const char* type, const char* why) { (*env)->ThrowNew(env, (*env)->FindClass(env, type), why); }
static void fail(JNIEnv* env) {
  throw(env, rife_error_code() == RIFE_BAD_ARGUMENT ? "java/lang/IllegalArgumentException" : "java/lang/IllegalStateException", rife_error());
}

// What computes where nobody has chosen, as Rife.Device counts: 0 a GPU, 1 the processor; -1: nothing here can. With ask_gpu false Vulkan is not even loaded
JNIEXPORT jint NATIVE(best)(JNIEnv* env, jclass type, jboolean ask_gpu) {
  const int gpu = ask_gpu ? rife_best_gpu() : RIFE_PROCESSOR;
  const rife_gpu* const found = gpu >= 0 ? rife_describe_gpu(gpu) : NULL;
  if (found && !found->missing) return 0;
  const rife_gpu* const processor = rife_describe_gpu(RIFE_PROCESSOR);
  return processor && !processor->missing ? 1 : -1;
}

// Why the processor cannot, NULL if it can
JNIEXPORT jstring NATIVE(missingProcessor)(JNIEnv* env, jclass type) {
  const rife_gpu* const processor = rife_describe_gpu(RIFE_PROCESSOR);
  const char* const why = processor ? processor->missing : rife_error();
  return why ? (*env)->NewStringUTF(env, why) : NULL;
}

// Whether the failure of a GPU leaves the processor to try: not where the model or the call is at fault
static int processor_instead(void) {
  const rife_status why = rife_error_code();
  const rife_gpu* const processor = rife_describe_gpu(RIFE_PROCESSOR);
  return why != RIFE_BAD_ARGUMENT && why != RIFE_BAD_MODEL && processor && !processor->missing;
}

JNIEXPORT jlong NATIVE(open)(JNIEnv* env, jclass type, jstring model, jstring cache, jstring level, jstring npu_wait, jint width, jint height, jint given_width,
                             jint given_height, jint bits, jboolean rgba, jboolean on_processor, jboolean chosen_here) {
  rife_video video = {.width = width, .height = height, .given_width = given_width, .given_height = given_height, .bits = bits};
  if (rgba)
    video.rgb = 1, video.order = RIFE_RGBA;
  else
    video.subsample_x = video.subsample_y = 1;
  const char* const texts[] = {(*env)->GetStringUTFChars(env, model, NULL), (*env)->GetStringUTFChars(env, cache, NULL),
                               (*env)->GetStringUTFChars(env, level, NULL), (*env)->GetStringUTFChars(env, npu_wait, NULL)};
  const int gpu = on_processor ? RIFE_PROCESSOR : rife_best_gpu();
  rife_options options = {.model = texts[0], .cache = texts[1], .npu_wait = texts[3], .gpu = on_processor || gpu >= 0 ? gpu : 0};
  session* s = calloc(1, sizeof(session));
  s->width = width, s->height = height, s->engine = rife_open_sized(&options, sizeof(options), &video);
  if (!s->engine && chosen_here && !on_processor && processor_instead()) {  // such as a wrong test picture, which only the model can show
#ifdef __ANDROID__
    __android_log_print(ANDROID_LOG_WARN, "rife", "the processor computes: %s", rife_error());
#else
    fprintf(stderr, "rife: the processor computes: %s\n", rife_error());
#endif
    options.gpu = RIFE_PROCESSOR, s->engine = rife_open_sized(&options, sizeof(options), &video);
  }
  s->on_processor = options.gpu == RIFE_PROCESSOR;
  // Without a wish the best picture on a GPU, and on the processor what takes a fraction of the time of it
  const char* const wanted = *texts[2] ? texts[2] : s->on_processor ? "balanced" : "quality";
  s->level = s->engine ? rife_find_level(s->engine, wanted).level : -1;
  (*env)->ReleaseStringUTFChars(env, model, texts[0]), (*env)->ReleaseStringUTFChars(env, cache, texts[1]);
  (*env)->ReleaseStringUTFChars(env, level, texts[2]), (*env)->ReleaseStringUTFChars(env, npu_wait, texts[3]);
  if (s->level >= 0) return (jlong)(intptr_t)s;
  fail(env), rife_close(s->engine), free(s);
  return 0;
}

JNIEXPORT jboolean NATIVE(onProcessor)(JNIEnv* env, jobject self, jlong handle) { return ((const session*)(intptr_t)handle)->on_processor; }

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

// A picture of the samples that the engine takes, all alike: the opacity of a picture as a grey one
static uint8_t* grey(const session* s, const uint8_t* pixels, ptrdiff_t stride) {
  uint8_t* const out = malloc(4 * (size_t)s->width * s->height);
  for (int y = 0; out && y < s->height; ++y)
    for (int x = 0; x < s->width; ++x) memset(out + 4 * (y * (size_t)s->width + x), pixels ? pixels[y * stride + 4 * x + 3] : 255, 4);
  return out;
}

static int opaque(const session* s, const uint8_t* pixels, ptrdiff_t stride) {
  for (int y = 0; y < s->height; ++y)
    for (int x = 0; x < s->width; ++x)
      if (pixels[y * stride + 4 * x + 3] != 255) return 0;
  return 1;
}

static rife_status prepare(const session* s, const uint8_t* pixels, ptrdiff_t stride, jlong id) {
  const rife_frame f = {.id = (uint64_t)id, .plane = {pixels}, .stride = {stride}, .full_range = 1};
  return rife_prepare(s->engine, &f, s->level);
}

// Pixels of a bitmap, with 8 bits per channel and the size of the session. NULL: an exception
static uint8_t* lock(JNIEnv* env, jobject bitmap, AndroidBitmapInfo* info) {
  void* pixels = NULL;
  if (!AndroidBitmap_getInfo(env, bitmap, info) && !AndroidBitmap_lockPixels(env, bitmap, &pixels)) return pixels;
  throw(env, "java/lang/IllegalArgumentException", "the pixels of a bitmap cannot be read");
  return NULL;
}

JNIEXPORT jboolean NATIVE(prepare)(JNIEnv* env, jobject self, jlong handle, jobject bitmap, jlong id) {
  const session* const s = (const session*)(intptr_t)handle;
  AndroidBitmapInfo info;
  uint8_t* const pixels = lock(env, bitmap, &info);
  if (!pixels) return 0;
  const int whole = (info.flags & ANDROID_BITMAP_FLAGS_ALPHA_MASK) == ANDROID_BITMAP_FLAGS_ALPHA_OPAQUE || opaque(s, pixels, info.stride);
  rife_status status = prepare(s, pixels, info.stride, id);
  uint8_t* const opacity = whole ? NULL : grey(s, pixels, info.stride);
  AndroidBitmap_unlockPixels(env, bitmap);
  if (!status && !whole) status = opacity ? prepare(s, opacity, 4 * (ptrdiff_t)s->width, id + 1) : RIFE_FAILED;
  free(opacity);
  if (status) fail(env);
  return whole;
}

JNIEXPORT void NATIVE(release)(JNIEnv* env, jobject self, jlong handle, jlong id) {
  const session* const s = (const session*)(intptr_t)handle;
  rife_release(s->engine, (uint64_t)id), rife_release(s->engine, (uint64_t)id + 1);
}

JNIEXPORT jboolean NATIVE(follows)(JNIEnv* env, jobject self, jlong handle, jlong first, jboolean first_opaque, jlong second, jboolean second_opaque) {
  rife* const engine = ((const session*)(intptr_t)handle)->engine;
  const rife_frame a = {.id = (uint64_t)first}, b = {.id = (uint64_t)second};
  rife_change colour, opacity = {0};
  rife_status status = rife_compare_on_gpu(engine, &a, &b, &colour);
  if (!status && !first_opaque && !second_opaque) {
    const rife_frame from = {.id = (uint64_t)first + 1}, to = {.id = (uint64_t)second + 1};
    status = rife_compare_on_gpu(engine, &from, &to, &opacity);
  }
  if (status) return fail(env), 0;
  const rife_motion motion = rife_motion_of(colour);
  if (motion != RIFE_STILL) return motion == RIFE_MOVES;
  return rife_motion_of(opacity) != RIFE_STILL || first_opaque != second_opaque;
}

JNIEXPORT void NATIVE(interpolate)(JNIEnv* env, jobject self, jlong handle, jlong first, jboolean first_opaque, jlong second, jboolean second_opaque, jfloat t,
                                   jint outputs, jobject out) {
  const session* const s = (const session*)(intptr_t)handle;
  AndroidBitmapInfo info;
  uint8_t* const pixels = lock(env, out, &info);
  if (!pixels) return;
  const rife_frame a = {.id = (uint64_t)first}, b = {.id = (uint64_t)second};
  rife_output o = {.plane = {pixels}, .stride = {info.stride}};
  rife_status status = rife_interpolate_one_of(s->engine, &a, &b, t, s->level, outputs, &o);
  if (!status &&
      !(first_opaque && second_opaque)) {  // the opacity gets a new frame of its own. The colours are multiplied by it already and move in the same way
    const ptrdiff_t stride = 4 * (ptrdiff_t)s->width;
    uint8_t *const alpha = malloc(stride * s->height), *const full = first_opaque || second_opaque ? grey(s, NULL, 0) : NULL;
    const rife_frame white = {.id = (uint64_t)1 << 62, .plane = {full}, .stride = {stride}, .full_range = 1};
    const rife_frame from = {.id = (uint64_t)first + 1}, to = {.id = (uint64_t)second + 1};
    o = (rife_output){.plane = {alpha}, .stride = {stride}};
    status = alpha ? rife_interpolate_one_of(s->engine, first_opaque ? &white : &from, second_opaque ? &white : &to, t, s->level, outputs, &o) : RIFE_FAILED;
    for (int y = 0; !status && y < s->height; ++y)
      for (int x = 0; x < s->width; ++x) {
        uint8_t *const pixel = pixels + y * (ptrdiff_t)info.stride + 4 * x, most = alpha[y * stride + 4 * x];
        for (int c = 0; c < 3; ++c)
          if (pixel[c] > most) pixel[c] = most;
        pixel[3] = most;
      }
    free(alpha), free(full);
  }
  AndroidBitmap_unlockPixels(env, out);
  if (status) fail(env);
}

// Buffers come from Java, which has them from Android 8 on, and the GPU that takes them from 12 on: the calls below need no check of their own
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunguarded-availability"
static rife_frame buffered(JNIEnv* env, jobject buffer, jlong id, jboolean full) {
  return (rife_frame){.id = (uint64_t)id, .buffer = AHardwareBuffer_fromHardwareBuffer(env, buffer), .full_range = full};
}
#pragma clang diagnostic pop

JNIEXPORT jint NATIVE(shown)(JNIEnv* env, jclass type, jlong from, jlong to, jlong time) {
  return (jint)rife_shown_at(0, (to - from) * 1e-6, (time - from) * 1e-6);
}

JNIEXPORT jboolean NATIVE(followsBuffers)(JNIEnv* env, jobject self, jlong handle, jobject first, jlong first_id, jboolean first_full, jobject second,
                                          jlong second_id, jboolean second_full) {
  const rife_frame a = buffered(env, first, first_id, first_full), b = buffered(env, second, second_id, second_full);
  rife_change change;
  if (rife_compare_on_gpu(((const session*)(intptr_t)handle)->engine, &a, &b, &change)) return fail(env), 0;
  return rife_motion_of(change) == RIFE_MOVES;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunguarded-availability"
JNIEXPORT void NATIVE(interpolateBuffers)(JNIEnv* env, jobject self, jlong handle, jobject first, jlong first_id, jboolean first_full, jobject second,
                                          jlong second_id, jboolean second_full, jfloat t, jint outputs, jobject out) {
  const session* const s = (const session*)(intptr_t)handle;
  const rife_frame a = buffered(env, first, first_id, first_full), b = buffered(env, second, second_id, second_full);
  rife_output o = {.buffer = AHardwareBuffer_fromHardwareBuffer(env, out)};
  if (rife_interpolate_one_of(s->engine, &a, &b, t, s->level, outputs, &o)) fail(env);
}
#pragma clang diagnostic pop

#ifdef __ANDROID__
// Its callers have a buffer, as above
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunguarded-availability"
JNIEXPORT jint NATIVE(textureOf)(JNIEnv* env, jobject self, jobject buffer) {
  // Asked for by name: the library also loads on Android 7, whose libEGL does not have it
  const PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC client_buffer = (PFNEGLGETNATIVECLIENTBUFFERANDROIDPROC)eglGetProcAddress("eglGetNativeClientBufferANDROID");
  const EGLDisplay display = eglGetCurrentDisplay();
  const EGLImageKHR image =
      eglCreateImageKHR(display, EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID, client_buffer(AHardwareBuffer_fromHardwareBuffer(env, buffer)), NULL);
  GLuint texture = 0;
  glGenTextures(1, &texture), glBindTexture(GL_TEXTURE_2D, texture);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST), glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
  if (image) glEGLImageTargetTexture2DOES(GL_TEXTURE_2D, image), eglDestroyImageKHR(display, image);  // the texture keeps it
  if (image && glGetError() == GL_NO_ERROR) return (jint)texture;
  glDeleteTextures(1, &texture);
  throw(env, "java/lang/IllegalStateException", "OpenGL cannot use this buffer, or there is no current context");
  return 0;
}
#pragma clang diagnostic pop
#endif

// Only names an exception that nobody catches, in the last words of a program. The one of the runtime of C++ takes 138 KB; without a name that shows the raw
// one
char* __cxa_demangle(const char* name, char* out, size_t* size, int* status) { return NULL; }
