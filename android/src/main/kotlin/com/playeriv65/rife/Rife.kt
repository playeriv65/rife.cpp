package com.playeriv65.rife

import android.graphics.Bitmap
import android.graphics.ColorSpace
import android.hardware.HardwareBuffer
import android.os.Build
import android.os.Process
import androidx.annotation.RequiresApi
import java.io.File
import java.lang.ref.WeakReference
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible

/**
 * New pictures between two pictures or video frames, computed by the network RIFE on the GPU.
 *
 * ```
 * if (Rife.isSupported) Rife.open(model, cacheDir).use { rife ->
 *     val between = rife.interpolate(first, second)
 * }
 * ```
 *
 * The model is a file of 11 MB that the app downloads: [MODEL_URL]. The first new picture on a device takes longer, while the driver compiles
 * the kernels, unless [warmUp] has done that before; they stay in the cache folder. Every new size of pictures opens the engine again, so go through them size by size.
 *
 * All functions may be called from any thread; new pictures are computed one after the other.
 */
public class Rife internal constructor(private val library: Library, private val model: File, private val cache: File, private val level: Level) : AutoCloseable {
    /** How much is computed for a new picture. */
    public enum class Level(internal val id: String) {
        SMOOTH("smooth"),
        BALANCED("balanced"),

        /** The best picture, for files. */
        QUALITY("quality"),
    }

    private class Known(bitmap: Bitmap, val id: Long) {
        val bitmap = WeakReference(bitmap)
        var version = 0
    }

    private val turn = ReentrantLock()
    @Volatile private var closed = false
    @Volatile private var engine: Engine? = null
    private var known = emptyList<Known>()
    private var count = 0L

    /**
     * The picture at time [t] between [first] (0) and [second] (1), as a new bitmap of the configuration `ARGB_8888`. Both have the same size, any
     * configuration, and may be transparent. Neither may change during the call. In a sequence, where the second picture is the first one of the next
     * call, pass the same object: it then stays on the GPU.
     *
     * Runs on a thread for blocking work. When the coroutine is cancelled, the call ends within milliseconds, also while the driver compiles, and the two
     * bitmaps are not used any more.
     *
     * @throws IllegalArgumentException if the sizes differ
     * @throws IllegalStateException if the GPU fails, the model file is damaged, or this object is closed
     */
    @JvmSynthetic
    public suspend fun interpolate(first: Bitmap, second: Bitmap, t: Float = 0.5f): Bitmap =
        runInterruptible(Dispatchers.IO) { interpolateBlocking(first, second, t) }

    /** [interpolate] for Java, where it has that name, and for threads of one's own. It waits; an interrupt of the thread ends that. */
    @JvmOverloads
    @JvmName("interpolate")
    @Throws(InterruptedException::class)
    public fun interpolateBlocking(first: Bitmap, second: Bitmap, t: Float = 0.5f): Bitmap {
        require(first.width == second.width && first.height == second.height) { "the two pictures have different sizes" }
        return inTurn(Video(first.width, first.height, 0, 0, 8, true)) { engine ->
            val a = first.readable()
            val b = second.readable()
            val out = Bitmap.createBitmap(a.width, a.height, Bitmap.Config.ARGB_8888, a.hasAlpha() || b.hasAlpha(), a.colorSpace ?: SRGB)
            try {
                val from = known(first)
                val to = known(second)
                known = listOf(from, to)
                engine.use { library.interpolate(it, a, from.id, b, to.id, t, out) }
                from.version = first.generationId // reading the pixels has changed it
                to.version = second.generationId
                out
            } catch (error: Throwable) {
                known = emptyList()
                out.recycle()
                throw error
            } finally {
                if (a !== first) a.recycle()
                if (b !== second) b.recycle()
            }
        }
    }

    /**
     * The video frame at time [t] between two frames as `MediaCodec` decodes them, 8 or 10 bits, written to [out] when the call returns. No pixels pass
     * through the CPU.
     *
     * [out] is of the format `RGBA_8888`, or `RGBA_1010102` for more than 8 bits, with the usage `USAGE_GPU_DATA_BUFFER`. It may be smaller than the
     * frames: they are scaled down first. Threads and errors are as for bitmaps.
     */
    @JvmSynthetic
    @RequiresApi(Build.VERSION_CODES.S)
    public suspend fun interpolate(first: Frame, second: Frame, t: Float, out: HardwareBuffer): Unit =
        runInterruptible(Dispatchers.IO) { interpolateBlocking(first, second, t, out) }

