// Stand-in for Android's: there are no such buffers here
#pragma once
#include <jni.h>
#include <stddef.h>

struct AHardwareBuffer;
static struct AHardwareBuffer* AHardwareBuffer_fromHardwareBuffer(JNIEnv* env, jobject buffer) { return NULL; }
