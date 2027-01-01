package com.playeriv65.rife

import android.graphics.Bitmap
import android.hardware.HardwareBuffer
import android.os.Build

/** The engine as [Rife] sees it. Functions that fail throw IllegalArgumentException or IllegalStateException with the reason. */
internal interface Library {
    /** What computes where nobody chooses, null if nothing here can. */
    fun best(): Rife.Device?

    /** Why this device cannot run it, null if it can. */
    fun missing(): String?

    /**
     * Waits for the check of the GPU, which takes as long as compiling the kernels for it the first time. Level and device null: chosen here, and a GPU that
     * fails leaves it to the processor.
     */
    fun open(model: String, cache: String, level: String?, video: Video, device: Rife.Device?, npuWait: String): Long

    /** What computes for this handle. */
    fun device(handle: Long): Rife.Device
    fun close(handle: Long)

    /** Whether [interpolate] will not have to wait for the driver. Returns at once. */
    fun ready(handle: Long): Boolean

    /** Copies [bitmap] and has the GPU begin with it; from then on it is known by [id], until [release]. Returns whether it is opaque; else [id] + 1 is its opacity. */
    fun prepare(handle: Long, bitmap: Bitmap, id: Long): Boolean
    fun release(handle: Long, id: Long)

    /** Whether the second picture follows from the first by movement: it is neither another scene nor the same again. */
    fun follows(handle: Long, first: Long, firstOpaque: Boolean, second: Long, secondOpaque: Boolean): Boolean
    /** outputs: how many there will be between the two, 0 if nobody knows. */
    fun interpolate(handle: Long, first: Long, firstOpaque: Boolean, second: Long, secondOpaque: Boolean, t: Float, outputs: Int, out: Bitmap)

    /** The same number means the same picture. Full: it has all codes, whatever its buffer says of its range. */
    fun followsBuffers(handle: Long, first: HardwareBuffer, firstId: Long, firstFull: Boolean, second: HardwareBuffer, secondId: Long, secondFull: Boolean): Boolean
    fun interpolateBuffers(
        handle: Long, first: HardwareBuffer, firstId: Long, firstFull: Boolean, second: HardwareBuffer, secondId: Long, secondFull: Boolean, t: Float,
        outputs: Int, out: HardwareBuffer,
    )

    /** What to show at a time between two frames, all in microseconds. */
    fun shownAt(from: Long, to: Long, time: Long): Rife.Shown
}

/** What an engine is opened for: the size of the new pictures, that of the given ones, and whether they are RGBA, as bitmaps are, or 4:2:0 from a decoder. */
internal data class Video(val width: Int, val height: Int, val givenWidth: Int, val givenHeight: Int, val bits: Int, val rgba: Boolean)

internal object Native : Library {
    private val loaded = try {
        System.loadLibrary("rife_jni")
        true
    } catch (_: UnsatisfiedLinkError) { // no library for this processor
        false
    }

    // Before Android 12 the processor computes, and Vulkan is not asked
    private val gpuAge = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S

    private val found: Rife.Device? by lazy { if (loaded) Rife.Device.entries.getOrNull(best(gpuAge)) else null }
    private val reason: String? by lazy {
        if (found != null) null else if (loaded) missingProcessor() else "rife.cpp is built for arm64, armeabi-v7a and x86_64 only"
    }

    override fun best() = found
    override fun missing() = reason
    override fun open(model: String, cache: String, level: String?, video: Video, device: Rife.Device?, npuWait: String): Long {
        val wanted = device ?: checkNotNull(found) { reason!! }
        check(wanted == Rife.Device.PROCESSOR || gpuAge) { "the GPU is used from Android 12 on" }
        return open(
            model, cache, level.orEmpty(), npuWait, video.width, video.height, video.givenWidth, video.givenHeight, video.bits, video.rgba,
            wanted == Rife.Device.PROCESSOR, device == null,
        )
    }
    override fun device(handle: Long) = if (onProcessor(handle)) Rife.Device.PROCESSOR else Rife.Device.GPU

    override fun shownAt(from: Long, to: Long, time: Long) = Rife.Shown.entries[shown(from, to, time)]
    @JvmStatic private external fun shown(from: Long, to: Long, time: Long): Int

    external fun textureOf(buffer: HardwareBuffer): Int
    @JvmStatic private external fun best(askGpu: Boolean): Int
    @JvmStatic private external fun missingProcessor(): String?
    @JvmStatic private external fun open(
        model: String, cache: String, level: String, npuWait: String, width: Int, height: Int, givenWidth: Int, givenHeight: Int, bits: Int, rgba: Boolean,
        onProcessor: Boolean, chosenHere: Boolean,
    ): Long
    private external fun onProcessor(handle: Long): Boolean
    external override fun close(handle: Long)
    external override fun ready(handle: Long): Boolean
    external override fun prepare(handle: Long, bitmap: Bitmap, id: Long): Boolean
    external override fun release(handle: Long, id: Long)
    external override fun follows(handle: Long, first: Long, firstOpaque: Boolean, second: Long, secondOpaque: Boolean): Boolean
    external override fun interpolate(handle: Long, first: Long, firstOpaque: Boolean, second: Long, secondOpaque: Boolean, t: Float, outputs: Int, out: Bitmap)
    external override fun followsBuffers(
        handle: Long, first: HardwareBuffer, firstId: Long, firstFull: Boolean, second: HardwareBuffer, secondId: Long, secondFull: Boolean,
    ): Boolean
    external override fun interpolateBuffers(
        handle: Long, first: HardwareBuffer, firstId: Long, firstFull: Boolean, second: HardwareBuffer, secondId: Long, secondFull: Boolean, t: Float,
        outputs: Int, out: HardwareBuffer,
    )
}