    /** The same for Java, where it is called `interpolate`, and for threads of one's own. */
    @JvmName("interpolate")
    @RequiresApi(Build.VERSION_CODES.S)
    @Throws(InterruptedException::class)
    public fun interpolateBlocking(first: Frame, second: Frame, t: Float, out: HardwareBuffer) {
        require(first.width == second.width && first.height == second.height) { "the two frames have different sizes" }
        val bits = if (out.format == HardwareBuffer.RGBA_1010102) 10 else 8
        inTurn(Video(out.width, out.height, first.width, first.height, bits, false)) { engine ->
            engine.use { library.interpolateBuffers(it, first.buffer, first.id, second.buffer, second.id, t, out) }
        }
    }

    /**
     * A decoded frame: the upper left [width] x [height] pixels of [buffer].
     *
     * @param id names the picture, such as its time stamp: the same number means the same picture, which then stays on the GPU. Decoders use a buffer again
     * for other pictures, so the buffer cannot say that.
     */
    public class Frame(public val buffer: HardwareBuffer, public val width: Int, public val height: Int, public val id: Long)

    /** Frees the memory. A call in another thread ends with an IllegalStateException. */
    override fun close() {
        closed = true
        engine?.close()
    }

    private fun <T> inTurn(video: Video, work: (Engine) -> T): T {
        turn.lockInterruptibly()
        try {
            check(!closed) { "it is closed" }
            var ready = engine
            if (ready?.video != video) {
                ready?.close()
                known = emptyList()
                ready = Engine(library, video, model.path, cache.path, level.id)
                engine = ready
                if (closed) ready.close()
            }
            try {
                ready!!.await()
            } catch (error: RuntimeException) {
                ready!!.close()
                engine = null // the next call tries again
                throw error
            }
            return work(ready)
        } finally {
            turn.unlock()
        }
    }

    private fun known(bitmap: Bitmap): Known =
        known.firstOrNull { it.bitmap.get() === bitmap && it.version == bitmap.generationId } ?: Known(bitmap, ++count)

    private fun Bitmap.readable() = if (config == Bitmap.Config.ARGB_8888) this else checkNotNull(copy(Bitmap.Config.ARGB_8888, false)) { "out of memory" }

    public companion object {
        /** The network for [open]: RIFE 4.25 lite, retrained. MIT license. */
        public const val MODEL_URL: String = "https://github.com/playeriv65/rife.cpp/releases/download/models-20261223/rife-4.25.lite-exits.gguf"
        public const val MODEL_SHA256: String = "272865839c49405985e58851e9ffaf49024c0d9509e14db5138dbd6403c9befb"
        public const val MODEL_BYTES: Long = 11197952

        private val warming = AtomicBoolean()

        /**
         * Has the driver compile the kernels ahead of the first use, so that nobody waits for it: call it when the model has been downloaded, and at the start
         * of the app if you like. Returns at once and works for some seconds on a thread of low priority. It does nothing where that has been done, until the
         * model, this library or the system changes, or where [isSupported] is false. If the app ends meanwhile, the next call goes on from there.
         *
         * The parameters are those of [open]. Errors are told by the first call that needs the engine.
         */
        @JvmStatic
        @JvmOverloads
        public fun warmUp(model: File, cache: File, level: Level = Level.QUALITY) {
            if (!warming.compareAndSet(false, true)) return
            Thread({
                Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND + Process.THREAD_PRIORITY_MORE_FAVORABLE) // with 10 it would get the slow cores only
                try {
                    if (isSupported) warmUp(Native, model, cache, level)
                } catch (_: Exception) {
                } finally {
                    warming.set(false)
                }
            }, "rife").start()
        }

        internal fun warmUp(library: Library, model: File, cache: File, level: Level) {
            val done = File(cache, "warm-${level.id}.txt")
            val state = "${BuildConfig.VERSION} ${Build.FINGERPRINT} ${model.name} ${model.length()}"
            if (done.isFile && done.readText() == state) return
            val handle = library.open(model.path, cache.path, level.id, Video(1920, 1080, 0, 0, 8, true), true)
            try {
                while (!library.ready(handle)) Thread.sleep(20)
            } finally {
                library.close(handle)
            }
            cache.mkdirs()
            done.writeText(state)
        }

        private val SRGB get() = ColorSpace.get(ColorSpace.Named.SRGB)

        /** Whether this device can run it: Android 12 or later on arm64, and a GPU whose driver has what the engine needs. Asks the driver the first time. */
        @JvmStatic
        public val isSupported: Boolean get() = Native.missing() == null

        /**
         * Returns at once; the engine opens with the first pictures.
         *
         * @param model the downloaded file
         * @param cache an own folder for the compiled kernels, such as `File(context.codeCacheDir, "rife")`; it is made if it does not exist
         * @throws IllegalStateException if this device is not supported
         */
        @JvmStatic
        @JvmOverloads
        public fun open(model: File, cache: File, level: Level = Level.QUALITY): Rife {
            Native.missing()?.let { error(it) }
            require(model.isFile) { "there is no model file $model" }
            return Rife(Native, model, cache, level)
        }
    }
}
