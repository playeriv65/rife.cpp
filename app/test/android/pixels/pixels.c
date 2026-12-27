// What Pixels.java calls: the functions of ../../../native/mpv_host.c, which the app calls from Kotlin and Dart.
#include <android/hardware_buffer_jni.h>
#include <jni.h>

char *kit_mpv_start(const char *const *options, int count, void (*ended)(int unused));
void Java_com_playeriv65_rife_1kit_FilmView_setSurface(JNIEnv *env, jclass cls, jobject next, jstring hdr);
void Java_com_playeriv65_rife_1kit_FilmView_setSize(JNIEnv *env, jclass cls, jint width, jint height);

static void over(int unused) { (void)unused; }

JNIEXPORT jstring JNICALL Java_Pixels_start(JNIEnv *env, jclass cls, jobject surface, jstring hdr, jint width, jint height, jobjectArray options) {
  const int count = (*env)->GetArrayLength(env, options);
  const char *text[count];
  for (int i = 0; i < count; ++i) text[i] = (*env)->GetStringUTFChars(env, (*env)->GetObjectArrayElement(env, options, i), NULL);
  Java_com_playeriv65_rife_1kit_FilmView_setSize(env, cls, width, height);
  Java_com_playeriv65_rife_1kit_FilmView_setSurface(env, cls, surface, hdr);
  const char *wrong = kit_mpv_start(text, count, over);
  return wrong ? (*env)->NewStringUTF(env, wrong) : NULL;
}

JNIEXPORT jbyteArray JNICALL Java_Pixels_read(JNIEnv *env, jclass cls, jobject given) {
  (void)cls;
  AHardwareBuffer *buffer = AHardwareBuffer_fromHardwareBuffer(env, given);
  AHardwareBuffer_Desc d;
  AHardwareBuffer_describe(buffer, &d);
  const int row = (int)d.width * 4;
  char *data = NULL;
  if (AHardwareBuffer_lock(buffer, AHARDWAREBUFFER_USAGE_CPU_READ_OFTEN, -1, NULL, (void **)&data)) return NULL;
  jbyteArray all = (*env)->NewByteArray(env, row * (int)d.height);
  for (int y = 0; y < (int)d.height; ++y) (*env)->SetByteArrayRegion(env, all, y * row, row, (const jbyte *)data + (size_t)y * d.stride * 4);
  AHardwareBuffer_unlock(buffer, NULL);
  return all;
}
