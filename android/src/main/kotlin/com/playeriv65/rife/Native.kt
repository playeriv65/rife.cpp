package com.playeriv65.rife

import android.graphics.Bitmap
import android.hardware.HardwareBuffer
import android.os.Build

/** The engine as [Rife] sees it. Functions that fail throw IllegalArgumentException or IllegalStateException with the reason. */
internal interface Library {
    /** Why this device cannot run it, null if it can. */
    fun missing(): String?

    /** Waits for the check of the GPU, which takes as long as compiling the kernels for it the first time. */
    fun open(model: String, cache: String, level: String, video: Video): Long
    fun close(handle: Long)

    /** Whether [interpolate] will not have to wait for the driver. Returns at once. */
    fun ready(handle: Long): Boolean

    /** Copies [bitmap] and has the GPU begin with it; from then on it is known by [id], until [release]. Returns whether it is opaque; else [id] + 1 is its opacity. */
    fun prepare(handle: Long, bitmap: Bitmap, id: Long): Boolean
    fun release(handle: Long, id: Long)

    /** Whether the second picture follows from the first by movement: it is neither another scene nor the same again. */
    fun follows(handle: Long, first: Long, firstOpaque: Boolean, second: Long, secondOpaque: Boolean): Boolean
    fun interpolate(handle: Long, first: Long, firstOpaque: Boolean, second: Long, secondOpaque: Boolean, t: Float, out: Bitmap)

    /** The same number means the same picture. */
    fun followsBuffers(handle: Long, first: HardwareBuffer, firstId: Long, second: HardwareBuffer, secondId: Long): Boolean
    fun interpolateBuffers(handle: Long, first: HardwareBuffer, firstId: Long, second: HardwareBuffer, secondId: Long, t: Float, out: HardwareBuffer)
}

/** What an engine is opened for: the size of the new pictures, that of the given ones, and whether they are RGBA, as bitmaps are, or 4:2:0 from a decoder. */
internal data class Video(val width: Int, val height: Int, val givenWidth: Int, val givenHeight: Int, val bits: Int, val rgba: Boolean)

internal object Native : Library {
    private val loaded = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && try {
        System.loadLibrary("rife_jni")
        true
    } catch (_: UnsatisfiedLinkError) { // no library for this processor
        false
    }

    private val reason: String? by lazy { if (loaded) missingGpu() else "rife.cpp needs Android 12 on arm64" }

    override fun missing() = reason
    override fun open(model: String, cache: String, level: String, video: Video) =
        open(model, cache, level, video.width, video.height, video.givenWidth, video.givenHeight, video.bits, video.rgba)

    external fun textureOf(buffer: HardwareBuffer): Int
    @JvmStatic private external fun missingGpu(): String?
    @JvmStatic private external fun open(
        model: String, cache: String, level: String, width: Int, height: Int, givenWidth: Int, givenHeight: Int, bits: Int, rgba: Boolean,
    ): Long
    external override fun close(handle: Long)
    external override fun ready(handle: Long): Boolean
    external override fun prepare(handle: Long, bitmap: Bitmap, id: Long): Boolean
    external override fun release(handle: Long, id: Long)
    external override fun follows(handle: Long, first: Long, firstOpaque: Boolean, second: Long, secondOpaque: Boolean): Boolean
    external override fun interpolate(handle: Long, first: Long, firstOpaque: Boolean, second: Long, secondOpaque: Boolean, t: Float, out: Bitmap)
    external override fun followsBuffers(handle: Long, first: HardwareBuffer, firstId: Long, second: HardwareBuffer, secondId: Long): Boolean
    external override fun interpolateBuffers(
        handle: Long, first: HardwareBuffer, firstId: Long, second: HardwareBuffer, secondId: Long, t: Float, out: HardwareBuffer,
    )
}
