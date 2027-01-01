package com.playeriv65.rife

import android.graphics.Bitmap
import android.graphics.ColorSpace
import android.hardware.HardwareBuffer
import android.os.Build
import java.util.concurrent.ExecutionException
import java.util.concurrent.FutureTask
import java.util.concurrent.locks.ReentrantReadWriteLock
import kotlin.concurrent.read
import kotlin.concurrent.write

/** An engine for one kind of [video]. It opens on a thread of its own, so that whoever waits for it can be interrupted. May be used by several threads. */
internal class Engine(
    private val library: Library, val video: Video, model: String, cache: String, level: String?, device: Rife.Device?, npuWait: String,
    computes: (Rife.Device) -> Unit,
) {
    /** A bitmap that the GPU has, or a buffer that it reads when it is needed. */
    class Picture(val id: Long, val opaque: Boolean, val hasAlpha: Boolean, val space: ColorSpace?, val buffer: HardwareBuffer? = null, val full: Boolean = true)

    private val lock = ReentrantReadWriteLock() // to write: open and close
    private var handle = 0L
    @Volatile private var device: Rife.Device? = null // that computes, once it is open
    @Volatile var closed = false
        private set
    private var count = 0L
    private val opening = FutureTask {
        val opened = library.open(model, cache, level, video, device, npuWait)
        library.device(opened).let {
            this.device = it
            computes(it)
        }
        lock.write { if (closed) library.close(opened) else handle = opened }
    }.also { Thread(it, "rife").start() }

    /** Returns when the driver has compiled what a new picture needs. After an error it is [closed]. */
    fun await() {
        try {
            opening.get()
            while (!use(library::ready)) Thread.sleep(5)
        } catch (interrupt: InterruptedException) {
            throw interrupt
        } catch (error: Exception) {
            close()
            throw (error as? ExecutionException)?.cause ?: error
        }
    }

    fun <T> use(work: (Long) -> T): T = lock.read {
        check(!closed) { "it is closed" }
        work(handle)
    }

    /** [bitmap] is copied and free again when it returns. */
    fun prepare(bitmap: Bitmap): Picture {
        val readable = if (bitmap.config == Bitmap.Config.ARGB_8888) bitmap else checkNotNull(bitmap.copy(Bitmap.Config.ARGB_8888, false)) { "out of memory" }
        try {
            val id = number()
            val opaque = use { library.prepare(it, readable, id) }
            val space = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) readable.colorSpace ?: ColorSpace.get(ColorSpace.Named.SRGB) else null
            return Picture(id, opaque, readable.hasAlpha(), space)
        } finally {
            if (readable !== bitmap) readable.recycle()
        }
    }

    fun prepare(buffer: HardwareBuffer, full: Boolean): Picture {
        takesBuffers()
        return Picture(number(), true, false, null, buffer, full)
    }

    fun takesBuffers() = check(device == Rife.Device.GPU) { "frames in buffers need a GPU; the processor computes between bitmaps" }

    // Apart from the times by which callers name their buffers; the opacity has the number behind it
    private fun number() = (1L shl 62) + 2 * synchronized(this) { ++count }

    fun release(picture: Picture) = lock.read { if (!closed) library.release(handle, picture.id) }

    fun follows(first: Picture, second: Picture) = use {
        if (first.buffer != null && second.buffer != null) library.followsBuffers(it, first.buffer, first.id, first.full, second.buffer, second.id, second.full)
        else library.follows(it, first.id, first.opaque, second.id, second.opaque)
    }

    fun interpolate(first: Picture, second: Picture, t: Float, outputs: Int): Bitmap {
        val alpha = first.hasAlpha || second.hasAlpha
        val space = first.space // null before Android 8, which has no colour spaces
        val out = if (space != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Bitmap.createBitmap(video.width, video.height, Bitmap.Config.ARGB_8888, alpha, space)
        else Bitmap.createBitmap(video.width, video.height, Bitmap.Config.ARGB_8888).also { it.setHasAlpha(alpha) }
        try {
            use { library.interpolate(it, first.id, first.opaque, second.id, second.opaque, t, outputs, out) }
            return out
        } catch (error: Throwable) {
            out.recycle()
            throw error
        }
    }

    fun interpolate(first: Picture, second: Picture, t: Float, outputs: Int, out: HardwareBuffer) =
        use { library.interpolateBuffers(it, first.buffer!!, first.id, first.full, second.buffer!!, second.id, second.full, t, outputs, out) }

    /** Waits for the calls of other threads, which take milliseconds. */
    fun close() = lock.write {
        if (!closed && handle != 0L) library.close(handle)
        closed = true
    }
}
