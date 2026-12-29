// Stand-in for Android's: the pixels of android.graphics.Bitmap among the tests
#pragma once
#include <jni.h>
#include <stdint.h>

#define ANDROID_BITMAP_FLAGS_ALPHA_MASK 3
#define ANDROID_BITMAP_FLAGS_ALPHA_OPAQUE 1

typedef struct {
  uint32_t width, height, stride, flags;
} AndroidBitmapInfo;

static jint bitmap_number(JNIEnv* env, jobject bitmap, const char* name, const char* type) {
  jmethodID const method = (*env)->GetMethodID(env, (*env)->GetObjectClass(env, bitmap), name, type);
  return type[2] == 'Z' ? (*env)->CallBooleanMethod(env, bitmap, method) : (*env)->CallIntMethod(env, bitmap, method);
}
static int AndroidBitmap_getInfo(JNIEnv* env, jobject bitmap, AndroidBitmapInfo* info) {
  info->width = (uint32_t)bitmap_number(env, bitmap, "getWidth", "()I"), info->height = (uint32_t)bitmap_number(env, bitmap, "getHeight", "()I");
  info->stride = 4 * info->width, info->flags = bitmap_number(env, bitmap, "hasAlpha", "()Z") ? 0 : ANDROID_BITMAP_FLAGS_ALPHA_OPAQUE;
  return 0;
}
static int AndroidBitmap_lockPixels(JNIEnv* env, jobject bitmap, void** pixels) {
  jclass const type = (*env)->GetObjectClass(env, bitmap);
  jobject const buffer = (*env)->GetObjectField(env, bitmap, (*env)->GetFieldID(env, type, "pixels", "Ljava/nio/ByteBuffer;"));
  *pixels = (*env)->GetDirectBufferAddress(env, buffer);
  return !*pixels;
}
static int AndroidBitmap_unlockPixels(JNIEnv* env, jobject bitmap) {
  (*env)->CallVoidMethod(env, bitmap, (*env)->GetMethodID(env, (*env)->GetObjectClass(env, bitmap), "changed", "()V"));
  return 0;
}
