package com.playeriv65.rife

import android.graphics.Bitmap
import android.hardware.HardwareBuffer
import android.os.Build

/** The engine as [Rife] sees it. Functions that fail throw IllegalArgumentException or IllegalStateException with the reason. */
internal interface Library {
    /** Why this device cannot run it, null if it can. */
    fun missing(): String?

    /**
     * Waits for the check of the GPU, which takes as long as compiling the kernels for it the first time. [warmUp]: all kernels are compiled before
     * it is [ready], as later pictures need them; else the first picture has some that take the driver less time.
     */
    fun open(model: String, cache: String, level: String, video: Video, warmUp: Boolean = false): Long
    fun close(handle: Long)

    /** Whether [interpolate] will not have to wait for the driver. Returns at once. */
    fun ready(handle: Long): Boolean

    /** The same number means the same picture. */
    fun interpolate(handle: Long, first: Bitmap, firstId: Long, second: Bitmap, secondId: Long, t: Float, out: Bitmap)
    fun interpolateBuffers(handle: Long, first: HardwareBuffer, firstId: Long, second: HardwareBuffer, secondId: Long, t: Float, out: HardwareBuffer)
}

/** What an engine is opened for: the size of the new pictures, that of the given ones, and whether they are bitmaps or a decoder's buffers. */
internal data class Video(val width: Int, val height: Int, val givenWidth: Int, val givenHeight: Int, val bits: Int, val bitmaps: Boolean)

internal object Native : Library {
    private val loaded = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && try {
        System.loadLibrary("rife_jni")
        true
    } catch (_: UnsatisfiedLinkError) { // no library for this processor
        false
    }

    private val reason: String? by lazy { if (loaded) missingGpu() else "rife.cpp needs Android 12 on arm64" }

    override fun missing() = reason
    override fun open(model: String, cache: String, level: String, video: Video, warmUp: Boolean) =
        open(model, cache, level, video.width, video.height, video.givenWidth, video.givenHeight, video.bits, video.bitmaps, warmUp)

    @JvmStatic private external fun missingGpu(): String?
    @JvmStatic private external fun open(
        model: String, cache: String, level: String, width: Int, height: Int, givenWidth: Int, givenHeight: Int, bits: Int, bitmaps: Boolean,
        warmUp: Boolean,
    ): Long
    external override fun close(handle: Long)
    external override fun ready(handle: Long): Boolean
    external override fun interpolate(handle: Long, first: Bitmap, firstId: Long, second: Bitmap, secondId: Long, t: Float, out: Bitmap)
    external override fun interpolateBuffers(
        handle: Long, first: HardwareBuffer, firstId: Long, second: HardwareBuffer, secondId: Long, t: Float, out: HardwareBuffer,
    )
}
