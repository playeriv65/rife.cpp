// mpv inside the app: Android and macOS give no program a place in the window of another one. Dart starts it (lib/src/desktop/mpv_library.dart) and speaks to it
// over mpv's JSON connection as on the other systems. On macOS the options say into which view mpv draws. On Android the surface of the film comes and goes with
// the activity and is handed over here, because the system takes it back as soon as surfaceDestroyed returns.
#define _GNU_SOURCE
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>

#include <mpv/client.h>
#ifdef __ANDROID__
#include <jni.h>
#include <libavcodec/jni.h>
#endif

typedef void (*ended_fn)(int unused);

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t gone = PTHREAD_COND_INITIALIZER;
static mpv_handle *mpv;
static int runs;  // from its start until nothing is left of it
static ended_fn told;  // null: whoever started mpv is not there any more

#ifdef __ANDROID__
// Of players/mpv/patches
void mpv_rife_rest(int rests);
void mpv_rife_drop(void);

static jobject surface;
static char size[32] = "0x0", hdr[16] = "no";

// Must hold the lock. mpv lets go of the old surface before this returns
static void show(void) {
  if (!mpv) return;
  mpv_set_property_string(mpv, "vo", "null");
  mpv_set_property_string(mpv, "force-window", "no");
  if (!surface) return;
  int64_t wid = (int64_t)(intptr_t)surface;
  mpv_set_property(mpv, "wid", MPV_FORMAT_INT64, &wid);
  mpv_set_property_string(mpv, "android-surface-size", size);
  mpv_set_property_string(mpv, "android-surface-hdr", hdr);
  mpv_set_property_string(mpv, "vo", "gpu");
  mpv_set_property_string(mpv, "force-window", "yes");
}

jint JNI_OnLoad(JavaVM *vm, void *reserved) {
  (void)reserved;
  av_jni_set_java_vm(vm, NULL);
  return JNI_VERSION_1_6;
}

// FFmpeg opens content:// with the app's context
JNIEXPORT void JNICALL Java_com_playeriv65_rife_1kit_FilmView_setContext(JNIEnv *env, jclass cls, jobject context) {
  (void)cls;
  av_jni_set_android_app_ctx((*env)->NewGlobalRef(env, context), NULL);
}

// `kinds`: what HDR its screen can show, as mpv's option has it
JNIEXPORT void JNICALL Java_com_playeriv65_rife_1kit_FilmView_setSurface(JNIEnv *env, jclass cls, jobject next, jstring kinds) {
  (void)cls;
  pthread_mutex_lock(&lock);
  const char *text = (*env)->GetStringUTFChars(env, kinds, NULL);
  snprintf(hdr, sizeof hdr, "%s", text);
  (*env)->ReleaseStringUTFChars(env, kinds, text);
  jobject old = surface;
  surface = next ? (*env)->NewGlobalRef(env, next) : NULL;
  show();
  if (old) (*env)->DeleteGlobalRef(env, old);
  pthread_mutex_unlock(&lock);
}

JNIEXPORT void JNICALL Java_com_playeriv65_rife_1kit_FilmView_setSize(JNIEnv *env, jclass cls, jint width, jint height) {
  (void)env, (void)cls;
  pthread_mutex_lock(&lock);
  snprintf(size, sizeof size, "%dx%d", (int)width, (int)height);
  if (mpv) mpv_set_property_string(mpv, "android-surface-size", size);
  pthread_mutex_unlock(&lock);
}

// Another app has the place of this one, or this one is back. For every mpv of the process, that of the browser too
JNIEXPORT void JNICALL Java_com_playeriv65_rife_1kit_FilmView_rest(JNIEnv *env, jclass cls, jboolean rests) {
  (void)env, (void)cls;
  mpv_rife_rest(rests);
}

// The activity ends and with it the Dart that started mpv; the process may live on for the next activity
JNIEXPORT void JNICALL Java_com_playeriv65_rife_1kit_FilmView_end(JNIEnv *env, jclass cls) {
  (void)env, (void)cls;
  pthread_mutex_lock(&lock);
  told = NULL;
  if (mpv) mpv_command_string(mpv, "quit");
  pthread_mutex_unlock(&lock);
}

#endif

// Until `quit`, whoever says it
static void *watch(void *unused) {
  (void)unused;
  for (const mpv_event *e; (e = mpv_wait_event(mpv, -1))->event_id != MPV_EVENT_SHUTDOWN;) {
#ifdef __ANDROID__
    // The film is closed: what comes next may be the speed test, which is another process
    const mpv_event_property *idle = e->event_id == MPV_EVENT_PROPERTY_CHANGE ? e->data : NULL;
    if (idle && idle->format == MPV_FORMAT_FLAG && *(int *)idle->data) mpv_rife_drop();
#endif
  }
  pthread_mutex_lock(&lock);
  mpv_handle *over = mpv;
  mpv = NULL;
  pthread_mutex_unlock(&lock);
  mpv_terminate_destroy(over);
#ifdef __ANDROID__
  mpv_rife_drop();
#endif
  pthread_mutex_lock(&lock);
  if (told) told(0);
  told = NULL, runs = 0;
  pthread_cond_broadcast(&gone);
  pthread_mutex_unlock(&lock);
  return NULL;
}

// `options`: name, value, name, value ... in this order. Returns null, or what is wrong; free it with kit_free
__attribute__((visibility("default"))) char *kit_mpv_start(const char *const *options, int count, ended_fn ended) {
  char *wrong = NULL;
  pthread_mutex_lock(&lock);
  while (runs && !told) pthread_cond_wait(&gone, &lock);  // that of an activity before this one
  if (runs || !(mpv = mpv_create())) {
    pthread_mutex_unlock(&lock);
    asprintf(&wrong, "mpv runs already or cannot start");
    return wrong;
  }
  for (int i = 0; i + 1 < count; i += 2) {
    const int code = mpv_set_option_string(mpv, options[i], options[i + 1]);
    if (code < 0 && !wrong) asprintf(&wrong, "%s=%s: %s", options[i], options[i + 1], mpv_error_string(code));
  }
  if (!wrong) {
    const int code = mpv_initialize(mpv);
    if (code < 0) asprintf(&wrong, "%s", mpv_error_string(code));
  }
#ifdef __ANDROID__
  if (!wrong) mpv_observe_property(mpv, 0, "idle-active", MPV_FORMAT_FLAG);
#endif
  pthread_t thread;
  if (!wrong && pthread_create(&thread, NULL, watch, NULL)) asprintf(&wrong, "no thread for mpv");
  if (wrong) {
    mpv_terminate_destroy(mpv);
    mpv = NULL;
    goto done;
  }
  pthread_detach(thread);
  told = ended, runs = 1;
#ifdef __ANDROID__
  show();
#endif
done:
  pthread_mutex_unlock(&lock);
  return wrong;
}

__attribute__((visibility("default"))) void kit_free(char *text) { free(text); }
