// An mpv of its own for the videos of web pages, as MpvClient.kt uses it: options, commands, properties and events by name, and a surface that comes and goes.
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include <jni.h>
#include <libavcodec/jni.h>
#include <mpv/client.h>

void mpv_rife_drop(void);  // of players/mpv/patches

struct client {
  mpv_handle *mpv;
  jobject surface;
};

#define NAME(function) Java_com_playeriv65_rife_1kit_MpvClient_##function

jint JNI_OnLoad(JavaVM *vm, void *reserved) {
  (void)reserved;
  av_jni_set_java_vm(vm, NULL);
  return JNI_VERSION_1_6;
}

// Up to `most` strings, the rest is null; free with `drop`
static void take(JNIEnv *env, jobjectArray from, const char **to, jstring *held, int most) {
  const int count = (*env)->GetArrayLength(env, from);
  for (int i = 0; i < most; ++i) {
    held[i] = i < count ? (*env)->GetObjectArrayElement(env, from, i) : NULL;
    to[i] = held[i] ? (*env)->GetStringUTFChars(env, held[i], NULL) : NULL;
  }
}
static void drop(JNIEnv *env, const char **from, jstring *held, int most) {
  for (int i = 0; i < most; ++i) {
    if (!held[i]) continue;
    (*env)->ReleaseStringUTFChars(env, held[i], from[i]);
    (*env)->DeleteLocalRef(env, held[i]);
  }
}

static void refuse(JNIEnv *env, const char *what, int code) {
  char text[256];
  snprintf(text, sizeof text, "%s: %s", what, mpv_error_string(code));
  (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/IllegalStateException"), text);
}

// `options`: name, value, name, value ... in this order
JNIEXPORT jlong JNICALL NAME(create)(JNIEnv *env, jclass cls, jobjectArray options) {
  (void)cls;
  mpv_handle *mpv = mpv_create();
  if (!mpv) return refuse(env, "mpv", MPV_ERROR_NOMEM), 0;
  const int count = (*env)->GetArrayLength(env, options);
  for (int i = 0; i + 1 < count; i += 2) {
    jstring held[2] = {(*env)->GetObjectArrayElement(env, options, i), (*env)->GetObjectArrayElement(env, options, i + 1)};
    const char *pair[2] = {(*env)->GetStringUTFChars(env, held[0], NULL), (*env)->GetStringUTFChars(env, held[1], NULL)};
    const int code = mpv_set_option_string(mpv, pair[0], pair[1]);
    if (code < 0) refuse(env, pair[0], code);
    drop(env, pair, held, 2);
    if (code < 0) return mpv_terminate_destroy(mpv), 0;
  }
  const int code = mpv_initialize(mpv);
  if (code < 0) return mpv_terminate_destroy(mpv), refuse(env, "mpv", code), 0;
  mpv_request_log_messages(mpv, "warn");
  struct client *client = calloc(1, sizeof *client);
  client->mpv = mpv;
  return (jlong)(intptr_t)client;
}

enum { WORDS = 8 };
JNIEXPORT jint JNICALL NAME(command)(JNIEnv *env, jclass cls, jlong at, jobjectArray words) {
  (void)cls;
  const char *text[WORDS + 1] = {0};
  jstring held[WORDS];
  take(env, words, text, held, WORDS);
  const int code = mpv_command(((struct client *)(intptr_t)at)->mpv, text);
  drop(env, text, held, WORDS);
  return code;
}

JNIEXPORT jint JNICALL NAME(set)(JNIEnv *env, jclass cls, jlong at, jstring name, jstring value) {
  (void)cls;
  const char *n = (*env)->GetStringUTFChars(env, name, NULL), *v = (*env)->GetStringUTFChars(env, value, NULL);
  const int code = mpv_set_property_string(((struct client *)(intptr_t)at)->mpv, n, v);
  (*env)->ReleaseStringUTFChars(env, name, n);
  (*env)->ReleaseStringUTFChars(env, value, v);
  return code;
}

// null while it has no value
JNIEXPORT jstring JNICALL NAME(get)(JNIEnv *env, jclass cls, jlong at, jstring name) {
  (void)cls;
  const char *n = (*env)->GetStringUTFChars(env, name, NULL);
  char *value = mpv_get_property_string(((struct client *)(intptr_t)at)->mpv, n);
  (*env)->ReleaseStringUTFChars(env, name, n);
  jstring answer = value ? (*env)->NewStringUTF(env, value) : NULL;
  mpv_free(value);
  return answer;
}

// Waits for the next event: its name, for a line of the log or the end of a file with what it says behind a space; null if none came
JNIEXPORT jstring JNICALL NAME(next)(JNIEnv *env, jclass cls, jlong at, jdouble seconds) {
  (void)cls;
  const mpv_event *event = mpv_wait_event(((struct client *)(intptr_t)at)->mpv, seconds);
  char text[1024];
  if (event->event_id == MPV_EVENT_NONE) return NULL;
  if (event->event_id == MPV_EVENT_LOG_MESSAGE) {
    const mpv_event_log_message *said = event->data;
    snprintf(text, sizeof text, "log %s %s: %s", said->level, said->prefix, said->text);
  } else if (event->event_id == MPV_EVENT_END_FILE) {
    const mpv_event_end_file *end = event->data;
    if (end->reason == MPV_END_FILE_REASON_ERROR) {
      snprintf(text, sizeof text, "unplayable %s", mpv_error_string(end->error));
    } else {
      snprintf(text, sizeof text, "end-file");
    }
  } else {
    snprintf(text, sizeof text, "%s", mpv_event_name(event->event_id));
  }
  // Java's strings are not quite UTF-8, and a log may hold anything
  for (char *c = text; *c; ++c) {
    if ((unsigned char)*c >= 0x80) *c = '?';
  }
  return (*env)->NewStringUTF(env, text);
}

// mpv lets go of the old surface before this returns
JNIEXPORT void JNICALL NAME(surface)(JNIEnv *env, jclass cls, jlong at, jobject next, jstring size) {
  (void)cls;
  struct client *client = (struct client *)(intptr_t)at;
  mpv_set_property_string(client->mpv, "vo", "null");
  mpv_set_property_string(client->mpv, "force-window", "no");
  if (client->surface) (*env)->DeleteGlobalRef(env, client->surface);
  client->surface = next ? (*env)->NewGlobalRef(env, next) : NULL;
  if (!next) return;
  int64_t wid = (int64_t)(intptr_t)client->surface;
  mpv_set_property(client->mpv, "wid", MPV_FORMAT_INT64, &wid);
  NAME(set)(env, cls, at, (*env)->NewStringUTF(env, "android-surface-size"), size);
  mpv_set_property_string(client->mpv, "vo", "gpu");
  mpv_set_property_string(client->mpv, "force-window", "yes");
}

// Wakes who waits in `next`
JNIEXPORT void JNICALL NAME(wake)(JNIEnv *env, jclass cls, jlong at) {
  (void)env, (void)cls;
  mpv_wakeup(((struct client *)(intptr_t)at)->mpv);
}

// The lowest and the highest clock of a Qualcomm GPU for this process, as ask_at_most in src/engine/vulkan/android.cpp sets the highest one. What the driver says, as errno: it takes one profile for each process,
// only while the GPU is awake, and then answers EINVAL to every other one. ENODEV: another GPU. The GPU drops it while another program uses it, and until it has slept
JNIEXPORT jint JNICALL NAME(holdClock)(JNIEnv *env, jclass cls, jint megahertz) {
  (void)env, (void)cls;
  uint32_t attributes[14]; // struct kgsl_dcvs_attrs: the lowest, the highest ...
  memset(attributes, 0xff, sizeof attributes); // not used
  attributes[0] = attributes[1] = (uint32_t)megahertz;
  struct {
    uint64_t attributes;
    uint32_t bytes, padding;
  } profile = {(uintptr_t)attributes, sizeof attributes, 0};
  struct {
    uint32_t type;
    void *value;
    size_t bytes;
  } property = {0x33, &profile, sizeof profile}; // KGSL_PROP_DCVS_PROFILE
  for (int file = 0; file < 1024; ++file) {
    char path[32], name[64];
    snprintf(path, sizeof path, "/proc/self/fd/%d", file);
    const ssize_t length = readlink(path, name, sizeof name - 1);
    if (length <= 0) continue;
    name[length] = 0;
    if (!strcmp(name, "/dev/kgsl-3d0")) return ioctl(file, _IOW(0x09, 0x32, property), &property) ? errno : 0;
  }
  return ENODEV;
}

// Nobody may be in `next` any more
JNIEXPORT void JNICALL NAME(destroy)(JNIEnv *env, jclass cls, jlong at) {
  (void)cls;
  struct client *client = (struct client *)(intptr_t)at;
  mpv_terminate_destroy(client->mpv);
  mpv_rife_drop();  // the page is left: the speed test may come next, which is another process
  if (client->surface) (*env)->DeleteGlobalRef(env, client->surface);
  free(client);
}
